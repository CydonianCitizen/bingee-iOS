import Foundation
import GRDB
import Testing
@testable import Bingee

struct ReleaseEventIndexR3Tests {
    @Test func freshInstallHasNonpartialReleaseEventIndexesAndIndexedCascadePlans() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            #expect(try await db.appliedMigrations() == [PortableSchema.migration])

            try await db.write { sql in
                let series = try PortableStore.insertMedia(sql, metadata: testMetadata([testMediaRef(.tvSeries, 10), testMediaRef(.tvSeries, 11)]))
                let movie = try PortableStore.insertMedia(sql, metadata: testMetadata([testMediaRef(.movie, 20)]))
                let seasonNum = try #require(SeasonNumber(1))
                let seasonID = try PortableStore.insertSeason(
                    sql,
                    identity: try #require(SeasonIdentity(reference: SeasonReference(identifier: testIdentifier("100")), series: testMediaRef(.tvSeries, 10), number: seasonNum)),
                    metadata: .init(),
                    coverage: SeasonCoverage(declaredEpisodeCount: 1)
                )
                let epNum = try #require(EpisodeNumber(1))
                let epID = try PortableStore.insertEpisode(
                    sql,
                    identity: EpisodeIdentity(reference: EpisodeReference(identifier: testIdentifier("1000")), season: SeasonReference(identifier: testIdentifier("100")), number: epNum),
                    metadata: .init(title: ExactText("Pilot"))
                )
                let day = CivilDate(year: 2026, month: 6, day: 1)!
                try PortableStore.insertReleaseEvent(sql, event: .init(target: .movieRelease(media: movie), eventDate: day))
                try PortableStore.insertReleaseEvent(sql, event: .init(target: .seasonPremiere(media: series, season: seasonID), eventDate: day))
                try PortableStore.insertReleaseEvent(sql, event: .init(target: .episodeAiring(media: series, season: seasonID, episode: epID), eventDate: day))
            }

