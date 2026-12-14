import Dispatch
import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupFaultInjectionAndRecoveryTests {
    private static let fixedClock = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    // MARK: - Section 14: Complete 11 Pre-Commit Stage Fault-Injection Matrix

    @Test(arguments: [
        RestoreFaultStage.afterAdmission,
        .duringPortableCleanup,
        .afterMediaInsertion,
        .afterAliasInsertion,
        .afterGenreInsertion,
        .duringSeasonAndEpisodeInsertion,
        .duringPersonalFactInsertion,
        .duringPreferenceReplacement,
        .duringRetentionInsertion,
        .duringReleaseEventReconstruction,
        .beforeCommit
    ])
    func preCommitFaultAtEveryStageRollsBackIdenticallyAndInvalidatesGeneration(_ failingStage: RestoreFaultStage) async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let beforeState = try await database.coordinationState()
            let preRestoreFence = try await database.captureFence(checkLanguage: true, checkRevision: true)

            let service = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == failingStage {
                        throw FaultError.stage(failingStage)
                    }
                }
            )

            let plan = try await service.prepareImport(
                data: Data(Self.richReplacementV3JSON().utf8)
            )

            do {
                _ = try await service.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                Issue.record("Expected rollback failure at stage \(failingStage)")
            } catch BackupRestoreFailure.transactionRolledBack(_, let invalidatedGeneration) {
                #expect(invalidatedGeneration == beforeState.generation + 2)
            }

            // 100% byte-identical rollback across personal facts, preferences, metadata, retention, derived, and technical tables.
            let afterDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            #expect(afterDump == beforeDump, "Rollback diverged after injected fault at stage \(failingStage)")

            // Intentional coordination exception: generation advanced +2, revision unchanged, admission released.
            let afterState = try await database.coordinationState()
            #expect(afterState.generation == beforeState.generation + 2)
            #expect(afterState.revision == beforeState.revision)
            #expect(await !database.isRestoreActive())

            // Any stale fence captured before the failed restore is now rejected.
            await #expect(throws: PersistenceError.staleGeneration) {
                try await database.write(expecting: preRestoreFence) { _ in }
            }

            // Foreign-key & SQLite integrity checks pass and reopen preserves identical data.
            try await database.read { db in
                let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check")
                #expect(fkIssues.isEmpty)
                #expect(integrity == "ok")
            }

            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            #expect(reopened.initialRecoveryOutcome == .clean)
            #expect(try await reopened.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
            #expect(try await reopened.coordinationState().generation == beforeState.generation + 2)
        }
    }

    @Test func genuineSQLiteConstraintAndDeferredForeignKeyFailuresRollBackAtomically() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let beforeState = try await database.coordinationState()

            // 1. Genuine immediate SQLite constraint violation mid-transaction (invalid rating 11).
            let immediateConstraintService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, db in
                    if stage == .duringPersonalFactInsertion, let db {
                        try db.execute(sql: "INSERT INTO ratings VALUES (99999, 11, 0, 0, 0, 0)")
                    }
                }
            )
            let plan1 = try await immediateConstraintService.prepareImport(
                data: Data(Self.richReplacementV3JSON().utf8)
            )
            do {
                _ = try await immediateConstraintService.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan1)
                )
                Issue.record("Expected SQLite constraint rollback")
            } catch BackupRestoreFailure.transactionRolledBack(let detail, let invalidatedGen) {
                #expect(detail.isSQLiteConstraintError)
                #expect(invalidatedGen == beforeState.generation + 2)
            }
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)

            // 2. Genuine deferred foreign-key violation triggered at SQLite COMMIT boundary:
            // Mark a season with episodes as `is_known_empty = 1` (temporarily permitted by DEFERRABLE INITIALLY DEFERRED FK,
            // caught by verifyRestoredIntegrity / SQLite COMMIT).
            let deferredFKService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, db in
                    if stage == .duringReleaseEventReconstruction, let db {
                        // Flip season containing restored episode to declared_count = 0, is_known_empty = 1.
                        try db.execute(sql: "UPDATE seasons SET declared_count = 0, is_known_empty = 1")
                    }
                }
            )
            let plan2 = try await deferredFKService.prepareImport(
                data: Data(Self.richReplacementV3JSON().utf8)
            )
            do {
                _ = try await deferredFKService.applyRestore(
                    plan: plan2,
                    confirmation: .confirmReplaceAllPortableData(for: plan2)
                )
                Issue.record("Expected deferred FK rollback")
            } catch BackupRestoreFailure.transactionRolledBack(_, let invalidatedGen) {
                #expect(invalidatedGen == beforeState.generation + 4)
            }
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
            try await database.read { db in
                let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check")
                #expect(fkIssues.isEmpty)
                #expect(integrity == "ok")
            }
        }
    }

    @Test func postCommitFailureReportsCommittedDataWithoutCompensatingRollback() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeState = try await database.coordinationState()

            let failingPostCommit = RecordingPostCommitHandler(errorToThrow: FaultError.postCommitAdapter)
            let service = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                postCommitHandler: failingPostCommit
            )

            let plan = try await service.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )

            guard case .committedWithPostCommitFailure(let summary, let failure) = outcome else {
                Issue.record("Expected committedWithPostCommitFailure, got \(outcome)")
                return
            }
            #expect(outcome.didCommitDatabaseChanges)
            #expect(!failure.wasCancelled)
            #expect(summary.committedGeneration == beforeState.generation + 2)
            #expect(summary.committedRevision == beforeState.revision + 1)
            #expect(summary.counts.media == 2)
            #expect(summary.preferences.language == .italian)
            #expect(await failingPostCommit.receivedContexts.count == 1)

            // Verify committed replacement data persisted durably across reopen (never rolled back or compensated).
            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            #expect(reopened.initialRecoveryOutcome == .clean)
            try await reopened.read { db in
                let counts = try PortableStore.recordCounts(db)
                let language = try PortableStore.preferences(db).language
                let shellCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM foundation_media_items")
                #expect(counts == summary.counts)
                #expect(language == .italian)
                #expect(shellCount == 0)
            }
        }
    }

    @Test func reproduciblePreCommitStorageFailureLeavesDatabaseUnchanged() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let beforeState = try await database.coordinationState()

            let service = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let plan = try await service.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))

            // Turn the sibling restore lock path into a directory so `open(O_RDWR | O_EXLOCK)` fails deterministically before admission.
            let lockURL = AppDatabase.restoreLockURL(for: dbURL)
            try? FileManager.default.removeItem(at: lockURL)
            try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: lockURL) }

            do {
                _ = try await service.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                Issue.record("Expected storageFailureBeforeCommit")
            } catch BackupRestoreFailure.storageFailureBeforeCommit {
                // Expected pre-admission storage failure.
            }

            // Zero mutation and zero generation/revision change because admission never committed.
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
            let afterState = try await database.coordinationState()
            #expect(afterState.generation == beforeState.generation)
            #expect(afterState.revision == beforeState.revision)
            #expect(await !database.isRestoreActive())
        }
    }

    // MARK: - Section 8: Cancellation Boundaries (Before Admission, Mid-Transaction, After Commit)

    @Test(.timeLimit(.minutes(1))) func cancellationSemanticsBeforeAdmissionMidTransactionAndAfterCommit() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let beforeState = try await database.coordinationState()

            // 1. Cancel BEFORE admission: DB rows AND generation/revision stay 100% unchanged.
            let plainService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let preCancelPlan = try await plainService.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))
            let preCancelTask = Task { () async throws -> BackupRestoreOutcome in
                // Cancel self before calling applyRestore.
                withUnsafeCurrentTask { $0?.cancel() }
                return try await plainService.applyRestore(
                    plan: preCancelPlan,
                    confirmation: .confirmReplaceAllPortableData(for: preCancelPlan)
                )
            }
            let preCancelOutcome = try await preCancelTask.value
            #expect(preCancelOutcome == .cancelledBeforeAdmission)
            #expect(await plainService.planStatus(for: preCancelPlan.id) == .cancelled)
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
            #expect(try await database.coordinationState().generation == beforeState.generation)
            #expect(try await database.coordinationState().revision == beforeState.revision)

            // 2. Cancel AFTER admission, BEFORE commit: rolls back 100% of rows/prefs AND invalidates generation (+2).
            let midGate = SyncBarrier()
            let midService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .duringPreferenceReplacement {
                        try midGate.signalAndWait()
                    }
                }
            )
            let midCancelPlan = try await midService.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))
            let midTask = Task {
                try await midService.applyRestore(
                    plan: midCancelPlan,
                    confirmation: .confirmReplaceAllPortableData(for: midCancelPlan)
                )
            }
            await midGate.waitUntilSignaled()
            midTask.cancel()
            midGate.release()

            let midOutcome = try await midTask.value
            #expect(midOutcome == .cancelledAfterAdmissionRolledBack(invalidatedGeneration: beforeState.generation + 2))
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
            #expect(try await database.coordinationState().generation == beforeState.generation + 2)
            #expect(try await database.coordinationState().revision == beforeState.revision)
            #expect(await !database.isRestoreActive())

            // 3. Cancel AFTER SQLite commit (while post-commit side effect runs): MUST NOT report rollback!
            let postGate = AsyncBarrier()
            let postHandler = CancellablePostCommitHandler(barrier: postGate)
            let postService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                postCommitHandler: postHandler
            )
            let postPlan = try await postService.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))
            let postTask = Task {
                try await postService.applyRestore(
                    plan: postPlan,
                    confirmation: .confirmReplaceAllPortableData(for: postPlan)
                )
            }
            await postGate.waitUntilEntered()
            postTask.cancel()
            await postGate.release()

            let postOutcome = try await postTask.value
            guard case .committedWithPostCommitFailure(let committedSummary, let postFailure) = postOutcome else {
                Issue.record("Expected committedWithPostCommitFailure after post-commit cancellation, got \(postOutcome)")
                return
            }
            #expect(postOutcome.didCommitDatabaseChanges)
            #expect(postFailure.wasCancelled)
            #expect(committedSummary.wasCancelledAfterCommit)
            #expect(committedSummary.committedGeneration == beforeState.generation + 4)
            #expect(committedSummary.committedRevision == beforeState.revision + 1)
            #expect(try await database.read(PortableStore.recordCounts) == committedSummary.counts)
        }
    }

    // MARK: - Section 7: Restore Generation, Ownership Protection & Interruption Recovery (R-08)

    @Test(.timeLimit(.minutes(1))) func activeRestoreOwnerProtectsOddGenerationWhileAbandonedOddGenerationRecoversOnReopen() async throws {
        try await withDatabaseLocation { dbURL in
            let ownerDB = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? ownerDB.close() }
            try await ownerDB.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await ownerDB.read(BackupOperationalRestoreTests.fullDatabaseDump)

            // 1. Pause active restore AFTER admission (generation == 1, OS lock held, before Transaction 2 starts).
            let admissionGate = SyncBarrier()
            let ownerService = BackupRestoreService(
                database: ownerDB,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .afterAdmission {
                        try admissionGate.signalAndWait()
                    }
                }
            )
            let ownerPlan = try await ownerService.prepareImport(data: Data(Self.richReplacementV3JSON().utf8))
            let activeRestore = Task {
                try await ownerService.applyRestore(
                    plan: ownerPlan,
                    confirmation: .confirmReplaceAllPortableData(for: ownerPlan)
                )
            }
            await admissionGate.waitUntilSignaled()
            defer { admissionGate.release() }

            // Another AppDatabase instance opening the same SQLite file MUST detect the live owner
            // and MUST NOT clear or advance the odd generation!
            let observerDB = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? observerDB.close() }
            #expect(observerDB.initialRecoveryOutcome == .activeRestoreOwnerDetected)
            #expect(try await observerDB.coordinationState().generation == 1)
            #expect(try await observerDB.recoverAbandonedRestoreIfNeeded() == .activeRestoreOwnerDetected)
            await #expect(throws: PersistenceError.restoreActive) {
                _ = try await observerDB.captureFence()
            }
            await #expect(throws: PersistenceError.restoreActive) {
                try await observerDB.replace { _ in }
            }
            // Reader still sees 100% consistent pre-restore data.
            #expect(try await observerDB.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)

            // Release active owner -> completes and commits cleanly (generation == 2, revision == 2).
            admissionGate.release()
            let outcome = try await activeRestore.value
            #expect(outcome.didCommitDatabaseChanges)
            #expect(try await observerDB.coordinationState().generation == 2)
            #expect(try await observerDB.read(PortableStore.recordCounts).media == 2)

            // 2. Simulate interruption BEFORE restore exit cleanup (rollback succeeded, exit-cleanup generation update failed, lock released).
            let committedDump = try await ownerDB.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let exitFailService = BackupRestoreService(
                database: ownerDB,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .duringPortableCleanup {
                        throw FaultError.stage(.duringPortableCleanup)
                    }
                    if stage == .duringExitCleanup {
                        throw FaultError.exitCleanupInterrupted
                    }
                }
            )
            let interruptedPlan = try await exitFailService.prepareImport(
                data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(title: "Never Committed", language: "ENGLISH").utf8)
            )
            do {
                _ = try await exitFailService.applyRestore(
                    plan: interruptedPlan,
                    confirmation: .confirmReplaceAllPortableData(for: interruptedPlan)
                )
                Issue.record("Expected transactionRolledBackExitCleanupFailed")
            } catch BackupRestoreFailure.transactionRolledBackExitCleanupFailed {
                // Expected: rollback completed, odd generation (3) persisted, admission & lock released.
            }

            #expect(await !ownerDB.isRestoreActive())
            #expect(try await ownerDB.coordinationState().generation == 3)

            // Process-equivalent reopen detects abandoned odd generation (no live lock owner!) and recovers 3 -> 4 safely.
            let recoveredDB = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? recoveredDB.close() }
            #expect(recoveredDB.initialRecoveryOutcome == .recoveredAbandonedGeneration(to: 4))
            #expect(try await recoveredDB.coordinationState().generation == 4)
            #expect(try await recoveredDB.read(BackupOperationalRestoreTests.fullDatabaseDump) == committedDump)

            // Database is unblocked and accepts fresh normal writes without replaying the abandoned restore.
            try await recoveredDB.write { db in
                try PortableStore.setPreferences(db, PortablePreferences(
                    theme: .light,
                    language: .english,
                    hideEpisodeSpoilers: false,
                    displayModes: .init(),
                    notificationLeadDays: .one,
                    notifyMovieReleases: true,
                    notifySeasonPremieres: true,
                    notifyEpisodeAirings: true
                ))
            }
            #expect(try await recoveredDB.read(PortableStore.preferences).theme == .light)
        }
    }

    /// Supports real OS `SIGKILL` interrupted-process recovery verification when driven by an external
    /// host process (`BINGEE_EXTERNAL_RECOVERY_DB_PATH` + `BINGEE_EXTERNAL_RECOVERY_MODE`), and runs
    /// a self-contained abandoned-odd-generation reopen check during ordinary CI runs.
    @Test func externalOrSimulatedInterruptedProcessRecoveryVerification() async throws {
        let env = ProcessInfo.processInfo.environment
        if let dbPath = env["BINGEE_EXTERNAL_RECOVERY_DB_PATH"],
           let mode = env["BINGEE_EXTERNAL_RECOVERY_MODE"]
        {
            let url = URL(fileURLWithPath: dbPath)
            switch mode {
            case "seed":
                let db = try AppDatabase.makeDatabase(at: url)
                defer { try? db.close() }
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
                #expect(try await db.coordinationState().generation == 0)
            case "verify-active-owner":
                let db = try AppDatabase.makeDatabase(at: url)
                defer { try? db.close() }
                #expect(db.initialRecoveryOutcome == .activeRestoreOwnerDetected)
                #expect(try await db.coordinationState().generation == 1)
                #expect(try await db.read(PortableStore.recordCounts).media == 2)
            case "verify-after-sigkill":
                let db = try AppDatabase.makeDatabase(at: url)
                defer { try? db.close() }
                #expect(db.initialRecoveryOutcome == .recoveredAbandonedGeneration(to: 2))
                #expect(try await db.coordinationState().generation == 2)
                try await db.read { db in
                    let mediaCount = try PortableStore.recordCounts(db).media
                    let shellCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM foundation_media_items")
                    let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                    let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check")
                    #expect(mediaCount == 2)
                    #expect(shellCount == 1)
                    #expect(fkIssues.isEmpty)
                    #expect(integrity == "ok")
                }
            default:
                Issue.record("Unknown BINGEE_EXTERNAL_RECOVERY_MODE: \(mode)")
            }
            return
        }

        // Default CI path: simulated crash leaving persisted odd generation with no lock owner.
        try await withDatabaseLocation { dbURL in
            do {
                let initial = try AppDatabase.makeDatabase(at: dbURL)
                defer { try? initial.close() }
                try await initial.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            }
            do {
                let crashedWriter = try DatabasePool(path: dbURL.path)
                defer { try? crashedWriter.close() }
                try await crashedWriter.write { db in
                    try db.execute(sql: "UPDATE restore_state SET generation = 5")
                }
            }
            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            #expect(reopened.initialRecoveryOutcome == .recoveredAbandonedGeneration(to: 6))
            #expect(try await reopened.coordinationState().generation == 6)
            #expect(try await reopened.read(PortableStore.recordCounts).media == 2)
        }
    }

    // MARK: - Helpers

    private static func richReplacementV3JSON() -> String {
        """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "101"},
                "externalRefs": [{"source": "TMDB", "externalId": "101"}, {"source": "TMDB", "externalId": "90101"}],
                "mediaType": "MOVIE",
                "title": "Replacement Movie",
                "releaseDate": "2026-06-15",
                "isFavorite": true,
                "favoriteAddedAt": "2026-06-01T12:00:00.123456789Z",
                "runtimeMinutes": 115,
                "genres": [{"name": "Drama", "source": "TMDB", "genreId": 18}]
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "202"},
                "externalRefs": [{"source": "TMDB", "externalId": "202"}],
                "mediaType": "SERIES",
                "title": "Replacement Series",
                "isFavorite": false,
                "genres": [{"name": "Legacy", "source": null, "genreId": null}]
              }
            ],
            "seasons": [
              {"mediaRef": {"source": "TMDB", "externalId": "202"}, "externalRef": {"source": "TMDB", "externalId": "2021"}, "seasonNumber": 1, "airDate": "2026-06-20", "episodeCount": 1, "isKnownEmpty": false}
            ],
            "episodes": [
              {"seasonRef": {"source": "TMDB", "externalId": "2021"}, "externalRef": {"source": "TMDB", "externalId": "20211"}, "episodeNumber": 1, "title": "Ep 1", "airDate": "2026-06-20", "runtimeMinutes": 45}
            ],
            "library": [
              {"mediaRef": {"source": "TMDB", "externalId": "202"}, "mediaType": "SERIES", "addedAt": "2026-06-01T10:00:00Z"}
            ],
            "movieProgress": [
              {"mediaRef": {"source": "TMDB", "externalId": "101"}, "watchedAt": "2026-06-01T12:00:00Z", "watchedDate": "2026-06-01"}
            ],
            "seriesProgress": [],
            "abandonedSeries": [{"mediaRef": {"source": "TMDB", "externalId": "202"}}],
            "episodeProgress": [
              {"episodeRef": {"source": "TMDB", "externalId": "20211"}, "watchedAt": "2026-06-01T13:00:00Z"}
            ],
            "ratings": [
              {"mediaRef": {"source": "TMDB", "externalId": "101"}, "mediaType": "MOVIE", "rating": 9, "ratedAt": "2026-06-01T12:00:00Z", "updatedAt": "2026-06-01T12:00:00Z"}
            ],
            "preferences": {
              "notificationLeadDays": 7,
              "notifyMovieReleases": true,
              "notifySeasonPremieres": true,
              "notifyEpisodeAirings": false,
              "theme": "LIGHT",
              "language": "ITALIAN",
              "hideEpisodeSpoilers": true,
              "profileDisplayModes": {
                "watchedMovies": "GRID", "watchedTvSeries": "GRID",
                "watchLaterMovies": "LIST", "watchLaterTvSeries": "LIST",
                "favoritesMovies": "GRID", "favoritesTvSeries": "GRID"
              }
            }
          }
        }
        """
    }
}

