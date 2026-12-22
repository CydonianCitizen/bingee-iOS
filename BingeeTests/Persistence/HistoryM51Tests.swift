import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(2)))
struct HistoryM51Tests {
    private let rome = TimeZone(identifier: "Europe/Rome")!
    private let la = TimeZone(identifier: "America/Los_Angeles")!
    private let instant = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    @Test func sealedHistoryAndRestoreObservation() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ios-bootstrap-v2/backup")
        let data = try Data(contentsOf: root.appendingPathComponent("expected/parity-projection.json"))
        let expected = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let service = BackupRestoreService(database: db, clock: { instant }, timeZone: { rome })
        let plan = try await service.prepareImport(from: root.appendingPathComponent("fixtures/valid-v3-parity.json"))
        var stream = store.observeHistory(.init(filter: .series)).makeAsyncIterator()
        let empty = try #require(await stream.next())
        #expect(empty.total == 0)
        let outcome = try await service.applyRestore(plan: plan,
            confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)
        let restored = try #require(await stream.next())
        #expect(restored.scope.generation.isMultiple(of: 2))
        #expect(restored.scope.filter == .series && restored.total == 2)
        #expect(restored.scope.generation != empty.scope.generation)
        let language = try await db.coordinationState().language
        #expect(language == .italian)
        let page = try await store.history()
        let movie = try #require(page.entries.first)
        let episodes = page.entries.flatMap(\.children)
        let days = Set(page.entries.dropFirst().map { $0.id.day.iso8601 })
        #expect(days.count == 1)
        let actual: NSDictionary = [
            "movie": ["externalId": movie.id.media.identifier.canonical.string, "civilDate": movie.id.day.iso8601],
            "episodeDay": try #require(days.first),
            "episodeExternalIds": episodes.map { $0.id.identifier.canonical.string },
            "specialEpisodeExternalIds": episodes.filter { $0.season == 0 }.map { $0.id.identifier.canonical.string }
        ]
        #expect(actual == expected["history"] as? NSDictionary)
        #expect(page.total == 3 && page.factCount == 5)
        #expect(movie.movieWatch?.nanoseconds == 125001009)
        #expect(episodes.first?.watched.nanoseconds == 125001009)
        #expect(episodes[1].watched < episodes[2].watched)
        #expect(page.entries.last?.completion?.nanoseconds == 125001000)
        let stale = restored.children(of: restored.entries[0])
        let again = try await service.prepareImport(from: root.appendingPathComponent("fixtures/valid-v3-parity.json"))
        _ = try await service.applyRestore(plan: again, confirmation: .confirmReplaceAllPortableData(for: again))
        let fresh = try await store.history(stale)
        #expect(fresh.scope.generation != restored.scope.generation)
        #expect(fresh.entries == restored.entries)
        #expect(!fresh.hasPreviousChildren(fresh.entries[0].id))
    }

    @Test func zoneDSTManualDayFutureRolloverAndEdits() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let zone = OSAllocatedUnfairLock(initialState: rome)
        let clock = OSAllocatedUnfairLock(initialState: instant)
        let store = PersonalTrackingStore(database: db, clock: { clock.withLock { $0 } },
                                           timeZone: { zone.withLock { $0 } })
        try await HomeFixture.seed(db)
        try await db.write { conn in
            try conn.execute(sql: """
                DELETE FROM library_membership WHERE media_id IN (1,3,4);
                INSERT INTO abandoned_series(media_id) VALUES (2);
                UPDATE portable_preferences SET hide_spoilers=1;
                DELETE FROM release_events;
                UPDATE media SET release_day=NULL WHERE kind='MOVIE';
                UPDATE episodes SET air_day=0;
                INSERT INTO movie_viewing VALUES (3,0,123,0),(4,-1,999999999,NULL),(5,0,0,30000);
                UPDATE episode_viewing SET watched_ns=999999999, watched_s=CASE episode_id
                    WHEN 10 THEN ? WHEN 11 THEN ? ELSE ? END;
                """, arguments: [
                    PortableInstant(iso8601: "2026-03-29T00:59:59Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-03-29T01:00:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-06-02T23:00:00Z")!.epochSeconds
                ])
        }
        var updates = store.observeHistory(.init()).makeAsyncIterator()
        let initial = try #require(await updates.next())
        #expect(initial.total == 3 && initial.factCount == 4)
        #expect(initial.entries.prefix(2).allSatisfy { $0.id.day.epochDay == 0 })
        let series = try #require(initial.entries.last)
        #expect(series.id.media.identifier.canonical.string == "1")
        #expect(series.count == 2 && series.id.day.iso8601 == "2026-03-29")
        #expect(series.children.compactMap(\.title) == ["Departure", "Signal Fires"])
        zone.withLock { $0 = la }
        store.refreshProjections()
        let shifted = try #require(await updates.next())
        #expect(shifted.scope.today == initial.scope.today)
        #expect(shifted.entries.map { $0.id.day.iso8601 } == ["1969-12-31","1970-01-01","2026-03-28","2026-06-02"])
        #expect(shifted.entries[1].manualDay?.epochDay == 0)
        #expect(shifted.entries.last?.title == "After the Tide")
        zone.withLock { $0 = rome }
        clock.withLock { $0 = instant.adding(seconds: 86400)! }
        store.refreshProjections()
        let tomorrow = try #require(await updates.next())
        #expect(tomorrow.entries.last?.id.day.iso8601 == "2026-06-03")
        try await db.write { conn in
            try conn.execute(sql: "UPDATE media SET title=CAST('Updated' AS BLOB) WHERE id=2")
        }
        let refreshed = try #require(await updates.next())
        #expect(refreshed.entries.last?.title == "Updated")
        let movie = initial.entries[0].id.media
        _ = try await store.setMovieWatchedDate(.custom(initial.scope.today), for: movie)
        let changed = try #require(await updates.next())
        #expect(changed.entries.contains { $0.id.media == movie && $0.id.day == initial.scope.today })
        let child = series.children[0]
        _ = try await store.editEpisodeWatchedDate(for: child.id, expectedWatchedAt: child.watched,
                                                   to: initial.scope.today)
        let edited = try #require(await updates.next())
        #expect(edited.entries.contains { $0.id.day == initial.scope.today && $0.children.first?.watched.nanoseconds == 999999999 })
        _ = try await store.markEpisodeUnwatched(reference: child.id)
        _ = try await store.markMovieUnwatched(for: movie)
        let final = try await store.history()
        #expect(!final.entries.contains { $0.id.media == movie })
        #expect(!final.entries.flatMap(\.children).contains { $0.id == child.id })
    }

    @Test func autumnOverlapAndExactMidnight() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let now = PortableInstant(iso8601: "2026-10-25T18:00:00Z")!
        let store = PersonalTrackingStore(database: db, clock: { now }, timeZone: { rome })
        try await HomeFixture.seed(db)
        try await db.write { conn in
            try conn.execute(sql: """
                UPDATE episode_viewing SET watched_s=CASE episode_id
                    WHEN 10 THEN ? WHEN 11 THEN ? ELSE ? END;
                INSERT INTO movie_viewing VALUES (3,?,999999999,NULL),(4,?,0,NULL);
                INSERT INTO series_completion VALUES (2,0,0,0);
                """, arguments: [
                    PortableInstant(iso8601: "2026-10-25T00:30:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T01:30:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T23:00:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T22:59:59Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T23:00:00Z")!.epochSeconds
                ])
        }
        let page = try await store.history()
        #expect(page.total == 2 && page.factCount == 3)
        #expect(page.entries.allSatisfy { $0.id.day.iso8601 == "2026-10-25" })
        #expect(page.entries.first?.movieWatch?.nanoseconds == 999999999)
        #expect(page.entries.last?.children.count == 2)
        #expect(page.entries.allSatisfy { $0.completion == nil })
    }

    @Test func equalDayWindowsBidirectionalChildrenAndDeletedAnchor() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        try await db.write { conn in
            try conn.execute(sql: """
                WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<3000)
                INSERT INTO media(id,kind,title) SELECT i,'MOVIE',CAST('Movie '||i AS BLOB) FROM seq;
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) SELECT 'TMDB',kind,id,id,0 FROM media;
                INSERT INTO movie_viewing SELECT id,0,0,NULL FROM media;
                INSERT INTO media(id,kind,title) VALUES(3001,'SERIES',X'41');
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB','SERIES',1,3001,0),('TMDB','SERIES',91,3001,1);
                INSERT INTO seasons(id,media_id,external_id,position) VALUES(1,3001,1,1);
                INSERT INTO episodes(id,season_id,external_id,position,title)
                    SELECT id,1,3001-id,id,title FROM media WHERE kind='MOVIE';
                INSERT INTO episode_viewing SELECT id,0,123 FROM episodes;
                """)
        }
        // This fixture owns one in-memory DatabaseQueue. Track only timings, never statement values.
        let profiles = OSAllocatedUnfairLock(initialState: [String: [TimeInterval]]())
        try await db.read { conn in
            conn.trace(options: .profile) { event in
                guard case let .profile(statement, duration) = event else { return }
                let sql = statement.sql
                if sql.hasPrefix("WITH facts") || sql.hasPrefix("WITH wanted") {
                    let key = sql.hasPrefix("WITH facts") ? "parents" : "children"
                    profiles.withLock { $0[key, default: []].append(duration) }
                }
            }
        }
        let start = ContinuousClock.now
        let latest = try await store.history()
        let loaded = ContinuousClock.now
        #expect(latest.total == 3001 && latest.factCount == 6000)
        #expect(latest.entries.count == 30 && latest.earlier && !latest.later)
        let group = try #require(latest.entries.last)
        #expect(group.id.media.kind == .tvSeries && group.count == 3000 && group.more)
        #expect(group.children.map(\.number) == Array(1...20))
        let more = try await store.history(latest.children(of: group))
        let childTime = ContinuousClock.now
        #expect(more.entries.last?.children.map(\.number) == Array(21...40))
        var window = latest
        let keys = (1...3000).map { String($0) }.sorted() + ["1"]
        for index in 1...4 {
            window = try await store.history(window.request(.earlier))
            let end = keys.count - max(0, index - 2) * 30
            let expected = Array(keys[(keys.count - (index + 1) * 30)..<end])
            #expect(window.entries.map { $0.id.media.identifier.canonical.string } == expected)
            #expect(window.entries.count <= 90)
        }
        let paged = ContinuousClock.now
        print("M51 baseline first=\(start.duration(to: loaded)) children=\(loaded.duration(to: childTime)) fourEarlier=\(childTime.duration(to: paged))")
        try await db.read { conn in conn.trace(nil) }
        let samples = profiles.withLock { $0 }
        print("M51 SQL seconds \(samples)")
        #expect(samples["parents"]?.count == 6)
        #expect(samples["children"]?.count == 4)
        for _ in 0..<2 { window = try await store.history(window.request(.later)) }
        #expect(window.entries.map { $0.id.media.identifier.canonical.string } == Array(keys.suffix(90)))
        #expect(!window.later)
        let anchor = window.entries[0]
        let previous = window.request()
        _ = try await store.markMovieUnwatched(for: anchor.id.media)
        let reset = try await store.history(previous)
        #expect(reset.entries == latest.entries)
        var filtered = more.request()
        filtered.filter = .movies
        let films = try await store.history(filtered)
        #expect(films.total == 2999 && films.entries.allSatisfy { $0.movieWatch != nil })
    }
}
