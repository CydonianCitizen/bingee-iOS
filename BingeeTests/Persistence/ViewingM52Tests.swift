import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(2)))
struct ViewingM52Tests {
    private let rome = TimeZone(identifier: "Europe/Rome")!
    private let la = TimeZone(identifier: "America/Los_Angeles")!
    private let instant = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    @Test func statisticsFixtureJune2025() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        try await HomeFixture.seedM33(db)
        try await HomeFixture.seedViewing(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let june = try await store.viewingStatistics(year: 2025).months[5]
        #expect(june.episodes.count == 1)
        #expect(june.movies.count == 0)
        #expect(june.totalMinutes == 51)
    }

    @Test func sealedViewingAndRestoreObservation() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ios-bootstrap-v2/backup")
        let data = try Data(contentsOf: root.appendingPathComponent("expected/parity-projection.json"))
        let expected = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        _ = try await store.setLanguage(.italian)
        let service = BackupRestoreService(database: db)
        var stream = store.observeViewing().makeAsyncIterator()
        let empty = try #require(await stream.next())
        #expect(empty.years == 2026...2026 && empty.year == 2026)
        #expect(empty.lifetime.isEmpty && !empty.lifetime.incomplete)
        #expect(empty.months == Array(repeating: ViewingActivity(), count: 12))
        #expect(empty.ratings.counts == Array(repeating: 0, count: 10))
        #expect(empty.ratings.relative == Array(repeating: 0.0, count: 10))
        #expect(empty.ratings.average == nil && empty.taste.isEmpty)
        try await HomeFixture.seedM33(db)
        let previous = try #require(await stream.next())
        #expect(previous.ratings.titles.contains { $0.title == "Northbound" })
        let replacement = try await service.prepareImport(from: ConformanceHarnessSupport.parity)
        let outcome = try await service.applyRestore(plan: replacement,
            confirmation: .confirmReplaceAllPortableData(for: replacement))
        #expect(outcome.didCommitDatabaseChanges)
        let offline = try #require(await stream.next())
        #expect(offline.lifetime.episodes.incomplete)
        try await ConformanceHarnessSupport.enrich(db)
        let result = try #require(await stream.next())
        #expect(!result.ratings.titles.contains { $0.title == "Northbound" })
        #expect(result.generation > previous.generation && result.generation.isMultiple(of: 2))
        #expect(try await db.coordinationState().language == .italian)
        #expect(try await store.viewingStatistics() == result)
        let oracle = try #require(expected["viewingStatistics"] as? NSDictionary)
        let counts = try #require(oracle["watchedRatingCounts"] as? [String: Int])
        #expect(result.ratings.counts == (1...10).map { counts[String($0)] ?? 0 })
        #expect(result.ratings.average == oracle["watchedRatingAverage"] as? Double)
        let formatted = result.ratings.formattedAverage(Locale(identifier: "it_IT"))
        #expect(formatted == oracle["localizedAverageValue"] as? String)
        let taste = try #require(result.taste[.all])
        #expect(taste.radar.isEmpty)
        let genres: NSArray = taste.genres.map {
            ["source": $0.id.provider.rawValue, "genreId": $0.id.id, "titleCount": $0.count] as NSDictionary
        } as NSArray
        #expect(genres == oracle["tasteAll"] as? NSArray)
        print("M53 sealed", result.ratings.counts, formatted ?? "", genres)
        let actual: NSDictionary = [
            "watchedMovies": result.lifetime.movies.count,
            "completedSeries": result.completedSeries,
            "watchedRegularEpisodes": result.lifetime.episodes.count,
            "movieMinutes": result.lifetime.movies.minutes,
            "seriesMinutes": result.lifetime.episodes.minutes,
            "totalMinutes": result.lifetime.totalMinutes,
            "seriesMinutesIncomplete": result.lifetime.episodes.incomplete
        ]
        for key in actual.allKeys {
            #expect(actual[key] as? NSNumber == oracle[key] as? NSNumber)
        }
        let minutes = try #require(oracle["minutesByMonth"] as? [String: Int64])
        #expect(result.months.count == 12 && result.year == 2026)
        for (index, bucket) in result.months.enumerated() {
            let key = String(format: "2026-%02d", index + 1)
            #expect(bucket.totalMinutes == minutes[key] ?? 0)
            if minutes[key] == nil { #expect(bucket == ViewingActivity()) }
        }
        #expect(result.months[4].movies == result.lifetime.movies)
        #expect(result.months[5].episodes == result.lifetime.episodes)
        #expect(result.lifetime.episodes.unknown == 1)
    }

