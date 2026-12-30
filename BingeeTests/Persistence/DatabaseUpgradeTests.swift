import Foundation
import GRDB
import Testing
@testable import Bingee

struct DatabaseUpgradeTests {
    private static let facts = """
        INSERT INTO media(id,kind,title,release_day) VALUES
            (11,'MOVIE',X'41',18000),(22,'SERIES',X'42',19000);
        INSERT INTO library_membership VALUES (11,10,1),(22,12,2);
        INSERT INTO movie_viewing VALUES (11,100,123456789,1);
        INSERT INTO favorites VALUES (22,20,3);
        INSERT INTO ratings VALUES (22,9,30,4,40,5);
        INSERT INTO seasons(id,media_id,external_id,position,air_day) VALUES (33,22,101,1,19001);
        INSERT INTO episodes(id,season_id,external_id,position,title,air_day) VALUES (44,33,102,1,X'43',19002);
        INSERT INTO episode_viewing VALUES (44,1641772800,987654321);
        INSERT INTO release_events(media_id,season_id,event_type,event_day) VALUES (22,33,'SEASON_PREMIERE',19001);
        UPDATE portable_preferences SET language='ITALIAN';
        """

    private static func snapshot(_ db: Database) throws -> [[[DatabaseValue]]] {
        try ["media", "library_membership", "movie_viewing", "favorites", "ratings", "seasons",
             "episodes", "episode_viewing", "release_events", "portable_preferences", "retained_media",
             "foundation_media_items", "media_requirements", "restore_state"].map { table in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY rowid")
            let addedColumn = ["media": "release_year", "episodes": "is_withdrawn"][table]
            let columns = try db.columns(in: table)
            let added = columns.contains { $0.name == addedColumn }
            return rows.map { row in
                let values = Array(row.databaseValues)
                return added ? Array(values.dropLast()) : values
            }
        }
    }

    private static func legacy(_ url: URL, fail: Bool = false) throws -> [[[DatabaseValue]]] {
        let queue = try DatabaseQueue(path: url.path)
        defer { try? queue.close() }
        try LegacySchema27350049.migrator.migrate(queue)
        return try queue.write { db in
            try db.execute(sql: facts)
            try db.execute(sql: """
                INSERT INTO media_aliases VALUES ('TMDB','MOVIE',95396,11),
                    ('TMDB','SERIES',95396,22),('TMDB','SERIES',888002,22);
                INSERT INTO media(id,kind,title) VALUES (55,'MOVIE',X'44');
                INSERT INTO media_aliases VALUES ('TMDB','MOVIE',99,55);
                INSERT INTO retained_media VALUES (55,3,'METADATA_ONLY');
                INSERT INTO foundation_media_items VALUES ('a','movie','A',2001,'watched',7,11,123);
                INSERT INTO release_events(media_id,event_type,event_day) VALUES (11,'MOVIE_RELEASE',18000);
                """)
            if fail {
                try db.execute(sql: """
                    CREATE TRIGGER reject_upgrade BEFORE UPDATE ON media_aliases
                    BEGIN SELECT RAISE(ABORT,'synthetic failure'); END;
                    """)
            }
            return try snapshot(db)
        }
    }

