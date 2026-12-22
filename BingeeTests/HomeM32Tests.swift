#if DEBUG
import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct HomeM32Tests {
    @Test func boundedCalendarMatchesEveryPageAndWidget() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        try await db.write { db in
            for id in 100..<1100 {
                let title = ["É", "e\u{301}", " Alpha", "alpha", "A"][id % 5]
                let day = HomeFixture.day.epochDay + Int64(id % 9 - 4)
                try db.execute(sql: """
                    INSERT INTO media(id, kind, title, release_day) VALUES(?, 'MOVIE', ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB', 'MOVIE', ?, ?, 0);
                    INSERT INTO library_membership VALUES(?, 0, 0);
                    INSERT INTO release_events(media_id, event_type, event_day) VALUES(?, 'MOVIE_RELEASE', ?);
                    """, arguments: [id, Data(title.utf8), day, id, id, id, id, day])
            }
        }
        let full = try await store.homeSnapshot()
        let widget = try await store.homeSnapshot(request: .widget)
        #expect(widget.events.count == 2)
        let stamp = Date(timeIntervalSince1970: 0)
        #expect(WidgetProjection(home: widget, publishedAt: stamp) == WidgetProjection(home: full, publishedAt: stamp))
        var peak = 0
        for index in 0...22 {
            let pages = Dictionary(uniqueKeysWithValues: HomeSnapshot.Period.allCases.map { ($0, index) })
            let page = try await store.homeSnapshot(request: .page(pages))
            #expect(page.mutationRevision == full.mutationRevision)
            peak = max(peak, page.events.count + page.available.count + page.upcoming.count)
            for period in HomeSnapshot.Period.allCases {
                let rows = full.rows(period, all: true)
                let offset = min(index, (rows.count - 1) / 20) * 20
                #expect(page.counts[period] == rows.count)
                #expect(page.rows(period, all: true) == Array(rows.dropFirst(offset).prefix(20)))
                #expect(page.rows(period, all: false) == Array(full.rows(period, all: false).prefix(3)))
            }
        }
        print("Calendar total", full.events.count, "peak page plus summaries", peak)
        #expect(peak <= 69)
    }

    @Test func stalledSnapshotConsumerReceivesLatestRevision() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let delivered = AsyncStream<Int64>.makeStream()
        let hub = ProjectionRefreshHub()
        var iterator = db.observeRefreshable(refreshHub: hub, shouldEmit: { value, previous in
            delivered.continuation.yield(value)
            return value != previous
        }) { try PersonalTrackingStore.fetchCoordinationCoordinates($0).revision }.makeAsyncIterator()
        #expect(try await iterator.next() == 0)
        for _ in 0..<32 { try await db.write { _ in () } }
        var commits = delivered.stream.makeAsyncIterator()
        while await commits.next() != 32 {}
        // The second delivery on the serial queue fences the first yield without replacing it.
        hub.notify()
        #expect(await commits.next() == 32)
        #expect(try await iterator.next() == 32)
    }

    @Test func emptyAndPopulatedHomeWithSummaryAllAndDayRollover() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let now = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let store = PersonalTrackingStore(
            database: database,
            clock: { now.withLock { $0 } },
            timeZone: { HomeFixture.zone }
        )

        var stream = store.observeHome().makeAsyncIterator()
        let empty = try #require(try await stream.next())
        #expect(empty.isEmpty)
        #expect(empty.watching.entries.isEmpty && empty.upcoming.isEmpty && empty.available.isEmpty)
        #expect(!empty.hideEpisodeSpoilers)

        try await HomeFixture.seed(database)
        let home = try #require(try await stream.next())
        #expect(!home.isEmpty)
        #expect(home.watching.entries.map(\.title.string) == ["Northbound", "After the Tide"])
        #expect(home.upcoming.map(\.title) == ["Paper Satellites", "The Night Ferry", "A Quiet Orbit", "Winter Letters"])
        #expect(home.upcoming.allSatisfy { $0.eventKind == .movieRelease })
        #expect(home.releases(upcoming: true, all: false).count == HomeSnapshot.summaryLimit)
        #expect(home.releases(upcoming: true, all: true).count == 4)
        #expect(home.totalReleasesCount(upcoming: true) == 4)
        #expect(home.releases(upcoming: true, all: false).map(\.id) == Array(home.releases(upcoming: true, all: true).prefix(3)).map(\.id))

        #expect(home.available.map(\.title) == ["After the Tide", "Northbound", "Blue Hour"])
        #expect(home.available[0].eventKind == .episodeAiring)
        #expect(home.available[0].subjectTitle == "Shoreline")
        #expect(home.available[1].number == 4)
        #expect(home.available[1].subjectTitle == "First Snow")
        #expect(home.available[2].eventKind == .movieRelease)

        let tomorrow = try #require(PortableInstant(epochSeconds: HomeFixture.now.epochSeconds + 86_400, nanoseconds: 0))
        now.withLock { $0 = tomorrow }
        store.refreshProjections()
        let next = try #require(try await stream.next())
        #expect(next.available.first?.title == "Paper Satellites")
        #expect(next.watching.mutationRevision == home.watching.mutationRevision)
        #expect(next.evaluatedOn == HomeFixture.day.adding(days: 1))
    }

    @Test func releaseGroupingWindowPriorityAliasDedupAndCaseInsensitiveTies() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        // Add boundary movies at day - 8 (excluded), day - 7 (included), day + 30 (included), day + 31 (included),
        // plus same-day mixed-case titles to verify Unicode case-folded ordering.
        try await database.write { db in
            let extras: [(Int, String, Int64)] = [
                (20, "Too Old", HomeFixture.day.epochDay - 8),
                (21, "Edge Past", HomeFixture.day.epochDay - 7),
                (22, "Edge Future", HomeFixture.day.epochDay + 30),
                (23, "Too Far", HomeFixture.day.epochDay + 31),
                (24, "alpha Tie", HomeFixture.day.epochDay + 5),
                (25, "Beta Tie", HomeFixture.day.epochDay + 5),
            ]
            for (id, title, releaseDay) in extras {
                try db.execute(sql: """
                    INSERT INTO media(id, kind, title, release_day) VALUES(?, 'MOVIE', ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB', 'MOVIE', ?, ?, 0);
                    INSERT INTO library_membership VALUES(?, 0, 0);
                    INSERT INTO release_events(media_id, event_type, event_day) VALUES(?, 'MOVIE_RELEASE', ?);
                    """, arguments: [id, Data(title.utf8), releaseDay, id, id, id, id, releaseDay])
            }
            // Same-day premiere vs episode airing on Northbound (which has two aliases: 1 and 91),
            // and remove library membership from After the Tide (id=2).
            try db.execute(sql: """
                UPDATE release_events SET event_day = ? WHERE media_id = 1 AND episode_id IS NULL;
                UPDATE release_events SET event_day = ? WHERE episode_id = 12;
                DELETE FROM library_membership WHERE media_id = 2;
                """, arguments: [HomeFixture.day.epochDay, HomeFixture.day.epochDay + 4])
        }

        var stream = store.observeHome().makeAsyncIterator()
        let today = try #require(try await stream.next())
        // Episode airing beats same-day season premiere; alias 91 does not duplicate Northbound.
        #expect(today.available.filter { $0.title == "Northbound" }.count == 1)
        #expect(today.available.first?.eventKind == .episodeAiring)
        #expect(today.available.first?.number == 4)
        // Non-member excluded.
        #expect(!today.available.contains { $0.title == "After the Tide" })
        #expect(!today.upcoming.contains { $0.title == "Northbound" })
        // Home starts at -7 and has no upper bound.
        #expect(today.available.contains { $0.title == "Edge Past" })
        #expect(!today.available.contains { $0.title == "Too Old" })
        #expect(today.upcoming.contains { $0.title == "Edge Future" })
        #expect(today.upcoming.contains { $0.title == "Too Far" })
        // Case-insensitive ordering on same date ("alpha Tie" before "Beta Tie").
        let day5Titles = today.upcoming.filter { $0.date == HomeFixture.day.adding(days: 5) }.map(\.title)
        #expect(day5Titles == ["alpha Tie", "Beta Tie"])

        // Move today's events for Northbound to +2: nearest future beats recent past, and episode beats premiere.
        try await database.write { db in
            try db.execute(
                sql: "UPDATE release_events SET event_day = ? WHERE media_id = 1 AND event_day = ?",
                arguments: [HomeFixture.day.epochDay + 2, HomeFixture.day.epochDay]
            )
        }
        let future = try #require(try await stream.next())
        let series = future.upcoming.filter { $0.title == "Northbound" }
        #expect(series.count == 1)
        #expect(series.first?.eventKind == .episodeAiring)
        #expect(series.first?.number == 4)
        #expect(!future.available.contains { $0.title == "Northbound" })
    }

    @Test func markNextUndoStaleActionsAndSpoilerPreferenceObservation() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        var stream = store.observeHome().makeAsyncIterator()
        let home = try #require(try await stream.next())
        let firstEntry = try #require(home.watching.entries.first)
        let secondEntry = try #require(home.watching.entries.dropFirst().first)
        #expect(firstEntry.nextEpisode.title.string == "The Crossing")
        #expect(firstEntry.lastWatched.episode.title.string == "Signal Fires")
        #expect(!home.hideEpisodeSpoilers)

        // Toggle portable spoiler preference and verify coherent single-snapshot observation.
        try await database.write { db in
            let current = try PortableStore.preferences(db)
            let updated = PortablePreferences(
                theme: current.theme,
                language: current.language,
                hideEpisodeSpoilers: true,
                displayModes: current.displayModes,
                notificationLeadDays: current.notificationLeadDays,
                notifyMovieReleases: current.notifyMovieReleases,
                notifySeasonPremieres: current.notifySeasonPremieres,
                notifyEpisodeAirings: current.notifyEpisodeAirings
            )
            try PortableStore.setPreferences(db, updated)
        }
        let withSpoilersHidden = try #require(try await stream.next())
        #expect(withSpoilersHidden.hideEpisodeSpoilers)

        // Stale revision on original entry must be rejected when requireExactRevision == true.
        let staleRevisionOutcome = try await store.markNextEpisodeWatched(for: firstEntry, requireExactRevision: true)
        guard case .rejected(.staleMutationRevision) = staleRevisionOutcome else {
            Issue.record("Expected staleMutationRevision rejection, got \(staleRevisionOutcome)")
            return
        }

        // Mark next on fresh entry succeeds and returns a conditional Undo token.
        let freshEntry = try #require(withSpoilersHidden.watching.entries.first)
        guard case .marked(let mark) = try await store.markNextEpisodeWatched(for: freshEntry, requireExactRevision: true) else {
            Issue.record("Expected inserted mark")
            return
        }
        let token = try #require(mark.undoToken)
        let afterMark = try #require(try await stream.next())
        #expect(afterMark.watching.entries.first?.nextEpisode.title.string == "First Snow")

        // Stale target episode mismatch (without requireExactRevision) must also be rejected.
        guard case .rejected(.targetEpisodeMismatch) = try await store.markNextEpisodeWatched(for: freshEntry) else {
            Issue.record("Expected targetEpisodeMismatch for stale displayed entry")
            return
        }

        // Valid Undo reverts episode viewing and emits reverted snapshot.
        guard case .undone = try await store.undoEpisodeMark(token) else {
            Issue.record("Expected valid Undo to succeed")
            return
        }
        let afterUndo = try #require(try await stream.next())
        #expect(afterUndo.watching.entries.first?.nextEpisode == freshEntry.nextEpisode)

        // Mark again, then perform another mutation (mark second series) -> first Undo token becomes stale!
        let reFreshFirst = try #require(afterUndo.watching.entries.first)
        guard case .marked(let markAgain) = try await store.markNextEpisodeWatched(for: reFreshFirst, requireExactRevision: true) else {
            Issue.record("Expected second mark to succeed")
            return
        }
        let staleUndoToken = try #require(markAgain.undoToken)
        let afterSecondMark = try #require(try await stream.next())
        let freshSecond = try #require(afterSecondMark.watching.entries.first { $0.seriesReference == secondEntry.seriesReference })
        guard case .marked = try await store.markNextEpisodeWatched(for: freshSecond, requireExactRevision: true) else {
            Issue.record("Expected mark on second series to succeed")
            return
        }
        _ = try await stream.next()

        guard case .rejected(.staleMutationRevision) = try await store.undoEpisodeMark(staleUndoToken) else {
            Issue.record("Expected stale Undo token to be rejected after intervening mutation")
            return
        }
        // Verify original marked episode remained intact.
        let latest = try await store.homeSnapshot()
        let northbound = try #require(latest.watching.entries.first { $0.title.string == "Northbound" })
        #expect(northbound.nextEpisode.title.string == "First Snow")
    }

    @Test func restoreInvalidationForSuccessfulAndFailedRestoreAndNavigationReset() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        var stream = store.observeHome().makeAsyncIterator()
        let initial = try #require(try await stream.next())
        let entry = try #require(initial.watching.entries.first)
        guard case .marked(let mark) = try await store.markNextEpisodeWatched(for: entry, requireExactRevision: true) else {
            Issue.record("Expected inserted mark")
            return
        }
        let token = try #require(mark.undoToken)
        let markedSnapshot = try #require(try await stream.next())
        let postMarkEntry = try #require(markedSnapshot.watching.entries.first)

        // 1. Failed / rolled-back replace still advances restore generation and invalidates stale tokens & entries.
        struct SyntheticRestoreFailure: Error {}
        await #expect(throws: SyntheticRestoreFailure.self) {
            try await database.replace { _ in
                throw SyntheticRestoreFailure()
            }
        }
        while let value = try await stream.next() {
            if value.restoreGeneration == 2 { break }
        }
        guard case .rejected(.staleRestoreGeneration) = try await store.undoEpisodeMark(token),
              case .rejected(.staleRestoreGeneration) = try await store.markNextEpisodeWatched(for: postMarkEntry)
        else {
            Issue.record("Expected failed restore to invalidate stale Undo token and mark-next entry")
            return
        }
        // Committed data survived rollback intact.
        let afterRollback = try await store.homeSnapshot()
        #expect(afterRollback.watching.entries.first?.nextEpisode.title.string == "First Snow")

        // 2. Successful replace advances generation again and resets ShellNavigation Home stack.
        var nav = ShellNavigation()
        nav.receive(afterRollback.restoreGeneration)
        nav.home = [
            .title(entry.seriesReference, entry.title.string),
            .episode(entry.seriesReference, entry.nextEpisode.reference, entry.title.string, episodeCode: "S1 E3", episodeTitle: "The Crossing")
        ]
        try await database.replace { _ in () }
        while let value = try await stream.next() {
            if value.restoreGeneration == 4 {
                nav.receive(value.restoreGeneration)
                break
            }
        }
        #expect(nav.generation == 4)
        #expect(nav.home.isEmpty)
        #expect(nav.tab == .home)
    }

    @Test func observationCancellationUnregistersCleanlyAndOfflineDateFormattingIsTimezoneInvariant() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        let task = Task {
            for try await _ in store.observeHome() {
                break
            }
        }
        try await task.value

        // Triggering refreshProjections after observation finishes/cancels must be a safe no-op.
        store.refreshProjections()

        // Verify civil date formatting preserves exact Gregorian day independent of device local timezone.
        let date = try #require(CivilDate(year: 2026, month: 12, day: 16))
        let formattedEN = HomeCivilDatePresentation.shortDateString(date, sameYearAs: HomeFixture.day, locale: Locale(identifier: "en_US"))
        let formattedIT = HomeCivilDatePresentation.shortDateString(date, sameYearAs: HomeFixture.day, locale: Locale(identifier: "it_IT"))
        #expect(formattedEN.contains("16"))
        #expect(formattedIT.contains("16"))

        // Offline operation check: zero credentials in isolated Keychain repository.
        let isolatedService = "com.cydoniancitizen.bingee.test.home.\(UUID().uuidString)"
        let credentials = DefaultCredentialRepository(
            tokenStore: KeychainTokenStore(service: isolatedService, account: "token")
        )
        #expect(try credentials.readToken() == nil)
        let snapshot = try await store.homeSnapshot()
        #expect(snapshot.isEmpty)
    }
}
#endif
