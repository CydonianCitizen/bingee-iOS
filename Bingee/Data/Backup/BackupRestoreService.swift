import Foundation
import GRDB

/// Operational headless backup restore service connecting the strict backup codec and validator
/// to atomic GRDB persistence, generation/revision fencing, and explicit replacement confirmation.
/// Independent of SwiftUI, network access, credentials, and document pickers.
struct BackupRestoreService: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> PortableInstant
    private let timeZone: @Sendable () -> TimeZone
    private let postCommitHandler: any BackupPostCommitHandling
    private let maxEncodedBytes: Int
    private let ledger = ImportPlanLedger()
    private let faultInjector: RestoreFaultInjector?

    /// Production initializer (zero test-only hooks).
    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        postCommitHandler: any BackupPostCommitHandling = NoOpBackupPostCommitHandler(),
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) {
        self.database = database
        self.clock = clock
        self.timeZone = timeZone
        self.postCommitHandler = postCommitHandler
        self.maxEncodedBytes = maxEncodedBytes
        self.faultInjector = nil
    }

    /// Internal initializer with deterministic fault-injection seam for testing only.
    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        postCommitHandler: any BackupPostCommitHandling = NoOpBackupPostCommitHandler(),
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        faultInjector: RestoreFaultInjector?
    ) {
        self.database = database
        self.clock = clock
        self.timeZone = timeZone
        self.postCommitHandler = postCommitHandler
        self.maxEncodedBytes = maxEncodedBytes
        self.faultInjector = faultInjector
    }

    // MARK: - Plan Preparation (Single Read, Strict Parse & Semantic Validation)

    /// Acquires, strictly parses, and validates a backup file exactly once into an immutable plan.
    /// Never modifies database contents, portable preferences, or device-local state, and never retains the file URL.
    func prepareImport(
        from fileURL: URL,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        checkEncodedByteLimit: Bool = true
    ) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        try await ensureRestoreNotActive()

        let context = currentValidationContext()
        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try await BackupCodec.importBackupAsync(
                fileURL: fileURL,
                context: context,
                maxBytes: maxEncodedBytes,
                chunkSize: chunkSize,
                checkEncodedByteLimit: checkEncodedByteLimit
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot)
    }

    /// Acquires, strictly parses, and validates raw backup bytes once into an immutable plan.
    func prepareImport(
        data: Data,
        checkEncodedByteLimit: Bool = true
    ) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        try await ensureRestoreNotActive()

        let context = currentValidationContext()
        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try BackupCodec.importBackup(
                data: data,
                context: context,
                maxBytes: maxEncodedBytes,
                checkEncodedByteLimit: checkEncodedByteLimit
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot)
    }

    /// Acquires, strictly parses, and validates bytes from an incremental `BackupByteSource` once into an immutable plan.
    func prepareImport<Source: BackupByteSource>(
        from source: inout Source,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        checkEncodedByteLimit: Bool = true
    ) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        try await ensureRestoreNotActive()

        let context = currentValidationContext()
        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try BackupCodec.importBackup(
                from: &source,
                context: context,
                maxBytes: maxEncodedBytes,
                chunkSize: chunkSize,
                isCancelled: { Task.isCancelled },
                checkEncodedByteLimit: checkEncodedByteLimit
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot)
    }

    // MARK: - Plan Inspection & Cancellation

    /// Cancels an unconfirmed prepared import plan without modifying database contents, preferences, or device-local state.
    func cancelImport(_ plan: PreparedBackupImportPlan) async throws {
        guard plan.databaseID == database.instanceID else {
            throw BackupRestoreFailure.wrongDatabase(expected: database.instanceID, actual: plan.databaseID)
        }
        if let failure = await ledger.cancel(planID: plan.id, databaseID: database.instanceID) {
            throw failure
        }
    }

    func planStatus(for planID: UUID) async -> PreparedImportPlanStatus? {
        await ledger.status(for: planID)
    }

    func isRestoreActive() async -> Bool {
        await database.isRestoreActive()
    }

    // MARK: - Atomic Confirmed Replacement

    /// Applies an explicitly confirmed immutable import plan inside a single atomic GRDB replacement transaction.
    /// Once SQLite commits, cancellation or post-commit errors never report rollback and never trigger compensation.
    func applyRestore(
        plan: PreparedBackupImportPlan,
        confirmation: BackupRestoreConfirmation
    ) async throws -> BackupRestoreOutcome {
        guard plan.databaseID == database.instanceID else {
            throw BackupRestoreFailure.wrongDatabase(expected: database.instanceID, actual: plan.databaseID)
        }

        try validateConfirmation(confirmation, against: plan)

        if Task.isCancelled {
            return .cancelledBeforeAdmission
        }

        if let claimFailure = await ledger.beginExecution(planID: plan.id, databaseID: database.instanceID) {
            throw claimFailure
        }

        let snapshot = plan.snapshot
        let injector = faultInjector
        let replaceHooks: ReplaceFaultHooks? = injector.map { injector in
            ReplaceFaultHooks(
                afterAdmission: { try injector.trigger(.afterAdmission, db: nil) },
                beforeCommit: { try injector.trigger(.beforeCommit, db: nil) },
                onExitCleanup: { try injector.trigger(.duringExitCleanup, db: nil) }
            )
        }

        let executionResult = await database.replaceDetailed(
            expecting: plan.capturedFence,
            faultHooks: replaceHooks
        ) { db, isCancelled -> (retainedRowCount: Int, releaseEventCount: Int) in
            try Self.executeReplacementTransaction(
                db,
                snapshot: snapshot,
                isCancelled: isCancelled,
                faultInjector: injector
            )
        }

        switch executionResult {
        case .success(let committed):
            await ledger.markCommitted(planID: plan.id, databaseID: database.instanceID)

            let postCommitContext = BackupPostCommitContext(
                planID: plan.id,
                sourceVersion: snapshot.sourceVersion,
                exportedAt: snapshot.exportedAt,
                committedGeneration: committed.generation,
                committedRevision: committed.revision,
                counts: snapshot.counts,
                preferences: snapshot.preferences,
                reconstructedReleaseEventCount: committed.value.releaseEventCount,
                isImportOnly: snapshot.exportEligibility.isImportOnly
            )

            var postCommitFailure: BackupPostCommitFailure?
            do {
                if let injector {
                    try injector.trigger(.duringPostCommitSideEffects, db: nil)
                }
                try await postCommitHandler.handleCommittedRestore(postCommitContext)
            } catch {
                postCommitFailure = BackupPostCommitFailure(error: error)
            }

            let summary = BackupRestoreCommitSummary(
                planID: plan.id,
                sourceVersion: snapshot.sourceVersion,
                exportedAt: snapshot.exportedAt,
                committedGeneration: committed.generation,
                committedRevision: committed.revision,
                counts: snapshot.counts,
                favoriteCount: snapshot.favoriteCount,
                retainedRowCount: committed.value.retainedRowCount,
                reconstructedReleaseEventCount: committed.value.releaseEventCount,
                preferences: snapshot.preferences,
                exportEligibility: snapshot.exportEligibility,
                wasCancelledAfterCommit: committed.wasCancelledAfterCommit || Task.isCancelled || (postCommitFailure?.wasCancelled == true)
            )

            if let postCommitFailure {
                return .committedWithPostCommitFailure(summary, postCommitFailure)
            }
            return .committed(summary)

        case .failure(.cancelledBeforeAdmission):
            await ledger.markCancelled(planID: plan.id)
            return .cancelledBeforeAdmission

        case .failure(.cancelledAfterAdmissionRolledBack(let invalidatedGeneration)):
            await ledger.markCancelled(planID: plan.id)
            return .cancelledAfterAdmissionRolledBack(invalidatedGeneration: invalidatedGeneration)

        case .failure(.failedBeforeAdmission(let error)):
            if let persistenceError = error as? PersistenceError, persistenceError == .restoreActive {
                await ledger.restoreReadyAfterPreAdmissionContention(planID: plan.id)
                throw BackupRestoreFailure.restoreAlreadyInProgress
            }
            await ledger.markFailed(planID: plan.id)
            throw BackupRestoreFailure.storageFailureBeforeCommit(BackupStorageErrorDetail(error: error))

        case .failure(.rolledBackAfterAdmission(let error, let invalidatedGeneration)):
            await ledger.markFailed(planID: plan.id)
            if let persistenceError = error as? PersistenceError {
                switch persistenceError {
                case .staleGeneration:
                    throw BackupRestoreFailure.stalePlan(.generationChanged(expected: plan.capturedFence.generation))
                case .staleRevision:
                    throw BackupRestoreFailure.stalePlan(.databaseMutated(expectedRevision: plan.capturedFence.revision))
                case .staleLanguage:
                    throw BackupRestoreFailure.stalePlan(.languageChanged(expectedLanguage: plan.capturedFence.language))
                case .restoreActive:
                    throw BackupRestoreFailure.restoreAlreadyInProgress
                default:
                    break
                }
            }
            throw BackupRestoreFailure.transactionRolledBack(
                error: BackupStorageErrorDetail(error: error),
                invalidatedGeneration: invalidatedGeneration
            )

        case .failure(.rolledBackExitCleanupFailed(let originalError, let cleanupError)):
            await ledger.markFailed(planID: plan.id)
            throw BackupRestoreFailure.transactionRolledBackExitCleanupFailed(
                originalError: BackupStorageErrorDetail(error: originalError),
                cleanupError: BackupStorageErrorDetail(error: cleanupError)
            )
        }
    }

    // MARK: - Staged Single-Transaction Replacement

    private static func executeReplacementTransaction(
        _ db: Database,
        snapshot: ValidatedBackupSnapshot,
        isCancelled: () -> Bool,
        faultInjector: RestoreFaultInjector?
    ) throws -> (retainedRowCount: Int, releaseEventCount: Int) {
        if isCancelled() { throw CancellationError() }

        // Stage 1: Clear previous portable, retention, derived, and disposable technical tables (BACKUP-004/005, R-05).
        try PortableStore.clearPortableAndTechnicalTables(db)
        try faultInjector?.trigger(.duringPortableCleanup, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 2: Insert media rows and build indexed local-ID map.
        let mediaIndex = try PortableStore.insertValidatedMediaRows(
            db,
            media: snapshot.media,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.afterMediaInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 3: Insert qualified external aliases (preserving overlapping movie/series IDs and multiple aliases).
        try PortableStore.insertValidatedMediaAliases(
            db,
            media: snapshot.media,
            localIDs: mediaIndex.localIDs,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.afterAliasInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 4: Insert ordered genres.
        try PortableStore.insertValidatedMediaGenres(
            db,
            media: snapshot.media,
            localIDs: mediaIndex.localIDs,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.afterGenreInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 5: Insert seasons and episodes preserving partial coverage and explicit known-empty evidence.
        let seasonEpisodeIndex = try PortableStore.insertValidatedSeasonsAndEpisodes(
            db,
            seasons: snapshot.seasons,
            episodes: snapshot.episodes,
            mediaIDByPrimaryReference: mediaIndex.idByPrimaryReference,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.duringSeasonAndEpisodeInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 6: Insert all personal facts (membership, favorites, ratings, movie/series/episode progress, abandonment).
        try PortableStore.insertValidatedPersonalFacts(
            db,
            media: snapshot.media,
            mediaLocalIDs: mediaIndex.localIDs,
            episodes: snapshot.episodes,
            episodeLocalIDs: seasonEpisodeIndex.episodeLocalIDs,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.duringPersonalFactInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 7: Replace complete portable preferences in place inside the same transaction.
        try PortableStore.setPreferences(db, snapshot.preferences)
        try faultInjector?.trigger(.duringPreferenceReplacement, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 8: Persist durable D-02 Option A import-only retention facts.
        let retainedRowCount = try PortableStore.insertValidatedRetention(
            db,
            media: snapshot.media,
            mediaLocalIDs: mediaIndex.localIDs,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.duringRetentionInsertion, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 9: Reconstruct locally derivable alias-safe release events without fabricating freshness (R-07, R-11).
        let releaseEventCount = try PortableStore.reconstructReleaseEvents(
            db,
            media: snapshot.media,
            mediaLocalIDs: mediaIndex.localIDs,
            seasons: snapshot.seasons,
            seasonLocalIDs: seasonEpisodeIndex.seasonLocalIDs,
            seasonMediaLocalIDs: seasonEpisodeIndex.seasonMediaLocalIDs,
            episodes: snapshot.episodes,
            episodeLocalIDs: seasonEpisodeIndex.episodeLocalIDs,
            episodeSeasonIndices: seasonEpisodeIndex.episodeSeasonIndices,
            isCancelled: isCancelled
        )
        try faultInjector?.trigger(.duringReleaseEventReconstruction, db: db)
        if isCancelled() { throw CancellationError() }

        // Stage 10: Verify counts, empty technical tables, and foreign-key integrity prior to commit.
        try PortableStore.verifyRestoredIntegrity(
            db,
            expectedCounts: snapshot.counts,
            expectedRetainedRowCount: retainedRowCount,
            expectedReleaseEventCount: releaseEventCount
        )

        return (retainedRowCount: retainedRowCount, releaseEventCount: releaseEventCount)
    }

    // MARK: - Helpers

    private func currentValidationContext() -> RestoreValidationContext {
        RestoreValidationContext.make(restoreInstant: clock(), timeZone: timeZone())
    }

    private func ensureRestoreNotActive() async throws {
        if await database.isRestoreActive() {
            throw BackupRestoreFailure.restoreAlreadyInProgress
        }
    }

    private func registerPreparedPlan(snapshot: ValidatedBackupSnapshot) async throws -> PreparedBackupImportPlan {
        let fence: WriteFence
        do {
            fence = try await database.captureFence(checkLanguage: true, checkRevision: true)
        } catch PersistenceError.restoreActive {
            throw BackupRestoreFailure.restoreAlreadyInProgress
        } catch {
            throw BackupRestoreFailure.storageFailureBeforeCommit(BackupStorageErrorDetail(error: error))
        }

        let plan = PreparedBackupImportPlan(
            databaseID: database.instanceID,
            capturedFence: fence,
            snapshot: snapshot
        )
        await ledger.register(plan: plan)
        return plan
    }

    private func validateConfirmation(
        _ confirmation: BackupRestoreConfirmation,
        against plan: PreparedBackupImportPlan
    ) throws {
        guard confirmation.planID == plan.id else {
            throw BackupRestoreFailure.confirmationInvalid(
                .planMismatch(expectedPlanID: plan.id, confirmationPlanID: confirmation.planID)
            )
        }
        guard confirmation.expectedSourceVersion == plan.preview.sourceVersion,
              confirmation.expectedExportedAt == plan.preview.exportedAt,
              confirmation.expectedCounts == plan.preview.counts
        else {
            throw BackupRestoreFailure.confirmationInvalid(.previewSnapshotMismatch)
        }

        if plan.requiresImportOnlyConfirmation {
            let expectedReasons = plan.preview.exportEligibility.blockingReasons
            guard let ack = confirmation.importOnlyAcknowledgment else {
                throw BackupRestoreFailure.confirmationInvalid(
                    .importOnlyAcknowledgmentRequired(expectedReasons)
                )
            }
            guard ack.blockingReasons == expectedReasons else {
                throw BackupRestoreFailure.confirmationInvalid(
                    .importOnlyAcknowledgmentMismatch(expected: expectedReasons, acknowledged: ack.blockingReasons)
                )
            }
        }
    }
}

// MARK: - Actor-Isolated Import Plan Lifecycle Ledger

private actor ImportPlanLedger {
    private enum InternalState {
        case ready
        case inFlight
        case cancelled
        case consumed
        case superseded(by: UUID)
        case failed
    }

    private struct Entry {
        let databaseID: UUID
        var state: InternalState
    }

    private var entries: [UUID: Entry] = [:]

    func register(plan: PreparedBackupImportPlan) {
        entries[plan.id] = Entry(databaseID: plan.databaseID, state: .ready)
    }

    func status(for planID: UUID) -> PreparedImportPlanStatus? {
        guard let entry = entries[planID] else { return nil }
        switch entry.state {
        case .ready, .inFlight:
            return .ready
        case .cancelled:
            return .cancelled
        case .consumed:
            return .consumed
        case .superseded(let by):
            return .superseded(by: by)
        case .failed:
            return .failed
        }
    }

    func cancel(planID: UUID, databaseID: UUID) -> BackupRestoreFailure? {
        guard var entry = entries[planID] else {
            return .unknownPlan(planID)
        }
        guard entry.databaseID == databaseID else {
            return .wrongDatabase(expected: databaseID, actual: entry.databaseID)
        }
        switch entry.state {
        case .ready:
            entry.state = .cancelled
            entries[planID] = entry
            return nil
        case .cancelled:
            return nil
        case .inFlight:
            return .restoreAlreadyInProgress
        case .consumed:
            return .planAlreadyConsumed(planID)
        case .superseded(let by):
            return .stalePlan(.supersededByRestore(planID: by))
        case .failed:
            return .planFailedPreviously(planID)
        }
    }

    func beginExecution(planID: UUID, databaseID: UUID) -> BackupRestoreFailure? {
        guard var entry = entries[planID] else {
            return .unknownPlan(planID)
        }
        guard entry.databaseID == databaseID else {
            return .wrongDatabase(expected: databaseID, actual: entry.databaseID)
        }
        switch entry.state {
        case .ready:
            entry.state = .inFlight
            entries[planID] = entry
            return nil
        case .inFlight:
            return .restoreAlreadyInProgress
        case .cancelled:
            return .planCancelled(planID)
        case .consumed:
            return .planAlreadyConsumed(planID)
        case .superseded(let by):
            return .stalePlan(.supersededByRestore(planID: by))
        case .failed:
            return .planFailedPreviously(planID)
        }
    }

    func restoreReadyAfterPreAdmissionContention(planID: UUID) {
        guard var entry = entries[planID] else { return }
        if case .inFlight = entry.state {
            entry.state = .ready
            entries[planID] = entry
        }
    }

    func markCommitted(planID: UUID, databaseID: UUID) {
        for (otherID, var otherEntry) in entries where otherEntry.databaseID == databaseID {
            if otherID == planID {
                otherEntry.state = .consumed
                entries[otherID] = otherEntry
            } else if case .ready = otherEntry.state {
                otherEntry.state = .superseded(by: planID)
                entries[otherID] = otherEntry
            }
        }
    }

    func markCancelled(planID: UUID) {
        guard var entry = entries[planID] else { return }
        entry.state = .cancelled
        entries[planID] = entry
    }

    func markFailed(planID: UUID) {
        guard var entry = entries[planID] else { return }
        entry.state = .failed
        entries[planID] = entry
    }
}