            try await db.read { sql in
                // Inventory: 3 preserved partial unique indexes + 3 nonpartial FK leading-column indexes.
                let rows = try Row.fetchAll(sql, sql: """
                    SELECT name, sql FROM sqlite_schema
                    WHERE type = 'index' AND tbl_name = 'release_events'
                    ORDER BY name
                    """)
                let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as String, $0["sql"] as String? ?? "") })
                #expect(Set(byName.keys) == [
                    "release_events_unique_movie",
                    "release_events_unique_season",
                    "release_events_unique_episode",
                    "release_events_media",
                    "release_events_season",
                    "release_events_episode"
                ])
                #expect(byName["release_events_unique_movie"]?.contains("WHERE event_type = 'MOVIE_RELEASE'") == true)
                #expect(byName["release_events_unique_season"]?.contains("WHERE event_type = 'SEASON_PREMIERE'") == true)
                #expect(byName["release_events_unique_episode"]?.contains("WHERE event_type = 'EPISODE_AIRING'") == true)
                for (name, col) in [
                    ("release_events_media", "media_id"),
                    ("release_events_season", "season_id"),
                    ("release_events_episode", "episode_id")
                ] {
                    #expect(byName[name]?.contains("WHERE") == false)
                    let cols = try String.fetchAll(sql, sql: "SELECT name FROM pragma_index_info(?) ORDER BY seqno", arguments: [name])
                    #expect(cols == [col])
                }

                // Every cascade delete and unrestricted lookup must use SEARCH on the matching index, never SCAN release_events.
                let checks: [(String, String)] = [
                    ("DELETE FROM media WHERE id = 1", "release_events_media"),
                    ("DELETE FROM seasons WHERE id = 1", "release_events_season"),
                    ("DELETE FROM episodes WHERE id = 1", "release_events_episode"),
                    ("DELETE FROM episodes WHERE season_id = 1 AND position <= 2000", "release_events_episode"),
                    ("SELECT * FROM release_events WHERE media_id = 1", "release_events_media"),
                    ("SELECT * FROM release_events WHERE season_id = 1", "release_events_season"),
                    ("SELECT * FROM release_events WHERE episode_id = 1", "release_events_episode")
                ]
                for (statement, expectedIndex) in checks {
                    let details = try Row.fetchAll(sql, sql: "EXPLAIN QUERY PLAN " + statement).map { $0["detail"] as String }
                    let releaseLines = details.filter { $0.contains("release_events") }
                    #expect(!releaseLines.isEmpty, "Missing release_events step for: \(statement)")
                    #expect(releaseLines.allSatisfy { !$0.contains("SCAN release_events") }, "Full table scan for \(statement): \(releaseLines)")
                    #expect(releaseLines.contains { $0.contains("SEARCH release_events") && $0.contains(expectedIndex) }, "Expected \(expectedIndex) for \(statement), got: \(releaseLines)")
                }
            }

            // Alias-safe partial unique constraints remain active.
            for dupSQL in [
                "INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day) VALUES (2, NULL, NULL, 'MOVIE_RELEASE', 20610)",
                "INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day) VALUES (1, 1, NULL, 'SEASON_PREMIERE', 20610)",
                "INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day) VALUES (1, 1, 1, 'EPISODE_AIRING', 20610)"
            ] {
                await #expect(throws: DatabaseError.self) {
                    try await db.write { try $0.execute(sql: dupSQL) }
                }
            }
        }
    }

    @Test func baselinePreservesAllFactsRetentionPruneAndRestore() async throws {
        // 1. Fresh v1_baseline database with retention + disposable cache + release events.
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            try await db.write { sql in
                try BackupOperationalRestoreTests.seedAllSentinelTables(sql)
                let disposableMovie = try PortableStore.insertMedia(
                    sql,
                    metadata: testMetadata([testMediaRef(.movie, 9901)], title: ExactText("Disposable Cached Movie"))
                )
                try PortableStore.insertReleaseEvent(
                    sql,
                    event: .init(target: .movieRelease(media: disposableMovie), eventDate: CivilDate(year: 2026, month: 8, day: 1)!)
                )
            }
            #expect(try await db.appliedMigrations() == [PortableSchema.migration])
            #expect(try await db.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
            #expect(try await db.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") } == "ok")

            // Reopen still preserves imported retention blockers.
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            let exporter = BackupExportService(database: reopened)
            let eligBeforePrune = try await exporter.evaluateExportEligibility()
            #expect(!eligBeforePrune.isExportable && eligBeforePrune.isImportOnly)

            // Partial cache pruning deletes only disposable media and cascades its release event cleanly.
            let eventsBeforePrune = try await reopened.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events") }
            #expect(eventsBeforePrune == 4)
            let pruned = try await reopened.write(PortableStore.pruneDisposableCacheMedia)
            #expect(pruned == 1)
            try await reopened.read { sql throws in
                let retainedCount = try Int.fetchOne(sql, sql: "SELECT count(*) FROM retained_media")
                let eventCount = try Int.fetchOne(sql, sql: "SELECT count(*) FROM release_events")
                let fkIssues = try Row.fetchAll(sql, sql: "PRAGMA foreign_key_check")
                #expect(retainedCount == 2)
                #expect(eventCount == 3)
                #expect(fkIssues.isEmpty)
            }

            // Full atomic restore + repeated replacement + reopen succeed with indexed release events.
            let restore = BackupRestoreService(database: reopened)
            for title in ["First R3 Replace", "Second R3 Replace"] {
                let plan = try await restore.prepareImport(data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(
                    title: title,
                    language: "ITALIAN"
                ).utf8))
                let outcome = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
                #expect(outcome.didCommitDatabaseChanges)
            }
            let reopenedFinal = try AppDatabase.makeDatabase(at: url)
            defer { try? reopenedFinal.close() }
            #expect(try await reopenedFinal.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
            #expect(try await BackupExportService(database: reopenedFinal).exportCanonicalV3().favoriteCount == 1)
        }

        // 2. Incompatible legacy v2 database is rejected without mutation.
        try await withDatabaseLocation { url in
            let legacy = try DatabaseQueue(path: url.path)
            defer { try? legacy.close() }
            try await legacy.write { db in
                try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT PRIMARY KEY)")
                try db.execute(sql: "INSERT INTO grdb_migrations VALUES ('v0_foundation_bootstrap'), ('v1_portable_persistence'), ('v2_media_integrity')")
            }
            #expect(throws: PersistenceError.incompatibleDatabaseSchema(existingMigrations: ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity"])) {
                _ = try AppDatabase.makeDatabase(at: url)
            }
            #expect(try await legacy.read {
                try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
            } == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity"])
        }
    }

    @Test func partialEpisodeCascadeDeleteUsesIndexAndPreservesRemainingEvents() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await db.write { sql in
            try sql.execute(sql: """
                INSERT INTO media (id, kind, title, runtime_minutes) VALUES (1, 'SERIES', X'53', NULL), (2, 'MOVIE', X'4D', 95);
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 1, 1, 0), ('TMDB', 'MOVIE', 2, 2, 0);
                INSERT INTO library_membership VALUES (1, 1700000000, 0), (2, 1700000000, 0);
                INSERT INTO seasons (id, media_id, source, external_id, position, declared_count) VALUES (40, 1, 'TMDB', 40, 1, 2000);
                WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM seq WHERE i < 2000)
                INSERT INTO episodes (id, season_id, source, external_id, position, title)
                    SELECT i, 40, 'TMDB', i, i, CAST('Ep ' || i AS BLOB) FROM seq;
                INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                    VALUES (2, NULL, NULL, 'MOVIE_RELEASE', 20600), (1, 40, NULL, 'SEASON_PREMIERE', 20601);
                INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                    SELECT 1, 40, id, 'EPISODE_AIRING', 20602 + (id % 365) FROM episodes;
                """)
        }

        let delSQL = "DELETE FROM episodes WHERE season_id = 40 AND position <= 500"
        let plan = try await db.read { sql in
            try Row.fetchAll(sql, sql: "EXPLAIN QUERY PLAN " + delSQL).map { $0["detail"] as String }
        }
        let releasePlan = plan.filter { $0.contains("release_events") }
        #expect(releasePlan.allSatisfy { !$0.contains("SCAN release_events") })
        #expect(releasePlan.contains { $0.contains("SEARCH release_events") && $0.contains("release_events_episode") })

        try await db.write { sql in
            try sql.execute(sql: delSQL)
        }

        try await db.read { sql throws in
            let epCount = try Int.fetchOne(sql, sql: "SELECT count(*) FROM episodes")
            let eventCount = try Int.fetchOne(sql, sql: "SELECT count(*) FROM release_events")
            let epEventCount = try Int.fetchOne(sql, sql: "SELECT count(*) FROM release_events WHERE event_type = 'EPISODE_AIRING'")
            let fkIssues = try Row.fetchAll(sql, sql: "PRAGMA foreign_key_check")
            let integrity = try String.fetchOne(sql, sql: "PRAGMA integrity_check")
            #expect(epCount == 1500)
            #expect(eventCount == 1502)
            #expect(epEventCount == 1500)
            #expect(fkIssues.isEmpty)
            #expect(integrity == "ok")
        }
    }
}