    @Test func coverageAbandonmentRolloverAndRuntimeEnrichment() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let clock = OSAllocatedUnfairLock(initialState: instant)
        let store = PersonalTrackingStore(database: db, clock: { clock.withLock { $0 } }, timeZone: { rome })
        try await HomeFixture.seed(db)
        try await db.write { conn in
            try conn.execute(sql: """
                DELETE FROM episode_viewing WHERE episode_id=20;
                UPDATE episode_viewing SET watched_s=0;
                UPDATE episodes SET air_day=CASE WHEN id IN (10,11) THEN 0 ELSE ? END;
                INSERT INTO series_completion VALUES (1,0,0,NULL),(2,0,0,NULL);
                UPDATE seasons SET declared_count=5 WHERE id=1;
                """, arguments: [instant.civilDate(in: rome)!.epochDay + 1])
        }
        var updates = store.observeViewing(year: 1970).makeAsyncIterator()
        let partial = try #require(await updates.next())
        #expect(partial.completedSeries == 0 && partial.lifetime.episodes.count == 2)
        #expect(partial.lifetime.incomplete && partial.lifetime.totalMinutes == 0)
        #expect(partial.months[0].episodes.unknown == 2)
        try await db.write { conn in
            try conn.execute(sql: """
                UPDATE seasons SET declared_count=4 WHERE id=1;
                UPDATE episodes SET runtime_minutes=2147483647;
                """)
        }
        let complete = try #require(await updates.next())
        #expect(complete.completedSeries == 1 && complete.lifetime.totalMinutes == 4294967294)
        #expect(complete.months[0] == complete.lifetime && !complete.lifetime.incomplete)
        let series = try #require(try await store.history().entries.first).id.media
        _ = try await store.abandonSeries(reference: series)
        let abandoned = try #require(await updates.next())
        #expect(abandoned.completedSeries == 0 && abandoned.lifetime == complete.lifetime)
        _ = try await store.resumeSeries(reference: series)
        let resumed = try #require(await updates.next())
        #expect(resumed.completedSeries == 1)
        try await db.write { try $0.execute(sql: "DELETE FROM library_membership") }
        // Observe rollover from a fresh post-removal snapshot, after the membership revision.
        var offline = store.observeViewing(year: 1970).makeAsyncIterator()
        let outside = try #require(await offline.next())
        #expect(outside.completedSeries == 1 && outside.lifetime == complete.lifetime)
        clock.withLock { $0 = instant.adding(seconds: 86400)! }
        store.refreshProjections()
        let tomorrow = try #require(await offline.next())
        #expect(tomorrow.today != outside.today && tomorrow.revision == outside.revision)
        #expect(tomorrow.completedSeries == 0 && tomorrow.lifetime == complete.lifetime)
        let history = try await store.history()
        #expect(history.entries.first?.completion != nil)
    }

    @Test func civilMonthsZonesAndManualDates() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let zone = OSAllocatedUnfairLock(initialState: rome)
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { zone.withLock { $0 } })
        try await HomeFixture.seed(db)
        try await db.write { conn in
            try conn.execute(sql: """
                DELETE FROM episode_viewing;
                DELETE FROM library_membership;
                DELETE FROM release_events;
                UPDATE media SET release_day=NULL WHERE kind='MOVIE';
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB','MOVIE',1,3,1);
                INSERT INTO movie_viewing VALUES(3,?,999999999,NULL),(4,0,0,?),(5,0,0,30000);
                UPDATE media SET runtime_minutes=90 WHERE id=3;
                """, arguments: [PortableInstant(iso8601:"2025-12-31T23:00:00Z")!.epochSeconds,
                                  CivilDate(iso8601:"2026-03-01")!.epochDay])
        }
        var updates = store.observeViewing(year: 2024).makeAsyncIterator()
        let a = try #require(await updates.next())
        #expect(a.year == 2026 && a.years == 2026...2026)
        #expect(a.lifetime.movies.count == 3 && a.lifetime.movies.unknown == 2)
        #expect(a.months[0].totalMinutes == 90 && a.months[2].movies.unknown == 1)
        #expect(a.months.reduce(0) { $0 + $1.movies.count } == 2)
        zone.withLock { $0 = la }
        store.refreshProjections()
        let b = try #require(await updates.next())
        #expect(b.today == a.today && b.years == 2025...2026)
        #expect(b.months[0].isEmpty && b.months[2] == a.months[2])
        #expect(try await store.viewingStatistics(year: 2025).months[11].totalMinutes == 90)
        let page = try await store.history()
        let movie = try #require(page.entries.first { $0.id.day.iso8601 == "2025-12-31" }).id.media
        _ = try await store.setMovieWatchedDate(.custom(b.today), for: movie)
        let edited = try #require(await updates.next())
        #expect(edited.months[5].totalMinutes == 90 && edited.lifetime == b.lifetime)
        _ = try await store.markMovieUnwatched(for: movie)
        let removed = try #require(await updates.next())
        #expect(removed.lifetime.movies.count == 2 && removed.lifetime.totalMinutes == 0)
    }

    @Test func seasonRefreshChangesCompletionWithoutErasingEvidence() async throws {
        let fixture = try MetadataRefreshM43Tests.Fixture { path, call in
            if path.hasSuffix("/season/1") {
                let date = call == 1 ? "2026-07-01" : "2026-06-01"
                let runtime = call == 1 ? "null" : "42"
                return (200, """
                    {"id":51,"season_number":1,"episodes":[
                      {"id":511,"season_number":1,"episode_number":1,"name":"Arrival",
                       "air_date":"2025-02-01","runtime":\(runtime)},
                      {"id":512,"season_number":1,"episode_number":2,"name":"Return","air_date":"\(date)"}]}
                    """)
            }
            return (200, #"{"id":500,"name":"Coast","seasons":[{"id":51,"season_number":1,"episode_count":2}]}"#)
        }
        let series = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "500")!)
        let season = SeasonNumber(1)!
        try await fixture.refresh.refresh(series)
        try await fixture.refresh.refresh(series, season: season)
        let details = try #require(try await fixture.store.mediaDetailsSnapshot(for: series))
        let episode = try #require(details.seasons.first?.episodes.first)
        _ = try await fixture.store.markEpisodeWatched(reference: episode.reference)
        let before = try await fixture.store.viewingStatistics()
        #expect(before.completedSeries == 1 && before.lifetime.episodes.unknown == 1)
        try await fixture.refresh.refresh(series, season: season, force: true)
        let after = try await fixture.store.viewingStatistics()
        #expect(after.completedSeries == 0 && after.lifetime.episodes.minutes == 42)
        #expect(after.months[5] == after.lifetime && !after.lifetime.incomplete)
        let history = try await fixture.store.history()
        #expect(history.entries.first?.completion != nil)
    }

    @Test func providerRefreshEnrichesUnknownMovie() async throws {
        let fixture = try MetadataRefreshM43Tests.Fixture { _, call in
            (200, call == 1 ? #"{"id":500,"title":"Glacier"}"# :
                #"{"id":500,"title":"Glacier","runtime":112}"#)
        }
        let movie = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "500")!)
        try await fixture.refresh.refresh(movie)
        _ = try await fixture.store.markMovieWatched(reference: movie)
        var updates = fixture.store.observeViewing().makeAsyncIterator()
        let unknown = try #require(await updates.next())
        #expect(unknown.lifetime.movies.unknown == 1 && unknown.lifetime.totalMinutes == 0)
        try await fixture.refresh.refresh(movie, force: true)
        let enriched = try #require(await updates.next())
        #expect(enriched.revision > unknown.revision)
        #expect(enriched.months[5].movies.minutes == 112 && !enriched.lifetime.incomplete)
        #expect(enriched.lifetime == enriched.months[5])
    }

    @Test func dstAndEpisodeEdits() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let now = PortableInstant(iso8601: "2026-10-25T18:00:00Z")!
        let store = PersonalTrackingStore(database: db, clock: { now }, timeZone: { rome })
        try await HomeFixture.seed(db)
        try await db.write { conn in
            try conn.execute(sql: """
                DELETE FROM release_events;
                UPDATE episodes SET air_day=0;
                UPDATE episode_viewing SET watched_ns=999999999, watched_s=CASE episode_id
                    WHEN 10 THEN ? WHEN 11 THEN ? ELSE ? END;
                INSERT INTO episode_viewing VALUES (12,?,0),(13,?,0);
                """, arguments: [
                    PortableInstant(iso8601: "2026-10-25T00:30:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T01:30:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-10-25T23:00:00Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-03-29T00:59:59Z")!.epochSeconds,
                    PortableInstant(iso8601: "2026-03-29T01:00:00Z")!.epochSeconds
                ])
        }
        var updates = store.observeViewing().makeAsyncIterator()
        let initial = try #require(await updates.next())
        #expect(initial.lifetime.episodes.count == 5 && initial.months[9].episodes.count == 2)
        #expect(initial.months[2].episodes.count == 2)
        let page = try await store.history()
        let overlap = try #require(page.entries.first { $0.id.day.iso8601 == "2026-10-25" })
        let child = try #require(overlap.children.first)
        _ = try await store.editEpisodeWatchedDate(for: child.id, expectedWatchedAt: child.watched,
                                                   to: CivilDate(iso8601: "2026-09-30")!)
        let moved = try #require(await updates.next())
        #expect(moved.months[8].episodes.count == 1 && moved.months[9].episodes.count == 1)
        #expect(moved.lifetime == initial.lifetime)
        _ = try await store.markEpisodeUnwatched(reference: child.id)
        let removed = try #require(await updates.next())
        #expect(removed.lifetime.episodes.count == 4 && removed.months[8].isEmpty)
        _ = try await store.markEpisodeWatched(reference: child.id)
        let restored = try #require(await updates.next())
        #expect(restored.lifetime == initial.lifetime && restored.months == initial.months)
    }

    @Test func sixThousandFacts() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { instant }, timeZone: { rome })
        try await seedM53Facts(db)
        for _ in 0..<5 {
            let start = ContinuousClock.now
            let result = try await store.viewingStatistics(year: 1970)
            print("M53 6000 facts", start.duration(to: .now))
            try await db.read { conn in
                let began = ContinuousClock.now
                let ratings = try PersonalTrackingStore.fetchRatings(conn, watchedOnly: true)
                let split = ContinuousClock.now
                let genres = try PersonalTrackingStore.fetchTaste(conn)
                let end = ContinuousClock.now
                print("M53 ratings", began.duration(to: split), "taste", split.duration(to: end))
                #expect(ratings == result.ratings)
                #expect(genres == result.taste)
            }
            #expect(result.ratings.titles.count == 3001)
            #expect(result.taste[.all]?.genres.count == 20)
            #expect(result.ratings.counts.allSatisfy { $0 >= 300 })
            #expect(result.lifetime.movies.count == 3000 && result.lifetime.episodes.count == 3000)
            #expect(result.months[0] == result.lifetime)
        }
    }
}

func seedM53Facts(_ db: AppDatabase) async throws {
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
            INSERT INTO ratings SELECT id,id%10+1,0,0,id,0 FROM media;
            INSERT INTO media_genres SELECT id,0,CAST('Genre '||(id%20) AS BLOB),'TMDB',id%20+1 FROM media;
            """)
    }
}
