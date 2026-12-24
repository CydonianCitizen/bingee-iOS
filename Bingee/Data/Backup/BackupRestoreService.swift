import Foundation
import GRDB

/// Operational headless backup restore service connecting the strict backup codec and validator
/// to atomic GRDB persistence, generation/revision fencing, and explicit replacement confirmation.
/// Independent of SwiftUI, network access, credentials, and document pickers.
struct BackupRestoreService: Sendable {
    private let database: AppDatabase
    private let postCommitHandler: any BackupPostCommitHandling
    private let invalidateProjection: (@Sendable () throws -> Void)?
    let maxEncodedBytes: Int
    private let ledger = ImportPlanLedger()
    private let faultInjector: RestoreFaultInjector?

    init(
        database: AppDatabase,
        postCommitHandler: any BackupPostCommitHandling = NoOpBackupPostCommitHandler(),
        maxEncodedBytes: Int = BackupV4Limits.maxBackupBytes,
        invalidateProjection: (@Sendable () throws -> Void)? = nil,
        faultInjector: RestoreFaultInjector? = nil
    ) {
        self.database = database
        self.postCommitHandler = postCommitHandler
        self.maxEncodedBytes = min(maxEncodedBytes, BackupV4Limits.maxBackupBytes)
        self.invalidateProjection = invalidateProjection
        self.faultInjector = faultInjector
    }

    // MARK: - Plan Preparation (Single Read, Strict Parse & Semantic Validation)

    func prepareImport(from fileURL: URL, chunkSize: Int = 65_536) async throws -> PreparedBackupImportPlan {
        do {
            let data = try await BackupInputReader.acquireAsync(fileURL: fileURL, maxBytes: maxEncodedBytes, chunkSize: chunkSize)
            return try await prepareImport(data: data)
        } catch let failure as BackupV4Error {
            throw BackupRestoreFailure.inputRejected(failure)
        }
    }

    func prepareImport<Source: BackupByteSource>(from source: inout Source, chunkSize: Int = 65_536) async throws -> PreparedBackupImportPlan {
        do {
            let data = try BackupInputReader.acquire(from: &source, maxBytes: maxEncodedBytes,
                                                     chunkSize: chunkSize, isCancelled: { Task.isCancelled })
            return try await prepareImport(data: data)
        } catch let failure as BackupV4Error {
            throw BackupRestoreFailure.inputRejected(failure)
        }
    }

    func prepareImport(data: Data) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()
        guard data.count <= maxEncodedBytes else {
            throw BackupRestoreFailure.inputRejected(.sizeLimitExceeded(actual: data.count, limit: maxEncodedBytes))
        }
        let document: BackupV4Document
        do {
            document = try BackupV4Decoder.decode(data: data)
        } catch let failure as BackupV4Error {
            throw BackupRestoreFailure.inputRejected(failure)
        }
        try Task.checkCancellation()
        let fence: WriteFence
        do {
            fence = try await database.captureFence(checkLanguage: true, checkRevision: true)
        } catch PersistenceError.restoreActive {
            throw BackupRestoreFailure.restoreAlreadyInProgress
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BackupRestoreFailure.storageFailureBeforeCommit(BackupStorageErrorDetail(error: error))
        }
        let preferences = try await database.read { try PortableStore.preferences($0) }
        let plan = PreparedBackupImportPlan(databaseID: database.instanceID, capturedFence: fence,
                                           document: document, preferences: preferences)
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
            try plan.document.replace(in: db, preview: snapshot, isCancelled: isCancelled, injector: injector)
            if !isCancelled() { try invalidateProjection?() }
            return (0, 0)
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
                reconstructedReleaseEventCount: committed.value.releaseEventCount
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

    }
}

struct BackupImportPreview: Equatable, Sendable {
    let sourceVersion: Int64
    let exportedAt: PortableInstant
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let preferences: PortablePreferences
}

/// Sealed immutable import plan created from a single bounded read, strict parse, and semantic validation.
/// Never retains an external file URL or byte stream; carries the originating database identity and write fence.
struct PreparedBackupImportPlan: Equatable, Sendable {
    let id: UUID
    let databaseID: UUID
    let capturedFence: WriteFence
    fileprivate let document: BackupV4Document
    let preview: BackupImportPreview

    fileprivate init(databaseID: UUID, capturedFence: WriteFence, document: BackupV4Document, preferences: PortablePreferences) {
        id = UUID()
        self.databaseID = databaseID
        self.capturedFence = capturedFence
        self.document = document
        preview = .init(sourceVersion: BackupV4Document.schemaVersion, exportedAt: document.exportedAt, counts: document.counts,
                        favoriteCount: document.favoriteCount, preferences: preferences)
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
