import Foundation
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(2)))
struct ProjectionM54Tests {
    private let rome = TimeZone(identifier: "Europe/Rome")!
    private let instant = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    @Test func sealedDashboardAndHistory() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        _ = try await store.setLanguage(.italian)
        let service = BackupRestoreService(database: db)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ios-bootstrap-v2")
        let data = try Data(contentsOf: root.appendingPathComponent("backup/expected/parity-projection.json"))
        let oracle = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let context = try #require(oracle["context"] as? NSDictionary)
        #expect(context["zone"] as? String == rome.identifier)
        #expect(context["clock"] as? String == "2026-06-02T12:00:00Z")
        #expect(context["providerRefresh"] as? Bool == false)
        #expect(context["language"] as? String == "ITALIAN")
        let fixture = ConformanceHarnessSupport.parity
        func restore() async throws {
            let plan = try await service.prepareImport(from: fixture)
            let outcome = try await service.applyRestore(plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(outcome.didCommitDatabaseChanges)
            try await ConformanceHarnessSupport.enrich(db)
            #expect(try await db.coordinationState().language == .italian)
        }
        // Separate readers with no intervening writer. The dashboard itself is a single read.
        func checkpoint() async throws -> ViewingStatistics {
            var stream = store.observeViewing(year: 2026, dashboard: true).makeAsyncIterator()
            let facts = try #require(await stream.next())
            let page = try await store.history()
            #expect(page.scope.generation == facts.generation && page.scope.revision == facts.revision)
            #expect(facts.dashboard?.mutationRevision == facts.revision)
            #expect(facts.dashboard?.restoreGeneration == facts.generation)
            #expect(Set(page.entries.map(\.id)).count == page.total)
            let regular = page.entries.flatMap(\.children).filter { $0.season > 0 }
            #expect(regular.count == facts.lifetime.episodes.count)
            #expect(page.entries.filter { $0.movieWatch != nil }.count == facts.lifetime.movies.count)
            #expect(facts.year == 2026)
            return facts
        }
        try await restore()
        let baseline = try await checkpoint()
        let page = try await store.history()
        let movie = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "1399")!)
        let series = MediaReference(kind: .tvSeries, identifier: movie.identifier)
        let other = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "1400")!)
        #expect(page.entries.map { $0.id.media } == [movie, series, other])
        #expect(page.entries.map { $0.children.map { $0.id.identifier.canonical.string } } ==
                [[], ["100", "111", "112"], ["211"]])
        #expect(page.entries.flatMap(\.children).allSatisfy { $0.id.identifier.provider == .tmdb })
        let calendar = try #require(oracle["calendar"] as? NSDictionary)
        let home = try #require(calendar["homeIncludes"] as? NSDictionary)
        let releases = try await store.homeSnapshot().releases(upcoming: true, all: true)
        #expect(releases.contains {
            $0.episode?.identifier.canonical.string == home["episodeExternalId"] as? String &&
            $0.date.iso8601 == home["civilDate"] as? String
        })
        let cw = try #require(try await store.continueWatchingSnapshot().entries.first)
        let expected = try #require(oracle["continueWatching"] as? NSDictionary)
        #expect(cw.lastWatched.episode.reference.identifier.canonical.string == expected["latestEpisodeExternalId"] as? String)
        #expect(cw.nextEpisode.reference.identifier.canonical.string == expected["nextEpisodeExternalId"] as? String)
        let child = try #require(page.entries.first(where: { $0.id.media == series })?.children.last)
        let today = CivilDate(iso8601: "2026-06-02")!
        _ = try await store.setMovieWatchedDate(.custom(today), for: movie)
        _ = try await store.editEpisodeWatchedDate(for: child.id, expectedWatchedAt: child.watched, to: today)
        let moved = try await checkpoint()
        #expect(moved.months[5].episodes.count == 3 && moved.months[5].movies.count == 1)
        let dated = try await store.history()
        #expect(dated.entries.contains { $0.id.day == today && $0.children.first?.watched.nanoseconds == child.watched.nanoseconds })
        _ = try await store.markEpisodeUnwatched(reference: child.id)
        #expect(try await checkpoint().lifetime.episodes.count == 2)
        _ = try await store.markEpisodeWatched(reference: child.id)
        #expect(try await checkpoint().lifetime == baseline.lifetime)
        _ = try await store.markMovieUnwatched(for: movie)
        let removed = try await checkpoint()
        #expect(removed.ratings.shelf(9).isEmpty && removed.taste[.movies] == nil)
        _ = try await store.markMovieWatched(reference: movie)
        #expect(try await checkpoint().taste == baseline.taste)
        _ = try await store.removeRating(for: movie)
        #expect(try await checkpoint().ratings.average == 7)
        _ = try await store.setRating(5, for: movie)
        #expect(try await checkpoint().ratings.average == 6)
        _ = try await store.setRating(3, for: movie)
        #expect(try await checkpoint().ratings.average == 5)
        try await restore()
        let fresh = try await checkpoint()
        #expect(fresh.generation > baseline.generation && fresh.ratings == baseline.ratings)
        #expect(fresh.months == baseline.months && fresh.taste == baseline.taste)
        #expect(try await store.history(dated.request()).entries == page.entries)
    }

    @Test func historicalOffsetAcrossYearBoundary() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let zone = try #require(TimeZone(identifier: "Africa/Monrovia"))
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { zone })
        // UTC−00:44:30 in 1970. Two adjacent nanoseconds straddle local New Year.
        try await db.write { conn in
            try conn.execute(sql: """
                INSERT INTO media(id,kind,title) VALUES(1,'MOVIE',X'41'),(2,'MOVIE',X'42');
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) SELECT 'TMDB',kind,id,id,0 FROM media;
                INSERT INTO movie_viewing VALUES(1,2669,999999999,NULL),(2,2670,0,NULL);
                """)
        }
        let page = try await store.history()
        #expect(page.entries.map { $0.id.day.iso8601 } == ["1969-12-31", "1970-01-01"])
        let before = try await store.viewingStatistics(year: 1969)
        let after = try await store.viewingStatistics(year: 1970)
        #expect(before.months[11].movies.count == 1 && after.months[0].movies.count == 1)
        #expect(before.lifetime == after.lifetime && before.lifetime.movies.unknown == 2)
    }

    @Test func repeatedReads() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        try await seedM53Facts(db)
        print("M54 tzdata", TimeZone.timeZoneDataVersion)
        for iteration in 0...20 {
            let start = ContinuousClock.now
            let first = try await store.history()
            let loaded = ContinuousClock.now
            let group = try #require(first.entries.last)
            let cursor = first.children(of: group)
            let beginChild = ContinuousClock.now
            let children = try await store.history(cursor)
            let expanded = ContinuousClock.now
            let second = try await store.history(first.request(.earlier))
            let third = try await store.history(second.request(.earlier))
            let beginPage = ContinuousClock.now
            let older = try await store.history(third.request(.earlier))
            let paged = ContinuousClock.now
            let newer = try await store.history(older.request(.later))
            let back = ContinuousClock.now
            let report = try await store.viewingStatistics(year: 1970)
            let viewed = ContinuousClock.now
            var stream = store.observeViewing(year: 1970, dashboard: true).makeAsyncIterator()
            let preview = try await stream.next()
            let done = ContinuousClock.now
            let parts = try await db.read { conn in
                let t = ContinuousClock.now
                let ratings = try PersonalTrackingStore.fetchRatings(conn, watchedOnly: true)
                let split = ContinuousClock.now
                let taste = try PersonalTrackingStore.fetchTaste(conn)
                let end = ContinuousClock.now
                #expect(ratings == report.ratings && taste == report.taste)
                return [t.duration(to: split), split.duration(to: end)]
            }
            let timings = [start.duration(to: loaded), beginChild.duration(to: expanded),
                           beginPage.duration(to: paged), paged.duration(to: back),
                           back.duration(to: viewed), viewed.duration(to: done)] + parts
            print("M54 ms", iteration, timings.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 })
            #expect(first.entries.count == 30 && first.factCount == 6000)
            #expect(children.entries.last?.children.map(\.number) == Array(21...40))
            #expect(older.entries.count == 90 && newer.entries == third.entries)
            #expect(preview?.dashboard?.mutationRevision == report.revision)
            #expect(preview?.months == report.months && preview?.taste == report.taste)
        }
    }
}