private enum FaultError: Error, Equatable {
    case stage(RestoreFaultStage)
    case postCommitAdapter
    case exitCleanupInterrupted
    case timedOut
}

private actor RecordingPostCommitHandler: BackupPostCommitHandling {
    private(set) var receivedContexts: [BackupPostCommitContext] = []
    private let errorToThrow: (any Error)?

    init(errorToThrow: (any Error)? = nil) {
        self.errorToThrow = errorToThrow
    }

    func handleCommittedRestore(_ context: BackupPostCommitContext) async throws {
        receivedContexts.append(context)
        if let errorToThrow {
            throw errorToThrow
        }
    }
}

private actor AsyncBarrier {
    private var entered = false
    private var released = false
    private var enterWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        for waiter in enterWaiters { waiter.resume() }
        enterWaiters.removeAll()
        guard !released else { return }
        await withCheckedContinuation { continuation in
            releaseWaiters.append(continuation)
        }
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { continuation in
            enterWaiters.append(continuation)
        }
    }

    func release() {
        released = true
        for waiter in releaseWaiters { waiter.resume() }
        releaseWaiters.removeAll()
    }
}

private struct CancellablePostCommitHandler: BackupPostCommitHandling {
    let barrier: AsyncBarrier

    func handleCommittedRestore(_ context: BackupPostCommitContext) async throws {
        await barrier.enterAndWait()
        try Task.checkCancellation()
    }
}

/// Deterministic cross-thread barrier for synchronous SQLite transaction hooks without sleep-based timing.
final class SyncBarrier: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let semaphore = DispatchSemaphore(value: 0)

    init() {
        (stream, continuation) = AsyncStream.makeStream()
    }

    func signalAndWait() throws {
        continuation.yield(())
        continuation.finish()
        guard semaphore.wait(timeout: .now() + .seconds(15)) == .success else {
            throw FaultError.timedOut
        }
    }

    func waitUntilSignaled() async {
        for await _ in stream { return }
    }

    func release() {
        semaphore.signal()
    }
}
