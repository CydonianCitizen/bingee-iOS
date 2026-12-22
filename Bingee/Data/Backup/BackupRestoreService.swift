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
    private let invalidateProjection: (@Sendable () throws -> Void)?
    let maxEncodedBytes: Int
    private let ledger = ImportPlanLedger()
    private let faultInjector: RestoreFaultInjector?

    /// Production initializer (zero test-only hooks).
    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        postCommitHandler: any BackupPostCommitHandling = NoOpBackupPostCommitHandler(),
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        invalidateProjection: (@Sendable () throws -> Void)? = nil
    ) {
        self.database = database
        self.clock = clock
        self.timeZone = timeZone
        self.postCommitHandler = postCommitHandler
        self.maxEncodedBytes = min(maxEncodedBytes, BackupLimits.maxEncodedBytes)
        self.invalidateProjection = invalidateProjection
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
        self.maxEncodedBytes = min(maxEncodedBytes, BackupLimits.maxEncodedBytes)
        self.invalidateProjection = nil
        self.faultInjector = faultInjector
    }

    // MARK: - Plan Preparation (Single Read, Strict Parse & Semantic Validation)

    /// Acquires, strictly parses, and validates a backup file exactly once into an immutable plan.
    /// May recover abandoned coordination. Leaves personal data and preferences untouched.
    func prepareImport(
        from fileURL: URL,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes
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
                chunkSize: chunkSize
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot, assessedAt: context.restoreInstant)
    }

    /// Acquires, strictly parses, and validates raw backup bytes once into an immutable plan.
    func prepareImport(
        data: Data
    ) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        try await ensureRestoreNotActive()

        let context = currentValidationContext()
        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try BackupCodec.importBackup(
                data: data,
                context: context,
                maxBytes: maxEncodedBytes
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot, assessedAt: context.restoreInstant)
    }

    /// Acquires, strictly parses, and validates bytes from an incremental `BackupByteSource` once into an immutable plan.
    func prepareImport<Source: BackupByteSource>(
        from source: inout Source,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes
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
                isCancelled: { Task.isCancelled }
            )
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        return try await registerPreparedPlan(snapshot: snapshot, assessedAt: context.restoreInstant)
    }

    /// Files and onboarding preserve the receiving device's preferences for every version.
    /// The original legacy API remains available for historical v3 conformance runs.
    func preparePersonalImport(data: Data) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        let payload: PreparedBackupImportPlan.Payload
        do {
            payload = .personal(try BackupV4Decoder.decode(data: data))
        } catch is BackupV4Error {
            do {
                payload = .legacy(try BackupCodec.importBackup(data: data, context: currentValidationContext(),
                                                               maxBytes: maxEncodedBytes))
            } catch let failure as BackupFailure {
                throw BackupRestoreFailure.inputRejected(failure)
            }
        }
        let fence = try await database.captureFence(checkLanguage: true, checkRevision: true)
        let preferences = try await database.read { try PortableStore.preferences($0) }
        let plan = PreparedBackupImportPlan(databaseID: database.instanceID, capturedFence: fence,
                                           assessedAt: clock(), payload: payload, preferences: preferences)
        try Task.checkCancellation()
        await ledger.register(plan: plan)
        return plan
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

        if let claimFailure = await ledger.beginExecution(planID: plan.id, databaseID: database.instanceID) {
            throw claimFailure
        }

        if Task.isCancelled {
            await ledger.markCancelled(planID: plan.id)
            return .cancelledBeforeAdmission
        }

        do {
            try validateCurrentRepresentability(of: plan)
        } catch is CancellationError {
            await ledger.markCancelled(planID: plan.id)
            return .cancelledBeforeAdmission
        } catch {
            await ledger.releaseExecutionClaim(planID: plan.id)
            throw error
        }

        let snapshot = plan.preview
        let injector = faultInjector
        let replaceHooks: ReplaceFaultHooks? = injector.map { injector in
            ReplaceFaultHooks(
                afterAdmission: { try injector.trigger(.afterAdmission, db: nil) },
                beforeCommit: { try injector.trigger(.beforeCommit, db: nil) },
                onExitCleanup: { try injector.trigger(.duringExitCleanup, db: nil) }
            )
        }

        let invalidateProjection = invalidateProjection
        let executionResult = await database.replaceDetailed(
            expecting: plan.capturedFence,
            faultHooks: replaceHooks
        ) { db, isCancelled -> (retainedRowCount: Int, releaseEventCount: Int) in
            if case .personal(let document) = plan.payload {
                try document.replace(in: db, preview: snapshot, isCancelled: isCancelled)
                if !isCancelled() { try invalidateProjection?() }
                return (0, 0)
            }
            let result = try Self.executeReplacementTransaction(
                db,
                snapshot: plan.snapshot,
                preservePreferences: plan.preservePreferences,
                isCancelled: isCancelled,
                faultInjector: injector
            )
            // Make the previous generation unreadable before SQLite can commit the replacement.
            if !isCancelled() { try invalidateProjection?() }
            return result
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
                await ledger.releaseExecutionClaim(planID: plan.id)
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
        preservePreferences: Bool,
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
        if !preservePreferences { try PortableStore.setPreferences(db, snapshot.preferences) }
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

    private func registerPreparedPlan(
        snapshot: ValidatedBackupSnapshot,
        assessedAt: PortableInstant
    ) async throws -> PreparedBackupImportPlan {
        let fence: WriteFence
        do {
            fence = try await database.captureFence(checkLanguage: true, checkRevision: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch PersistenceError.restoreActive {
            throw BackupRestoreFailure.restoreAlreadyInProgress
        } catch {
            throw BackupRestoreFailure.storageFailureBeforeCommit(BackupStorageErrorDetail(error: error))
        }

        let plan = PreparedBackupImportPlan(
            databaseID: database.instanceID,
            capturedFence: fence,
            assessedAt: assessedAt,
            snapshot: snapshot
        )
        try Task.checkCancellation()
        await ledger.register(plan: plan)
        return plan
    }

    private func validateCurrentRepresentability(of plan: PreparedBackupImportPlan) throws {
        guard !plan.preservePreferences else { return }
        let snapshot = try plan.snapshot
        let now = clock()
        let cutoff = BackupExportEligibilityEvaluator.earliestSafeExportAt(for: snapshot.media)
        // The only clock-dependent change in canonical size is the UTF-8 width of the envelope timestamp.
        guard max(now, cutoff).iso8601.utf8.count != max(plan.assessedAt, cutoff).iso8601.utf8.count else {
            return
        }
        let current = try snapshot.reassess(at: now, maxEncodedBytes: maxEncodedBytes)
        guard Self.matchesImportOnlyReasons(
            current.importOnlyReasons,
            plan.preview.exportEligibility.importOnlyReasons
        ) else {
            throw BackupRestoreFailure.confirmationInvalid(.previewSnapshotMismatch)
        }
    }

    private static func matchesImportOnlyReasons(
        _ lhs: [BackupExportBlockingReason],
        _ rhs: [BackupExportBlockingReason]
    ) -> Bool {
        normalizeByteLimitObservation(lhs) == normalizeByteLimitObservation(rhs)
    }

    private static func normalizeByteLimitObservation(
        _ reasons: [BackupExportBlockingReason]
    ) -> [BackupExportBlockingReason] {
        reasons.map { reason in
            if case .encodedBytesExceedLimit(let limit, _) = reason {
                return .encodedBytesExceedLimit(limit: limit, minimumObservedBytes: 0)
            }
            return reason
        }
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

        let expectedReasons = plan.preview.exportEligibility.importOnlyReasons
        if let acknowledgement = confirmation.importOnlyAcknowledgment {
            guard acknowledgement.blockingReasons == expectedReasons else {
                throw BackupRestoreFailure.confirmationInvalid(
                    .importOnlyAcknowledgmentMismatch(expected: expectedReasons, acknowledged: acknowledgement.blockingReasons)
                )
            }
        } else if plan.requiresImportOnlyConfirmation {
            throw BackupRestoreFailure.confirmationInvalid(.importOnlyAcknowledgmentRequired(expectedReasons))
        }
    }
}

/// Sealed immutable import plan created from a single bounded read, strict parse, and semantic validation.
/// Never retains an external file URL or byte stream; carries the originating database identity and write fence.
struct PreparedBackupImportPlan: Equatable, Sendable {
    let id: UUID
    let databaseID: UUID
    let capturedFence: WriteFence
    fileprivate let assessedAt: PortableInstant
    let preview: BackupImportPreview

    fileprivate enum Payload: Equatable, Sendable {
        case legacy(ValidatedBackupSnapshot)
        case personal(BackupV4Document)
    }
    fileprivate let payload: Payload
    fileprivate let preservePreferences: Bool

    var snapshot: ValidatedBackupSnapshot {
        get throws {
            guard case .legacy(let value) = payload else { throw PersistenceError.invalidRecord }
            return value
        }
    }

    fileprivate init(databaseID: UUID, capturedFence: WriteFence, assessedAt: PortableInstant,
                     snapshot: ValidatedBackupSnapshot) {
        self.init(databaseID: databaseID, capturedFence: capturedFence, assessedAt: assessedAt,
                  payload: .legacy(snapshot), preferences: snapshot.preferences, preservePreferences: false)
    }

    fileprivate init(databaseID: UUID, capturedFence: WriteFence, assessedAt: PortableInstant,
                     payload: Payload, preferences: PortablePreferences, preservePreferences: Bool = true) {
        self.id = UUID()
        self.databaseID = databaseID
        self.capturedFence = capturedFence
        self.assessedAt = assessedAt
        self.payload = payload
        self.preservePreferences = preservePreferences
        switch payload {
        case .legacy(let value):
            if preservePreferences {
                var notes = value.preview.normalizations
                notes.legacyPreferencesDefaulted = false
                preview = .init(sourceVersion: value.sourceVersion, exportedAt: value.exportedAt,
                    counts: value.counts, favoriteCount: value.favoriteCount, preferences: preferences,
                    normalizations: notes, exportEligibility: .personalBackup)
            } else {
                preview = value.preview
            }
        case .personal(let value):
            preview = .init(sourceVersion: .v4, exportedAt: value.exportedAt, counts: value.counts,
                favoriteCount: value.favoriteCount, preferences: preferences,
                normalizations: .init(), exportEligibility: .personalBackup)
        }
    }

    var requiresImportOnlyConfirmation: Bool {
        preview.requiresImportOnlyConfirmation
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

    private static let maxRetainedTerminalEntries = 64
    private var entries: [UUID: Entry] = [:]
    private var terminalOrder: [UUID] = []

    func register(plan: PreparedBackupImportPlan) {
        entries[plan.id] = Entry(databaseID: plan.databaseID, state: .ready)
    }

    private func transitionToTerminal(planID: UUID, state: InternalState) {
        guard var entry = entries[planID] else { return }
        let wasNonTerminal: Bool
        switch entry.state {
        case .ready, .inFlight:
            wasNonTerminal = true
        case .cancelled, .consumed, .superseded, .failed:
            wasNonTerminal = false
        }
        entry.state = state
        entries[planID] = entry
        if wasNonTerminal {
            terminalOrder.append(planID)
            if terminalOrder.count > Self.maxRetainedTerminalEntries {
                let overflow = terminalOrder.count - Self.maxRetainedTerminalEntries
                for evictedID in terminalOrder.prefix(overflow) {
                    entries.removeValue(forKey: evictedID)
                }
                terminalOrder.removeFirst(overflow)
            }
        }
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
        guard let entry = entries[planID] else {
            return .unknownPlan(planID)
        }
        guard entry.databaseID == databaseID else {
            return .wrongDatabase(expected: databaseID, actual: entry.databaseID)
        }
        switch entry.state {
        case .ready:
            transitionToTerminal(planID: planID, state: .cancelled)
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

    func releaseExecutionClaim(planID: UUID) {
        guard var entry = entries[planID] else { return }
        if case .inFlight = entry.state {
            entry.state = .ready
            entries[planID] = entry
        }
    }

    func markCommitted(planID: UUID, databaseID: UUID) {
        let affectedIDs = entries.compactMap { id, entry -> (UUID, Bool)? in
            guard entry.databaseID == databaseID else { return nil }
            if id == planID { return (id, true) }
            if case .ready = entry.state { return (id, false) }
            return nil
        }
        for (otherID, isCommittedPlan) in affectedIDs {
            transitionToTerminal(
                planID: otherID,
                state: isCommittedPlan ? .consumed : .superseded(by: planID)
            )
        }
    }

    func markCancelled(planID: UUID) {
        transitionToTerminal(planID: planID, state: .cancelled)
    }

    func markFailed(planID: UUID) {
        transitionToTerminal(planID: planID, state: .failed)
    }
}
