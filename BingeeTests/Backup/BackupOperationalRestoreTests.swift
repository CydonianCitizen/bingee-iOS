import Foundation
import GRDB
import Security
import Testing
@testable import Bingee

struct BackupOperationalRestoreTests {
    // MARK: - Section 4: Plan Immutability, Confirmation, Staleness & Simultaneous Previews

    @Test func preparesOnceIgnoresSubsequentExternalFileMutationAndCancelLeavesDatabaseUntouched() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(Self.seedAllSentinelTables)
            let beforeSnapshot = try await database.read(Self.fullDatabaseDump)
            let beforeState = try await database.coordinationState()

            let tempDir = dbURL.deletingLastPathComponent()
            let inputFile = tempDir.appendingPathComponent("mutable-backup.json")
            try Data(Self.sampleV4BackupJSON(title: "Restored Movie").utf8).write(to: inputFile)

            let service = BackupRestoreService(database: database)
            let plan = try await service.prepareImport(from: inputFile)

            // Mutate and then delete the external file after preview creation.
            try Data("{corrupted".utf8).write(to: inputFile)
            try FileManager.default.removeItem(at: inputFile)

            // Preparing did not modify database contents, preferences, or generation/revision.
            #expect(try await database.read(Self.fullDatabaseDump) == beforeSnapshot)
            let afterPrepareState = try await database.coordinationState()
            #expect(afterPrepareState.generation == beforeState.generation)
            #expect(afterPrepareState.revision == beforeState.revision)

            // Prepare a second plan and explicitly cancel it: zero DB changes, cannot later be applied.
            let cancelledPlan = try await service.prepareImport(
                data: Data(Self.sampleV4BackupJSON(title: "Cancelled").utf8)
            )
            try await service.cancelImport(cancelledPlan)
            #expect(await service.planStatus(for: cancelledPlan.id) == .cancelled)
            #expect(try await database.read(Self.fullDatabaseDump) == beforeSnapshot)
            #expect(try await database.coordinationState().generation == beforeState.generation)
            #expect(try await database.coordinationState().revision == beforeState.revision)

