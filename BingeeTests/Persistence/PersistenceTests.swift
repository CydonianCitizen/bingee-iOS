import Foundation
import GRDB
import Testing
@testable import Bingee

struct PersistenceTests {
    @Test func migratesTheActualV0DatabaseAndPreservesShellRows() async throws {
        try await withDatabaseLocation { url in
            do {
                let old = try DatabasePool(path: url.path)
                defer { try? old.close() }
                try AppDatabase.migrator.migrate(old, upTo: "v0_foundation_bootstrap")
                try await old.write { db in
                    try db.execute(sql: """
                        INSERT INTO foundation_media_items VALUES
                            ('tv:1399', 'tvSeries', 'Synthetic legacy series', 2025, 'watching', 9, -0.25),
                            ('opaque', 'movie', 'Synthetic legacy movie', NULL, 'planned', NULL, 0.125)
                        """)
                }
            }
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            let repo = GRDBLibraryRepository(database: database)
            let items = try await repo.fetchAllItems()
            #expect(items.map(\.id) == ["opaque", "tv:1399"])
            #expect(items.last?.updatedAt.timeIntervalSince1970 == -0.25)
            #expect(items.last?.personalRating == 9)
            #expect(try await repo.fetchContinueWatching().map(\.id) == ["tv:1399"])
            #expect(try await database.appliedMigrations() == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes", "v4_media_details", "v5_calendar_refresh", "v6_background_refresh", "v7_release_notifications"])
            let pair = try await database.read { db in
                try Int64.fetchAll(db, sql: """
                    SELECT updated_s FROM foundation_media_items WHERE id='tv:1399'
                    UNION ALL SELECT updated_ns FROM foundation_media_items WHERE id='tv:1399'
                    """)
            }
            #expect(pair == [-1, 750_000_000])
            let prefs = try await database.read(PortableStore.preferences)
            #expect(prefs == PortablePreferences(
                notificationLeadDays: .one,
                notifyMovieReleases: true,
                notifySeasonPremieres: true,
                notifyEpisodeAirings: true
            ))
            // Repeated initialization preserves migrated rows and defaults.
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            #expect(try await reopened.appliedMigrations() == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes", "v4_media_details", "v5_calendar_refresh", "v6_background_refresh", "v7_release_notifications"])
            #expect(try await GRDBLibraryRepository(database: reopened).fetchAllItems().map(\.id) == ["opaque", "tv:1399"])
        }
    }

    @Test func freshDatabaseInitializesAllExpectedTablesAndIndexPlans() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            #expect(try await database.isForeignKeysEnabled())
            #expect(try await database.enforcesForeignKeyConstraints())
            #expect(try await database.appliedMigrations() == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes", "v4_media_details", "v5_calendar_refresh", "v6_background_refresh", "v7_release_notifications"])
            let version = try await database.sqliteVersion()
            #expect(!version.isEmpty)

            let snapshot = try await database.read { db -> ([String], [String: [[String]]], [String: [String]]) in
                let tables = try String.fetchAll(db, sql: """
                    SELECT name FROM sqlite_schema
                    WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name <> 'grdb_migrations'
                    ORDER BY name
                    """)
                var tableIndexes: [String: [[String]]] = [:]
                for table in ["seasons", "episodes"] {
                    let indexNames = try String.fetchAll(
                        db,
                        sql: "SELECT name FROM sqlite_schema WHERE type = 'index' AND tbl_name = ? ORDER BY name",
                        arguments: [table]
                    )
                    tableIndexes[table] = try indexNames.map { indexName in
                        try String.fetchAll(
                            db,
                            sql: "SELECT name FROM pragma_index_info(?) ORDER BY seqno",
                            arguments: [indexName]
                        )
                    }
                }
                let queries: [String: String] = [
                    "qualifiedIdentity": "SELECT media_id FROM media_aliases WHERE source='TMDB' AND kind='SERIES' AND external_id=42",
                    "aliasSet": "SELECT external_id FROM media_aliases WHERE media_id=2",
                    "seasonsByParent": "SELECT * FROM seasons WHERE media_id=2 ORDER BY position",
                    "seasonByRef": "SELECT * FROM seasons WHERE source='TMDB' AND external_id=1",
                    "episodesByParent": "SELECT * FROM episodes WHERE season_id=1 ORDER BY position",
                    "episodeByRef": "SELECT * FROM episodes WHERE source='TMDB' AND external_id=1",
                    "orderedGenres": "SELECT * FROM media_genres WHERE media_id=1 ORDER BY position",
                    "episodeChronology": "SELECT * FROM episode_viewing ORDER BY watched_s DESC, watched_ns DESC, episode_id DESC LIMIT 20",
                    "releaseEventsByMedia": "SELECT * FROM release_events WHERE media_id=1",
                    "releaseEventsBySeason": "SELECT * FROM release_events WHERE season_id=1",
                    "releaseEventsByEpisode": "SELECT * FROM release_events WHERE episode_id=1"
                ]
                var plans: [String: [String]] = [:]
                for (name, sql) in queries {
                    plans[name] = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] }
                }
                return (tables, tableIndexes, plans)
            }

            let expectedTables = [
                "abandoned_series", "background_refresh_schedule", "background_refresh_titles", "calendar_refresh", "episode_viewing", "episodes", "favorites", "foundation_media_items",
                "library_membership", "media", "media_aliases", "media_details", "media_genres", "media_requirements", "movie_viewing",
                "portable_preferences", "ratings", "release_events", "release_notification_aliases", "release_notification_ledger", "restore_state", "retained_media",
                "season_cache_state", "seasons", "series_completion"
            ]
            #expect(snapshot.0 == expectedTables)
            // R-06: No redundant single-column prefix indexes on seasons(media_id) or episodes(season_id).
            #expect(!(snapshot.1["seasons"] ?? []).contains(["media_id"]))
            #expect(!(snapshot.1["episodes"] ?? []).contains(["season_id"]))
            // Every indexed lookup uses SEARCH or covering index SCAN without TEMP B-TREE sort.
            for (label, details) in snapshot.2 {
                let joined = details.joined(separator: " | ")
                #expect(!joined.contains("USE TEMP B-TREE"), "Unexpected temp sort in \(label): \(joined)")
                #expect(joined.contains("USING") || joined.contains("PRIMARY KEY"), "Expected index plan in \(label): \(joined)")
            }
        }
    }

    @Test(arguments: [
        // Media identity, type, immutability, STRICT typing, and numeric bounds
        "INSERT INTO media (id,kind,title) VALUES (0,'MOVIE',X'41')",
        "INSERT INTO media (id,kind,title) VALUES (-1,'MOVIE',X'41')",
        "INSERT INTO media (kind,title) VALUES ('PODCAST',X'41')",
        "INSERT INTO media (kind,title) VALUES ('MOVIE',X'')",
        "INSERT INTO media (kind,title) VALUES ('MOVIE','plain-text-not-blob')",
        "UPDATE media SET kind='SERIES' WHERE id=1",
        "UPDATE media SET runtime_minutes=0 WHERE id=1",
        "UPDATE media SET runtime_minutes=2147483648 WHERE id=1",
        "UPDATE media SET runtime_minutes=1.5 WHERE id=1",
        "UPDATE media SET release_day=-365243219163 WHERE id=1",
        "UPDATE media SET release_day=365241780472 WHERE id=1",
        // Media aliases: duplicates, wrong kind, bad provider, overflow, zero
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',42,1)",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',43,2)",
        "INSERT INTO media_aliases VALUES ('IMDB','MOVIE',44,1)",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',9223372036854775808,1)",
        "INSERT INTO media_aliases VALUES ('TMDB','SERIES',0,2)",
        "INSERT INTO media_aliases VALUES ('TMDB','SERIES','not-an-int',2)",
        // Genres: pair validity, R-15 schema ceiling overflow, position bounds, empty name
        "INSERT INTO media_genres VALUES (1,0,X'41',NULL,1)",
        "INSERT INTO media_genres VALUES (1,0,X'41','TMDB',NULL)",
        "INSERT INTO media_genres VALUES (1,0,X'41','IMDB',1)",
        "INSERT INTO media_genres VALUES (1,0,X'41','TMDB',0)",
        "INSERT INTO media_genres VALUES (1,0,X'41','TMDB',9223372036854776000)",
        "INSERT INTO media_genres VALUES (1,-1,X'41',NULL,NULL)",
        "INSERT INTO media_genres VALUES (1,100,X'41',NULL,NULL)",
        "INSERT INTO media_genres VALUES (1,0,X'',NULL,NULL)",
        // NULL primary key trap & partial/out-of-range instants
        "INSERT INTO library_membership VALUES (NULL,0,0)",
        "INSERT INTO favorites VALUES (1,NULL,0)",
        "INSERT INTO favorites VALUES (1,0,NULL)",
        "INSERT INTO favorites VALUES (1,0,999999999.5)",
        "INSERT INTO favorites VALUES (1,31556889864403200,0)",
        "INSERT INTO favorites VALUES (1,-31557014167219201,0)",
        // Ratings: 1...10 range, monotonic updatedAt >= ratedAt, nanosecond range
        "INSERT INTO ratings VALUES (1,0,0,0,0,0)",
        "INSERT INTO ratings VALUES (1,11,0,0,0,0)",
        "INSERT INTO ratings VALUES (1,9,0,1,0,0)",
        "INSERT INTO ratings VALUES (1,9,0,1000000000,1,0)",
        "INSERT INTO ratings VALUES (1,9,0,-1,0,0)",
        // Wrong media type & abandonment membership requirement
        "INSERT INTO movie_viewing (media_id,watched_s,watched_ns) VALUES (2,0,0)",
        "INSERT INTO series_completion (media_id,completed_s,completed_ns) VALUES (1,0,0)",
        "INSERT INTO abandoned_series (media_id) VALUES (1)",
        "INSERT INTO abandoned_series (media_id) VALUES (2)",
        // Seasons: wrong parent type, duplicate position, duplicate external ID, bad source, bounds, known-empty
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (1,'TMDB',4,0)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'TMDB',4,0)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'TMDB',1,4)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'IMDB',4,4)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'TMDB',4,-1)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'TMDB',4,2147483648)",
        "INSERT INTO seasons (media_id,source,external_id,position,declared_count) VALUES (2,'TMDB',4,4,-1)",
        "INSERT INTO seasons (media_id,source,external_id,position,declared_count) VALUES (2,'TMDB',4,4,2147483648)",
        "INSERT INTO seasons (media_id,source,external_id,position,is_known_empty) VALUES (2,'TMDB',4,4,1)",
        "INSERT INTO seasons (media_id,source,external_id,position,declared_count,is_known_empty) VALUES (2,'TMDB',4,4,1,1)",
        "UPDATE seasons SET media_id=3 WHERE id=1",
        "UPDATE seasons SET declared_count=0,is_known_empty=1 WHERE id=1",
        // Episodes: duplicate position, known-empty season, missing parent, bad source, bounds, parent immutability
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'TMDB',4,1,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (2,'TMDB',4,1,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (999,'TMDB',4,1,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'TMDB',1,3,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'IMDB',4,3,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'TMDB',4,0,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'TMDB',4,2147483648,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title,runtime_minutes) VALUES (1,'TMDB',4,3,X'',0)",
        "INSERT INTO episodes (season_id,source,external_id,position,title,runtime_minutes) VALUES (1,'TMDB',4,3,X'',2147483648)",
        "UPDATE episodes SET season_id=2 WHERE id=1",
        // Retained media D-02 constraints
        "INSERT INTO retained_media VALUES (1,0,'METADATA_ONLY')",
        "INSERT INTO retained_media VALUES (1,4,'METADATA_ONLY')",
        "INSERT INTO retained_media VALUES (1,2,'UNKNOWN_REASON')",
        "INSERT INTO retained_media VALUES (1,2,'POSITIVE_SERIES_RUNTIME')",
        "INSERT INTO retained_media VALUES (2,2,'POSITIVE_SERIES_RUNTIME')",
        // Release events R-11 constraints: wrong kind, wrong parent, NULL shape, duplicates
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,NULL,NULL,'MOVIE_RELEASE',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (1,1,NULL,'MOVIE_RELEASE',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (1,1,NULL,'SEASON_PREMIERE',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,NULL,NULL,'SEASON_PREMIERE',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (3,1,NULL,'SEASON_PREMIERE',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,2,1,'EPISODE_AIRING',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,NULL,1,'EPISODE_AIRING',0)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (1,NULL,NULL,'MOVIE_RELEASE',10)",
        // Portable preferences & protected singletons
        "UPDATE portable_preferences SET theme=NULL",
        "UPDATE portable_preferences SET lead_days=2",
        "UPDATE portable_preferences SET watch_later_movies='TABLE'",
        "UPDATE portable_preferences SET language='FRENCH'",
        "UPDATE portable_preferences SET notify_episodes=2",
        "DELETE FROM portable_preferences",
        "DELETE FROM restore_state"
    ])
    func rejectsInvalidDirectSQL(_ statement: String) async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO media (id,kind,title) VALUES (1,'MOVIE',X'41'), (2,'SERIES',X'42'), (3,'SERIES',X'43');
                INSERT INTO media_aliases VALUES ('TMDB','MOVIE',42,1), ('TMDB','SERIES',42,2), ('TMDB','SERIES',43,2), ('TMDB','SERIES',44,3);
                INSERT INTO library_membership VALUES (1,0,0);
                INSERT INTO seasons (id,media_id,source,external_id,position,declared_count,is_known_empty)
                    VALUES (1,2,'TMDB',1,0,2,0), (2,2,'TMDB',2,1,0,1);
                INSERT INTO episodes (id,season_id,source,external_id,position,title) VALUES (1,1,'TMDB',1,1,X'');
                INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
                    VALUES (1,NULL,NULL,'MOVIE_RELEASE',0);
                """)
        }
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in try db.execute(sql: statement) }
        }
    }
}

func withDatabaseLocation<T>(
    isolation: isolated (any Actor)? = #isolation,
    _ operation: (URL) async throws -> T
) async throws -> T {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent("bingee-m12-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: directory) }
    return try await operation(directory.appendingPathComponent("test.sqlite"))
}

extension AppDatabase {
    func isForeignKeysEnabled() async throws -> Bool {
        let readEnabled = try await read { db in
            try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false
        }
        let writeEnabled = try await write { db in
            try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false
        }
        return readEnabled && writeEnabled
    }

    func sqliteVersion() async throws -> String {
        try await read { db in
            try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown"
        }
    }

    func appliedMigrations() async throws -> [String] {
        try await read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
        }
    }

    func tableExists(_ tableName: String) async throws -> Bool {
        try await read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?)",
                arguments: [tableName]
            ) ?? false
        }
    }

    func enforcesForeignKeyConstraints() async throws -> Bool {
        try await write { db in
            var rejectedOrphanInsert = false
            try db.inSavepoint {
                try db.execute(sql: """
                    CREATE TEMP TABLE fk_smoke_parent (id INTEGER PRIMARY KEY);
                    CREATE TEMP TABLE fk_smoke_child (
                        id INTEGER PRIMARY KEY,
                        parent_id INTEGER NOT NULL REFERENCES fk_smoke_parent(id)
                    );
                    """)
                do {
                    try db.execute(sql: "INSERT INTO fk_smoke_child (id, parent_id) VALUES (1, 999)")
                } catch let error as DatabaseError
                    where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
                {
                    rejectedOrphanInsert = true
                }
                return .rollback
            }
            return rejectedOrphanInsert
        }
    }
}
