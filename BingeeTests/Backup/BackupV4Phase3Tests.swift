import Foundation
import GRDB
import Testing
@testable import Bingee

@Suite("Backup v4 Phase 3 — Streaming Export, Atomic Restore & Protection")
struct BackupV4Phase3Tests {

    private func makeTempDB() throws -> (AppDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-phase3-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent("bingee.sqlite")
        let db = try AppDatabase.makeDatabase(at: dbURL)
        return (db, dir)
    }

    private func cleanup(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    @Test("Database directory sets isExcludedFromBackup = true")
    func databaseDirectoryExcludedFromBackup() throws {
        let (db, dir) = try makeTempDB()
        defer {
            try? db.close()
            cleanup(dir)
        }
        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("Incompatible schema throws without deleting database file")
    func incompatibleSchemaPreservesFile() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-incompat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { cleanup(dir) }

        let dbURL = dir.appendingPathComponent("bingee.sqlite")
        do {
            let queue = try DatabaseQueue(path: dbURL.path)
            try await queue.write { db in
                try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")
                try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v0_legacy_incompatible')")
            }
            try queue.close()
        }

        do {
            _ = try AppDatabase.makeDatabase(at: dbURL)
            Issue.record("Expected incompatibleDatabaseSchema error")
        } catch let err as Bingee.PersistenceError {
            if case .incompatibleDatabaseSchema(let migrations) = err {
                #expect(migrations == ["v0_legacy_incompatible"])
                #expect(FileManager.default.fileExists(atPath: dbURL.path))
            } else {
                Issue.record("Unexpected error: \(err)")
            }
        }
        let archive = try await AppDatabase.archiveIncompatibleDatabase(at: dbURL)
        defer { cleanup(archive) }
        let old = try DatabaseQueue(path: archive.appendingPathComponent("bingee.sqlite").path)
        defer { try? old.close() }
        let marker = try await old.read { db in try String.fetchOne(db, sql: "SELECT identifier FROM grdb_migrations") }
        #expect(marker == "v0_legacy_incompatible")
        #expect(try archive.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func interruptedReplaceAndExportKeepOriginals() async throws {
        let (db, dir) = try makeTempDB()
        defer { try? db.close(); cleanup(dir) }
        let file = dir.appendingPathComponent("backup.json")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/BackupV4/valid-full.json")
        let input = try Data(contentsOf: fixture)
        try input.write(to: file)
        let service = BackupRestoreService(database: db, faultInjector: RestoreFaultInjector { stage, _ in
            if stage == .beforeCommit { throw CancellationError() }
        })
        let plan = try await BackupFileAccessCoordinator.prepareImport(from: file, using: service, personalBackup: true)
        try Data("changed".utf8).write(to: file)
        let result = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        guard case .cancelledAfterAdmissionRolledBack = result else {
            Issue.record("Expected interruption after admission")
            return
        }
        let count = try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media") }
        #expect(count == 0)
        do {
            _ = try await BackupV4StreamingExporter(database: db, maxBytes: 16).export(to: file)
            Issue.record("Expected a byte limit failure")
        } catch BackupV4OperationalError.limitExceeded {}
        #expect(try Data(contentsOf: file) == Data("changed".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!files.contains { $0.hasSuffix(".tmp") })
    }

    @Test func legacyFilesKeepLocalPreferences() async throws {
        let (db, dir) = try makeTempDB()
        defer { try? db.close(); cleanup(dir) }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ios-bootstrap-v2/backup/reference/android-reference-full-v3.json")
        let service = BackupRestoreService(database: db)
        let local = try await db.read { try PortableStore.preferences($0) }
        let plan = try await BackupFileAccessCoordinator.prepareImport(from: file, using: service, personalBackup: true)
        #expect(plan.preview.sourceVersion == .v3)
        #expect(plan.preview.preferences == local)
        let result = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(result.commitSummary?.preferences == local)
        let after = try await db.read { try PortableStore.preferences($0) }
        #expect(after == local)
    }

    @Test("Streaming v4 export and atomic restore round-trip preserve personal data, aliases, and preferences")
    func streamingExportRestoreRoundTrip() async throws {
        let (sourceDB, sourceDir) = try makeTempDB()
        let (targetDB, targetDir) = try makeTempDB()
        defer {
            try? sourceDB.close()
            try? targetDB.close()
            cleanup(sourceDir)
            cleanup(targetDir)
        }

        let exportedAt = PortableInstant(epochSeconds: 1_785_837_600, nanoseconds: 123_456_789)!
        let addedAt = PortableInstant(epochSeconds: 1_735_689_600, nanoseconds: 500_000_000)!
        let watchedAt = PortableInstant(epochSeconds: 1_748_779_200, nanoseconds: 987_654_321)!
        let ratedAt = PortableInstant(epochSeconds: 1_748_800_000, nanoseconds: 0)!
        let updatedAt = PortableInstant(epochSeconds: 1_748_900_000, nanoseconds: 250_000_000)!
        let manualDate = CivilDate(year: 2025, month: 6, day: 1)!

        // Seed sourceDB with movie (with alias, rating, favorite, watchedAt/Date) and series (with alias, watched ep).
        try await sourceDB.write { db in
            try db.execute(
                sql: "INSERT INTO media (kind, title, release_day) VALUES ('MOVIE', ?, ?)",
                arguments: [Data("Blade Runner 2049".utf8), CivilDate(year: 2017, month: 10, day: 6)!.epochDay]
            )
            let movieID = db.lastInsertedRowID
            try db.execute(
                sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 335984, ?, 0)",
                arguments: [movieID]
            )
            try db.execute(
                sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 999001, ?, 1)",
                arguments: [movieID]
            )
            try db.execute(
                sql: "INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [movieID, addedAt.epochSeconds, Int64(addedAt.nanoseconds)]
            )
            try db.execute(
                sql: "INSERT INTO favorites (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [movieID, addedAt.epochSeconds, Int64(addedAt.nanoseconds)]
            )
            try db.execute(
                sql: "INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, ?, ?)",
                arguments: [movieID, watchedAt.epochSeconds, Int64(watchedAt.nanoseconds), manualDate.epochDay]
            )
            try db.execute(
                sql: "INSERT INTO ratings (media_id, value, rated_s, rated_ns, updated_s, updated_ns) VALUES (?, 9, ?, ?, ?, ?)",
                arguments: [movieID, ratedAt.epochSeconds, Int64(ratedAt.nanoseconds), updatedAt.epochSeconds, Int64(updatedAt.nanoseconds)]
            )

            try db.execute(
                sql: "INSERT INTO media (kind, title, release_day) VALUES ('SERIES', ?, ?)",
                arguments: [Data("Severance".utf8), CivilDate(year: 2022, month: 2, day: 18)!.epochDay]
            )
            let seriesID = db.lastInsertedRowID
            try db.execute(
                sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 95396, ?, 0)",
                arguments: [seriesID]
            )
            try db.execute(
                sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 888002, ?, 1)",
                arguments: [seriesID]
            )
            try db.execute(
                sql: "INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [seriesID, addedAt.epochSeconds, Int64(addedAt.nanoseconds)]
            )
            try db.execute(
                sql: "INSERT INTO seasons (media_id, source, external_id, position, declared_count, is_known_empty) VALUES (?, 'TMDB', 1001, 1, NULL, 0)",
                arguments: [seriesID]
            )
            let seasonID = db.lastInsertedRowID
            try db.execute(
                sql: "INSERT INTO episodes (season_id, source, external_id, position, title) VALUES (?, 'TMDB', 2001, 1, X'')",
                arguments: [seasonID]
            )
            let epID = db.lastInsertedRowID
            try db.execute(
                sql: "INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)",
                arguments: [epID, watchedAt.epochSeconds, Int64(watchedAt.nanoseconds)]
            )
        }

        // Stream export v4 to file.
        let exportURL = sourceDir.appendingPathComponent("export-v4.json")
        let exporter = BackupV4StreamingExporter(database: sourceDB, clock: { exportedAt })
        let summary = try await exporter.export(to: exportURL)
        #expect(summary.movieCount == 1)
        #expect(summary.seriesCount == 1)
        #expect(summary.aliasCount == 2)
        #expect(summary.watchedEpisodeCount == 1)
        #expect(summary.byteCount > 0)

        // Set a distinct preference in targetDB to verify v4 restore preserves it (Android parity).
        try await targetDB.write { db in
            try db.execute(sql: "UPDATE portable_preferences SET language = 'ITALIAN' WHERE singleton = 1")
        }

        // Prepare & apply v4 restore.
        let restorer = BackupRestoreService(database: targetDB)
        let plan = try await restorer.preparePersonalImport(data: Data(contentsOf: exportURL))
        #expect(plan.preview.counts.media == 2)
        #expect(plan.preview.counts.episodeProgress == 1)
        #expect(plan.preview.counts.ratings == 1)
        #expect(plan.preview.favoriteCount == 1)
        let outcome = try await restorer.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)

        // Independently verify SQLite state in targetDB.
        try await targetDB.read { db in
            let lang = try String.fetchOne(db, sql: "SELECT language FROM portable_preferences WHERE singleton = 1")
            #expect(lang == "ITALIAN")

            let movieAliases = try Int64.fetchAll(db, sql: "SELECT external_id FROM media_aliases WHERE kind = 'MOVIE' ORDER BY external_id")
            #expect(movieAliases == [335984, 999001])

            let epRow = try Row.fetchOne(db, sql: "SELECT watched_s, watched_ns FROM episode_viewing LIMIT 1")
            #expect(epRow?["watched_s"] == watchedAt.epochSeconds)
            #expect(epRow?["watched_ns"] == Int64(watchedAt.nanoseconds))
        }
    }

    @Test("Atomic restore rolls back on failure and rejects stale preview")
    func rollbackAndStalePreviewProtection() async throws {
        let (db, dir) = try makeTempDB()
        defer {
            try? db.close()
            cleanup(dir)
        }

        // Seed 1 existing movie.
        try await db.write { db in
            try db.execute(sql: "INSERT INTO media (kind, title) VALUES ('MOVIE', ?)", arguments: [Data("Original".utf8)])
            let id = db.lastInsertedRowID
            try db.execute(sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 100, ?, 0)", arguments: [id])
            try db.execute(sql: "INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, 1700000000, 0)", arguments: [id])
        }

        let backupJSON = """
        {"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-08-04T10:00:00Z","movies":[{"tmdbId":200,"title":"Replacement","addedAt":"2026-01-01T00:00:00Z"}],"series":[]}
        """.data(using: .utf8)!

        struct InjectedFailure: Error {}

        // 1. Injected failure before commit must roll back 100% of data.
        let failingRestorer = BackupRestoreService(database: db, invalidateProjection: { throw InjectedFailure() })
        let failPlan = try await failingRestorer.preparePersonalImport(data: backupJSON)
        do {
            _ = try await failingRestorer.applyRestore(plan: failPlan, confirmation: .confirmReplaceAllPortableData(for: failPlan))
            Issue.record("Expected injected failure")
        } catch {
            // Expected rollback.
        }
        let titleAfterRollback = try await db.read { db in
            try Data.fetchOne(db, sql: "SELECT title FROM media LIMIT 1").flatMap { String(data: $0, encoding: .utf8) }
        }
        #expect(titleAfterRollback == "Original")

        // 2. Stale preview protection: mutate revision after prepareImport.
        let restorer = BackupRestoreService(database: db)
        let stalePlan = try await restorer.preparePersonalImport(data: backupJSON)
        try await db.write { db in
            try db.execute(sql: "UPDATE restore_state SET revision = revision + 1 WHERE singleton = 1")
        }
        do {
            _ = try await restorer.applyRestore(plan: stalePlan, confirmation: .confirmReplaceAllPortableData(for: stalePlan))
            Issue.record("Expected planStale error")
        } catch BackupRestoreFailure.stalePlan {
            // Expected.
        }
    }
}