            await #expect(throws: BackupRestoreFailure.planCancelled(cancelledPlan.id)) {
                _ = try await service.applyRestore(
                    plan: cancelledPlan,
                    confirmation: .confirmReplaceAllPortableData(for: cancelledPlan)
                )
            }

            // Original plan still restores cleanly using its immutable validated snapshot even though file is gone.
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)
            #expect(await service.planStatus(for: plan.id) == .consumed)

            // Re-applying an already consumed plan is rejected without touching DB or advancing generation.
            let stateAfterCommit = try await database.coordinationState()
            await #expect(throws: BackupRestoreFailure.planAlreadyConsumed(plan.id)) {
                _ = try await service.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
            }
            #expect(try await database.coordinationState().generation == stateAfterCommit.generation)
            #expect(try await database.coordinationState().revision == stateAfterCommit.revision)
        }
    }

    @Test func confirmationSafetyWrongDatabaseStaleMutationAndSimultaneousPreviewSessions() async throws {
        try await withDatabaseLocation { dbURLA in
            let dbURLB = dbURLA.deletingLastPathComponent().appendingPathComponent("other.sqlite")
            let dbA = try AppDatabase.makeDatabase(at: dbURLA)
            defer { try? dbA.close() }
            let dbB = try AppDatabase.makeDatabase(at: dbURLB)
            defer { try? dbB.close() }

            let serviceA = BackupRestoreService(database: dbA)
            let serviceA2 = BackupRestoreService(database: dbA)
            let serviceB = BackupRestoreService(database: dbB)

            let losslessData = Data(Self.sampleV4BackupJSON(title: "Alpha").utf8)

            let plan1 = try await serviceA.prepareImport(data: losslessData)
            let plan2 = try await serviceA.prepareImport(data: losslessData)
            let crossServicePlan = try await serviceA2.prepareImport(data: losslessData)

            // 1. Confirmation built for Plan 2 cannot apply Plan 1.
            await #expect(throws: BackupRestoreFailure.confirmationInvalid(
                .planMismatch(expectedPlanID: plan1.id, confirmationPlanID: plan2.id)
            )) {
                _ = try await serviceA.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan2)
                )
            }

            // 2. Plan prepared for dbA cannot be applied or cancelled on dbB.
            await #expect(throws: BackupRestoreFailure.wrongDatabase(expected: dbB.instanceID, actual: dbA.instanceID)) {
                _ = try await serviceB.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan1)
                )
            }
            await #expect(throws: BackupRestoreFailure.wrongDatabase(expected: dbB.instanceID, actual: dbA.instanceID)) {
                try await serviceB.cancelImport(plan1)
            }

            // 4. Personal-data mutation after preview invalidates Plan 1 (never silently overwrites).
            try await dbA.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 888)]))
            }
            await #expect(throws: BackupRestoreFailure.stalePlan(.databaseMutated(expectedRevision: 0))) {
                _ = try await serviceA.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan1)
                )
            }

            // 5. Simultaneous preview sessions: prepare fresh Plan X & Plan Y, commit Plan X -> Plan Y superseded.
            let freshX = try await serviceA.prepareImport(data: losslessData)
            let freshY = try await serviceA.prepareImport(data: losslessData)
            let outcomeX = try await serviceA.applyRestore(
                plan: freshX,
                confirmation: .confirmReplaceAllPortableData(for: freshX)
            )
            #expect(outcomeX.didCommitDatabaseChanges)
            #expect(await serviceA.planStatus(for: freshY.id) == .superseded(by: freshX.id))

            await #expect(throws: BackupRestoreFailure.stalePlan(.supersededByRestore(planID: freshX.id))) {
                _ = try await serviceA.applyRestore(
                    plan: freshY,
                    confirmation: .confirmReplaceAllPortableData(for: freshY)
                )
            }

            // 6. Cross-service plan captured before Plan X's restore fails via DB generation fence.
            await #expect(throws: BackupRestoreFailure.stalePlan(.generationChanged(expected: 0))) {
                _ = try await serviceA2.applyRestore(
                    plan: crossServicePlan,
                    confirmation: .confirmReplaceAllPortableData(for: crossServicePlan)
                )
            }
        }
    }

    @Test func replacementClearsAllPortableAndTechnicalSentinelsWhilePreservingDeviceLocalStateAndCredentials() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(Self.seedAllSentinelTables)

            // Isolated device-local preferences and isolated test-only Keychain namespace (never touches real credentials).
            let suiteName = "Bingee-M14-DeviceLocal-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
            try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                AppSettingsStore(defaults: defaults).hasCompletedOnboarding = true
                defaults.set(1.25, forKey: "bingee.device.font_scale")
                defaults.set(true, forKey: "bingee.device.local_notifications_enabled")
            }

            let testKeychain = KeychainTokenStore(
                service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
                account: "synthetic-test-token"
            )
            let syntheticToken = "syntheticHeader.syntheticPayload.syntheticSignature"
            try testKeychain.saveToken(syntheticToken)
            defer { try? testKeychain.deleteToken() }
            #expect(try testKeychain.readToken() == syntheticToken)

            let service = BackupRestoreService(database: database)
            let previous = try await database.read(PortableStore.preferences)
            let emptyV4 = #"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-06-02T00:00:00Z","movies":[],"series":[]}"#
            let plan = try await service.prepareImport(data: Data(emptyV4.utf8))
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)

            // Every portable, retention, derived, and disposable technical table must be 100% empty.
            let clearedTables = [
                "media", "media_aliases", "media_genres", "library_membership", "abandoned_series",
                "favorites", "ratings", "movie_viewing", "series_completion", "seasons", "episodes",
                "episode_viewing", "series_completion_viewings", "retained_media", "release_events",
                "season_cache_state", "foundation_media_items"
            ]
            try await database.read { db in
                for table in clearedTables {
                    let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM \"\(table)\"")
                    #expect(count == 0, "Expected table \(table) to be empty after empty restore, got \(String(describing: count))")
                }
                let prefs = try PortableStore.preferences(db)
                #expect(prefs == previous)
                let migrations = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
                #expect(migrations == PortableSchema.migrations)
                let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                #expect(fkIssues.isEmpty)
            }

            // Device-local UserDefaults & Keychain survived untouched.
            let (onboarding, fontScale, localNotif) = try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                return (
                    AppSettingsStore(defaults: defaults).hasCompletedOnboarding,
                    defaults.double(forKey: "bingee.device.font_scale"),
                    defaults.bool(forKey: "bingee.device.local_notifications_enabled")
                )
            }
            #expect(onboarding)
            #expect(fontScale == 1.25)
            #expect(localNotif)
            #expect(try testKeychain.readToken() == syntheticToken)
        }
    }

    static func sampleV4BackupJSON(title: String) -> String {
        """
        {"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-06-02T00:00:00Z",
         "movies":[{"tmdbId":77,"title":"\(title)","addedAt":"2026-06-01T10:00:00Z","favorite":true,
         "watchedAt":"2026-06-01T11:00:00.000000001Z","rating":{"value":8,"ratedAt":"2026-06-01T12:00:00Z"}}],"series":[]}
        """
    }

    static func seedAllSentinelTables(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO media (id, kind, title, original_title, overview, poster_url, release_day, runtime_minutes)
            VALUES
                (10, 'MOVIE', X'53656E74696E656C4D', NULL, NULL, NULL, 100, 95),
                (20, 'SERIES', X'53656E74696E656C53', NULL, NULL, NULL, NULL, 42);
            INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES
                ('TMDB', 'MOVIE', 9001, 10, 0),
                ('TMDB', 'MOVIE', 9002, 10, 1),
                ('TMDB', 'SERIES', 9001, 20, 0);
            INSERT INTO media_genres VALUES
                (10, 0, X'4472616D61', 'TMDB', 18),
                (20, 0, X'4C6567616379', NULL, NULL);
            INSERT INTO library_membership VALUES (10, 1000, 1), (20, 2000, 2);
            INSERT INTO abandoned_series (media_id) VALUES (20);
            INSERT INTO favorites VALUES (10, 1000, 5), (20, NULL, NULL);
            INSERT INTO ratings VALUES (10, 8, 1000, 0, 1001, 0), (20, 6, 2000, 0, 2000, 9);
            INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (10, 1000, 7, 100);
            INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day) VALUES (20, 2000, 8, 101);
            INSERT INTO retained_media VALUES (10, 2, 'METADATA_ONLY'), (20, 2, 'POSITIVE_SERIES_RUNTIME');
            INSERT INTO seasons (id, media_id, source, external_id, position, air_day, declared_count, is_known_empty)
            VALUES (30, 20, 'TMDB', 9030, 1, 105, 2, 0);
            INSERT INTO episodes (id, season_id, source, external_id, position, title, air_day, runtime_minutes)
            VALUES (40, 30, 'TMDB', 9040, 1, X'457031', 105, 50);
            INSERT INTO episode_viewing VALUES (40, 3000, 123);
            INSERT INTO series_completion_viewings VALUES (40, 20);
            INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES
                (10, NULL, NULL, 'MOVIE_RELEASE', 100),
                (20, 30, NULL, 'SEASON_PREMIERE', 105),
                (20, 30, 40, 'EPISODE_AIRING', 105);
            INSERT INTO season_cache_state VALUES (30, 'ITALIAN', 4000, 0);
            INSERT INTO foundation_media_items VALUES ('sentinel-shell', 'movie', 'Sentinel Shell', 2020, 'planned', NULL, 5000, 0);
            """)
        try PortableStore.setPreferences(db, PortablePreferences(
            theme: .dark,
            language: .english,
            hideEpisodeSpoilers: false,
            displayModes: .init(watchedMovies: .grid, favoritesTvSeries: .grid),
            notificationLeadDays: .three,
            notifyMovieReleases: false,
            notifySeasonPremieres: false,
            notifyEpisodeAirings: true
        ))
    }

    static func fullDatabaseDump(_ db: Database) throws -> [String: [String]] {
        let tables = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
              AND name NOT IN ('grdb_migrations', 'restore_state')
            ORDER BY name
            """)
        var dump: [String: [String]] = [:]
        for table in tables {
            let columns = try String.fetchAll(
                db,
                sql: "SELECT name FROM pragma_table_info(?) ORDER BY cid",
                arguments: [table]
            )
            let expr = columns.map { "quote(\"\($0)\")" }.joined(separator: " || '|' || ")
            dump[table] = try String.fetchAll(db, sql: "SELECT \(expr) FROM \"\(table)\" ORDER BY rowid")
        }
        return dump
    }
}

private enum TestRestoreError: Error, Equatable {
    case injected
}

extension BackupExportService {
    /// Exercise the app's atomic file writer, then independently decode its output.
    func testExport() async throws -> (data: Data, counts: PortableStore.PortableRecordCounts, favoriteCount: Int, exportedAt: PortableInstant) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let summary = try await exportV4(to: url)
        let data = try Data(contentsOf: url)
        let doc = try BackupV4Decoder.decode(data: data)
        #expect(summary.byteCount == data.count)
        return (data, doc.counts, doc.favoriteCount, doc.exportedAt)
    }
}
