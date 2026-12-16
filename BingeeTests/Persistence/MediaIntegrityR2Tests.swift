import Foundation
import GRDB
import Testing
@testable import Bingee

struct MediaIntegrityR2Tests {
    @Test func upgradePreservesImportedFactsUntilExplicitReplacement() async throws {
        try await withDatabaseLocation { url in
            let old = try DatabaseQueue(path: url.path)
            defer { try? old.close() }
            try AppDatabase.migrator.migrate(old, upTo: PortableSchema.migration)
            try await old.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let before = try await old.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            var upgraded = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            #expect(upgraded.removeValue(forKey: "media_requirements") == ["10|9001|NULL", "20|9001|'POSITIVE_SERIES_RUNTIME'"])
            #expect(upgraded.removeValue(forKey: "media_details") == [])
            #expect(upgraded.removeValue(forKey: "calendar_refresh") == [])
            #expect(upgraded.removeValue(forKey: "background_refresh_titles") == [])
            #expect(upgraded.removeValue(forKey: "background_refresh_schedule") == [])
            #expect(upgraded.removeValue(forKey: "release_notification_ledger") == [])
            #expect(upgraded.removeValue(forKey: "release_notification_aliases") == [])
            #expect(upgraded == before)
            #expect(try await db.write(PortableStore.pruneDisposableCacheMedia) == 0)
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            #expect(try await reopened.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
            let exporter = BackupExportService(database: reopened)
            #expect(try await !exporter.evaluateExportEligibility().isExportable)
            let svc = BackupRestoreService(database: reopened)
            let plan = try await svc.prepareImport(data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(
                title: "Synthetic upgrade", language: "ITALIAN"
            ).utf8))
            let outcome = try await svc.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(outcome.didCommitDatabaseChanges)
            try await old.read { db in
                let facts = try String.fetchAll(db, sql: """
                    SELECT media_aliases.kind || ':' || external_id || ':' || value || ':' || watched_ns
                    FROM media_aliases JOIN ratings USING(media_id) JOIN movie_viewing USING(media_id)
                    WHERE media_id > 20
                    """)
                #expect(facts == ["MOVIE:77:8:1"])
                #expect(try Row.fetchAll(db, sql: "SELECT * FROM retained_media").isEmpty)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            }
            #expect(try await exporter.exportCanonicalV3().favoriteCount == 1)
        }
    }

    @Test(arguments: [
        "DELETE FROM media_aliases WHERE media_id=20",
        "UPDATE media SET runtime_minutes=NULL WHERE id=20",
        "DELETE FROM retained_media WHERE media_id=20",
        "INSERT INTO retained_media VALUES(20,1,'METADATA_ONLY')"
    ])
    func ambiguousUpgradeRollsBack(_ damage: String) async throws {
        try await withDatabaseLocation { url in
            let old = try DatabaseQueue(path: url.path)
            defer { try? old.close() }
            try AppDatabase.migrator.migrate(old, upTo: PortableSchema.migration)
            try await old.write { db in
                try BackupOperationalRestoreTests.seedAllSentinelTables(db)
                try db.execute(sql: damage)
            }
            let before = try await old.read(BackupOperationalRestoreTests.fullDatabaseDump)
            #expect(throws: PersistenceError.inconsistentMediaRequiresReview) {
                _ = try AppDatabase.makeDatabase(at: url)
            }
            #expect(try await old.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            #expect(try await old.read { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") }
                == ["v0_foundation_bootstrap", "v1_portable_persistence"])
        }
    }

    @Test func runtimeAndIdentityGuards() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        await #expect(throws: PersistenceError.invalidRecord) {
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.tvSeries, 1)], runtime: RuntimeMinutes(45)))
            }
        }
        #expect(try await BackupExportService(database: db).evaluateExportEligibility().isExportable)
        try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
        try await db.write { db in
            _ = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.tvSeries, 42)]))
        }
        let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        for sql in [
            "UPDATE media SET runtime_minutes=NULL WHERE id=20",
            "UPDATE media SET runtime_minutes=1 WHERE id=20",
            "UPDATE media SET runtime_minutes=45 WHERE id=21",
            "INSERT INTO media(kind,title) VALUES('MOVIE',x'41')",
            "INSERT INTO media(kind,title,runtime_minutes) VALUES('SERIES',x'41',45); INSERT INTO media_aliases VALUES('TMDB','SERIES',55,22)",
            "DELETE FROM retained_media WHERE media_id=10",
            "DELETE FROM retained_media WHERE media_id=20",
            "UPDATE retained_media SET source_version=1",
            "UPDATE retained_media SET reason='METADATA_ONLY' WHERE media_id=20",
            "INSERT INTO retained_media VALUES(20,1,'METADATA_ONLY')",
            "DELETE FROM media_aliases WHERE media_id=20",
            "UPDATE media_aliases SET media_id=21 WHERE media_id=20",
            "DELETE FROM media_requirements",
            "UPDATE media_requirements SET runtime_reason=NULL"
        ] {
            await #expect(throws: DatabaseError.self) { try await db.write { try $0.execute(sql: sql) } }
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
        }
        try await db.write { db in
            try db.execute(sql: """
                DELETE FROM media_aliases WHERE media_id=20;
                INSERT INTO media_aliases VALUES('TMDB','SERIES',9001,20);
                DELETE FROM media_aliases WHERE media_id=10 AND external_id=9001;
                """)
            #expect(try PortableStore.pruneDisposableCacheMedia(db) == 1)
            #expect(try Int.fetchAll(db, sql: "SELECT alias_id FROM media_requirements ORDER BY media_id") == [9002,9001])
            try db.execute(sql: "DELETE FROM media")
            #expect(try Row.fetchAll(db, sql: "SELECT * FROM media_requirements").isEmpty)
            #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        }
    }
}
