#if DEBUG
import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct HomeM32Tests {
    @Test func offlineGroupsAndDayChange() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let now = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let store = PersonalTrackingStore(database: database, clock: { now.withLock { $0 } },
                                          timeZone: { HomeFixture.zone })
        var stream = store.observeHome().makeAsyncIterator()
        let empty = try #require(try await stream.next())
        #expect(empty.watching.entries.isEmpty && empty.upcoming.isEmpty && empty.available.isEmpty)
        try await HomeFixture.seed(database)
        let home = try #require(try await stream.next())
        #expect(home.upcoming.map(\.title) == ["Paper Satellites","The Night Ferry","A Quiet Orbit","Winter Letters"])
        #expect(home.releases(upcoming: true, all: false).count == 3)
        #expect(home.releases(upcoming: true, all: true).count == 4)
        #expect(home.available.map(\.title) == ["After the Tide","Northbound","Blue Hour"])
        #expect(home.available[1].number == 4)
        let tomorrow = try #require(PortableInstant(epochSeconds: HomeFixture.now.epochSeconds + 86400, nanoseconds: 0))
        now.withLock { $0 = tomorrow }
        store.refreshProjections()
        let next = try #require(try await stream.next())
        #expect(next.available.first?.title == "Paper Satellites")
        #expect(next.watching.mutationRevision == home.watching.mutationRevision)
        #expect(next.watching.evaluatedOn == HomeFixture.day.adding(days: 1))
    }

    @Test func todayBeatsFutureThenNearestFutureBeatsRecent() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        try await database.write { db in
            try db.execute(sql: """
                UPDATE release_events SET event_day = ? WHERE media_id=1 AND episode_id IS NULL;
                UPDATE release_events SET event_day = ? WHERE episode_id=12;
                DELETE FROM library_membership WHERE media_id=2;
                """, arguments: [HomeFixture.day.epochDay, HomeFixture.day.epochDay + 4])
        }
        var stream = store.observeHome().makeAsyncIterator()
        let today = try #require(try await stream.next())
        #expect(today.available.first?.number == 4)
        #expect(!today.available.contains { $0.title == "After the Tide" })
        #expect(!today.upcoming.contains { $0.title == "Northbound" })
        try await database.write { db in
            try db.execute(sql: "UPDATE release_events SET event_day=? WHERE media_id=1 AND event_day=?",
                           arguments: [HomeFixture.day.epochDay + 2, HomeFixture.day.epochDay])
        }
        let future = try #require(try await stream.next())
        let series = future.upcoming.filter { $0.title == "Northbound" }
        #expect(series.count == 1)
        #expect(series.first?.number == 4)
        #expect(!future.available.contains { $0.title == "Northbound" })
    }

    @Test func observedActionsAndRestore() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        var stream = store.observeHome().makeAsyncIterator()
        let home = try #require(try await stream.next())
        let entry = try #require(home.watching.entries.first)
        #expect(entry.nextEpisode.title.string == "The Crossing")
        #expect(entry.lastWatched.episode.title.string == "Signal Fires")
        guard case .marked(let mark) = try await store.markNextEpisodeWatched(for: entry, requireExactRevision: true)
        else { Issue.record("Expected an inserted mark"); return }
        let token = try #require(mark.undoToken)
        let changed = try #require(try await stream.next())
        #expect(changed.watching.entries.first?.nextEpisode.title.string == "First Snow")
        guard case .rejected = try await store.markNextEpisodeWatched(for: entry)
        else { Issue.record("Substituted next episode"); return }
        guard case .undone = try await store.undoEpisodeMark(token)
        else { Issue.record("Undo failed"); return }
        let reverted = try #require(try await stream.next())
        #expect(reverted.watching.entries.first?.nextEpisode == entry.nextEpisode)
        guard case .marked(let second) = try await store.markNextEpisodeWatched(for: entry)
        else { Issue.record("Expected second mark"); return }
        let stale = try #require(second.undoToken)
        _ = try await stream.next()
        try await database.replace { _ in () }
        while let value = try await stream.next() {
            if value.watching.restoreGeneration == 2 { break }
        }
        guard case .rejected = try await store.undoEpisodeMark(stale),
              case .rejected = try await store.markNextEpisodeWatched(for: entry)
        else { Issue.record("Obsolete action accepted"); return }
        let current = try await store.continueWatchingSnapshot()
        #expect(current.entries.first?.nextEpisode.title.string == "First Snow")
    }
}
#endif