    @Test func upgradePreservesFactsAndResolvesSingleAndAmbiguousIDs() async throws {
        try await withDatabaseLocation { url in
            let before = try Self.legacy(url)
            for _ in 0..<2 {
                let database = try AppDatabase.makeDatabase(at: url)
                defer { try? database.close() }
                #expect(try await database.appliedMigrations() == ["v1_baseline", "v2_custom_lists_release_precision", "v3_local_list_recency", "v4_local_episode_withdrawal",
                                                                    "v5_series_completion_origin", "v6_movie_release_events"])
                let after = try await database.read(Self.snapshot)
                #expect(before == after)
                let ids = try await database.read { db in
                    try String.fetchAll(db, sql: """
                        SELECT media_id||'/'||external_id||'/'||is_alias FROM media_aliases ORDER BY media_id,external_id
                        """)
                }
                #expect(ids == ["11/95396/0","22/95396/1","22/888002/0","55/99/0"])
            }
        }
    }

    @Test func failedUpgradeRollsBackSchemaAndData() async throws {
        try await withDatabaseLocation { url in
            let before = try Self.legacy(url, fail: true)
            #expect(throws: DatabaseError.self) { try AppDatabase.makeDatabase(at: url) }
            let queue = try DatabaseQueue(path: url.path)
            defer { try? queue.close() }
            let after = try await queue.read { db in
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM grdb_migrations") == 8)
                #expect(try !db.columns(in: "media_aliases").contains { $0.name == "is_alias" })
                return try Self.snapshot(db)
            }
            #expect(before == after)
        }
    }

    /// The completion and the viewing share the same instant, which is no evidence of its origin (D-10).
    @Test func localMigrationsKeepCompletionsAndRebuildMovieReleases() async throws {
        try await withDatabaseLocation { url in
            let queue = try DatabaseQueue(path: url.path)
            try AppDatabase.migrator.migrate(queue, upTo: PortableSchema.withdrawalMigration)
            try await queue.write { db in
                try db.execute(sql: Self.facts)
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title,release_day) VALUES (12,'MOVIE',X'44',18001),(13,'MOVIE',X'45',NULL);
                    INSERT INTO media_aliases VALUES ('TMDB','MOVIE',1,11,0),('TMDB','MOVIE',2,12,0),
                        ('TMDB','MOVIE',3,13,0),('TMDB','SERIES',4,22,0);
                    INSERT INTO release_events(media_id,event_type,event_day) VALUES (12,'MOVIE_RELEASE',18001);
                    INSERT INTO series_completion VALUES (22,1641772800,987654321,19005);
                    """)
            }
            try queue.close()
            let series = try testMediaRef(.tvSeries, 4)
            let episode = EpisodeReference(identifier: try PortableStore.tmdbIdentifier(102))
            for pass in 0..<2 {
                let database = try AppDatabase.makeDatabase(at: url)
                defer { try? database.close() }
                let releases = try await database.read { db in
                    try String.fetchAll(db, sql: """
                        SELECT media_id||'/'||event_day FROM release_events
                        WHERE event_type='MOVIE_RELEASE' ORDER BY media_id
                        """)
                }
                #expect(releases == ["11/18000", "12/18001"])
                let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { .gmt })
                #expect(try await store.markEpisodeUnwatched(reference: episode) == (pass == 0))
                let completion = try #require(try await store.seriesCompletion(for: series))
                #expect(completion.completedAt == PortableInstant(epochSeconds: 1_641_772_800, nanoseconds: 987_654_321))
                #expect(completion.watchedDate == CivilDate(epochDay: 19005))
            }
        }
    }

    @Test func baselineKeepsExplicitPrimaryAcrossProjections() async throws {
        try await withDatabaseLocation { url in
            let original = try AppDatabase.makeDatabase(at: url)
            try await original.write { db in
                try db.execute(sql: Self.facts)
                try db.execute(sql: """
                    INSERT INTO media_aliases VALUES ('TMDB','MOVIE',95396,11,0),
                        ('TMDB','SERIES',888002,22,1),('TMDB','SERIES',95396,22,0),
                        ('TMDB','SERIES',91,22,1),('TMDB','MOVIE',91,11,1);
                    INSERT INTO release_events(media_id,event_type,event_day) VALUES (11,'MOVIE_RELEASE',19002);
                    """)
            }
            try original.close()
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
            let day = try #require(CivilDate(epochDay: 19001))
            let expected = MediaReference(kind: .tvSeries, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: "95396")))
            let metadata = try await database.read { try PortableStore.media($0, id: MediaLocalID(22)) }
            #expect(metadata?.aliases.primary == expected)
            let bytes = try await BackupExportService(database: database).testExport().data
            #expect(try BackupV4Decoder.decode(data: bytes).series.contains { $0.tmdbId == 95396 })
            #expect(try await store.collectionsSnapshot(asOf: day).favorites.first?.primaryReference == expected)
            #expect(try await store.favorites(kind: .tvSeries).first?.primaryReference == expected)
            #expect(try await store.homeSnapshot(asOf: day).events.first?.media == expected)
            let alias = MediaReference(kind: .tvSeries, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: "888002")))
            #expect(try await store.seriesProgress(for: alias, asOf: day)?.primaryReference == expected)
            #expect(try await store.history(.init(filter: .series)).entries.first?.id.media == expected)
            #expect(try await store.allRatedStatistics().titles.first?.id == expected)
            let candidates = try await database.read { db in
                try PersonalTrackingStore.notificationCandidates(db, today: day, preferences: PortableStore.preferences(db))
            }
            #expect(candidates.first?.reference == expected)
            let movie = try #require(candidates.first { $0.kind == .movieRelease })
            #expect(movie.keys.count == 2)
            #expect(movie.keys.first?.contains(".95396.") == true)
            let run = CalendarRun(scope: try await database.captureFence(checkLanguage: true), credentials: 0)
            #expect(try await store.beginCalendar(run).contains(expected))
            let plan = try await database.write { try BackgroundRefreshPlan.claim($0, run: run, now: HomeFixture.now) }
            #expect(plan?.titles.contains(expected) == true)
        }
    }
}
