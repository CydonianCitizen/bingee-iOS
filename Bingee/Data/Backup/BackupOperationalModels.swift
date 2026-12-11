import Darwin
import Foundation
import GRDB

// MARK: - Clock & Post-Commit Integration Boundaries

/// Exact integer system clock avoiding `Foundation.Date` floating-point rounding.
enum BackupSystemClock {
    static func now() -> PortableInstant {
        var ts = timespec()
        if clock_gettime(CLOCK_REALTIME, &ts) == 0,
           let instant = PortableInstant(epochSeconds: Int64(ts.tv_sec), nanoseconds: Int32(ts.tv_nsec))
        {
            return instant
        }
        return PortableInstant(epochSeconds: 0, nanoseconds: 0)!
    }
}

/// Context delivered to post-commit side-effect handlers (e.g. future notification/widget reconciliation)
/// strictly after the SQLite replacement transaction has durably committed.
struct BackupPostCommitContext: Equatable, Sendable {
    let planID: UUID
    let sourceVersion: PortableStore.ImportVersion
    let exportedAt: PortableInstant
    let committedGeneration: Int64
    let committedRevision: Int64
    let counts: PortableStore.PortableRecordCounts
    let preferences: PortablePreferences
    let reconstructedReleaseEventCount: Int
    let isImportOnly: Bool
}

/// Non-transactional post-commit boundary for external adapters (notifications, widgets).
/// Failures here are reported distinctly from database commit and never trigger compensating rollbacks.
protocol BackupPostCommitHandling: Sendable {
    func handleCommittedRestore(_ context: BackupPostCommitContext) async throws
}

struct NoOpBackupPostCommitHandler: BackupPostCommitHandling {
    init() {}
    func handleCommittedRestore(_ context: BackupPostCommitContext) async throws {}
}

/// Non-sensitive summary of a post-commit side-effect error after durable SQLite commit.
struct BackupPostCommitFailure: Equatable, Sendable, CustomStringConvertible {
    let wasCancelled: Bool
    let errorType: String
    let detail: String

    init(error: any Error) {
        self.wasCancelled = error is CancellationError
        self.errorType = String(describing: type(of: error))
        self.detail = String(describing: error)
    }

    var description: String {
        wasCancelled
            ? "Post-commit side effect cancelled (\(errorType)): \(detail)"
            : "Post-commit side effect failed (\(errorType)): \(detail)"
    }
}

// MARK: - Immutable Prepared Import Plan & Explicit Confirmation

/// Lifecycle state tracked for a prepared import plan inside `BackupRestoreService`.
enum PreparedImportPlanStatus: Equatable, Sendable {
    case ready
    case cancelled
    case consumed
    case superseded(by: UUID)
    case failed
}

/// Sealed immutable import plan created from a single bounded read, strict parse, and semantic validation.
/// Never retains an external file URL or byte stream; carries the originating database identity and write fence.
struct PreparedBackupImportPlan: Equatable, Sendable {
    let id: UUID
    let databaseID: UUID
    let capturedFence: WriteFence
    let preview: BackupImportPreview

    /// Sealed validated snapshot retained solely for the operational restore service.
    let snapshot: ValidatedBackupSnapshot

    init(
        id: UUID = UUID(),
        databaseID: UUID,
        capturedFence: WriteFence,
        snapshot: ValidatedBackupSnapshot
    ) {
        self.id = id
        self.databaseID = databaseID
        self.capturedFence = capturedFence
        self.preview = snapshot.preview
        self.snapshot = snapshot
    }

    var requiresImportOnlyConfirmation: Bool {
        preview.requiresImportOnlyConfirmation
    }
}

/// Explicit, plan-bound replacement confirmation token.
/// Prevents accidental restore via a generic Boolean or unvalidated DTO and requires separate explicit
/// acknowledgement of exact D-02 Option A blocking reasons when restoring an import-only backup.
struct BackupRestoreConfirmation: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case replaceAllPortableData
    }

    struct ImportOnlyAcknowledgment: Equatable, Sendable {
        let blockingReasons: [BackupExportBlockingReason]
    }

    let planID: UUID
    let scope: Scope
    let expectedSourceVersion: PortableStore.ImportVersion
    let expectedExportedAt: PortableInstant
    let expectedCounts: PortableStore.PortableRecordCounts
    let importOnlyAcknowledgment: ImportOnlyAcknowledgment?

    private init(
        plan: PreparedBackupImportPlan,
        importOnlyAcknowledgment: ImportOnlyAcknowledgment?
    ) {
        self.planID = plan.id
        self.scope = .replaceAllPortableData
        self.expectedSourceVersion = plan.preview.sourceVersion
        self.expectedExportedAt = plan.preview.exportedAt
        self.expectedCounts = plan.preview.counts
        self.importOnlyAcknowledgment = importOnlyAcknowledgment
    }

    /// Confirms full portable replacement for a lossless (exportable) prepared plan.
    /// Rejected if applied to an import-only plan lacking explicit import-only acknowledgement.
    static func confirmReplaceAllPortableData(for plan: PreparedBackupImportPlan) -> BackupRestoreConfirmation {
        BackupRestoreConfirmation(plan: plan, importOnlyAcknowledgment: nil)
    }

    /// Confirms full portable replacement and separately acknowledges the exact D-02 Option A
    /// import-only blocking reasons shown in the plan preview.
    static func confirmReplaceAllPortableDataAllowingImportOnly(
        for plan: PreparedBackupImportPlan,
        acknowledgingReasons blockingReasons: [BackupExportBlockingReason]
    ) -> BackupRestoreConfirmation {
        BackupRestoreConfirmation(
            plan: plan,
            importOnlyAcknowledgment: ImportOnlyAcknowledgment(blockingReasons: blockingReasons)
        )
    }
}

// MARK: - Operational Restore Outcomes & Failures

/// Durable commit summary produced only after SQLite commits the atomic replacement transaction.
struct BackupRestoreCommitSummary: Equatable, Sendable {
    let planID: UUID
    let sourceVersion: PortableStore.ImportVersion
    let exportedAt: PortableInstant
    let committedGeneration: Int64
    let committedRevision: Int64
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let retainedRowCount: Int
    let reconstructedReleaseEventCount: Int
    let preferences: PortablePreferences
    let exportEligibility: BackupExportEligibility
    let wasCancelledAfterCommit: Bool
}

/// Complete, unambiguous outcome of applying a confirmed restore plan.
/// Once SQLite commits, the outcome is always `.committed` or `.committedWithPostCommitFailure`—never rollback.
enum BackupRestoreOutcome: Equatable, Sendable {
    case committed(BackupRestoreCommitSummary)
    case committedWithPostCommitFailure(BackupRestoreCommitSummary, BackupPostCommitFailure)
    case cancelledBeforeAdmission
    case cancelledAfterAdmissionRolledBack(invalidatedGeneration: Int64)

    var didCommitDatabaseChanges: Bool {
        switch self {
        case .committed, .committedWithPostCommitFailure:
            return true
        case .cancelledBeforeAdmission, .cancelledAfterAdmissionRolledBack:
            return false
        }
    }

    var commitSummary: BackupRestoreCommitSummary? {
        switch self {
        case .committed(let summary), .committedWithPostCommitFailure(let summary, _):
            return summary
        case .cancelledBeforeAdmission, .cancelledAfterAdmissionRolledBack:
            return nil
        }
    }
}

/// Specific reason a prepared import plan can no longer be applied.
enum BackupRestoreStalenessReason: Equatable, Sendable {
    case generationChanged(expected: Int64)
    case databaseMutated(expectedRevision: Int64?)
    case languageChanged(expectedLanguage: PortablePreferences.Language?)
    case supersededByRestore(planID: UUID)
}

/// Specific confirmation mismatch preventing restore execution before any database mutation.
enum BackupRestoreConfirmationFailure: Equatable, Sendable {
    case planMismatch(expectedPlanID: UUID, confirmationPlanID: UUID)
    case previewSnapshotMismatch
    case importOnlyAcknowledgmentRequired([BackupExportBlockingReason])
    case importOnlyAcknowledgmentMismatch(
        expected: [BackupExportBlockingReason],
        acknowledged: [BackupExportBlockingReason]
    )
}

/// Typed non-sensitive storage error classification for pre-commit and rollback failures.
struct BackupStorageErrorDetail: Equatable, Sendable, CustomStringConvertible {
    let isSQLiteConstraintError: Bool
    let sqliteResultCode: Int32?
    let sqliteExtendedResultCode: Int32?
    let errorType: String
    let message: String

    init(error: any Error) {
        if let dbError = error as? DatabaseError {
            self.isSQLiteConstraintError = dbError.resultCode == .SQLITE_CONSTRAINT
            self.sqliteResultCode = dbError.resultCode.rawValue
            self.sqliteExtendedResultCode = dbError.extendedResultCode.rawValue
            self.errorType = "DatabaseError"
            self.message = dbError.message ?? dbError.description
        } else {
            self.isSQLiteConstraintError = false
            self.sqliteResultCode = nil
            self.sqliteExtendedResultCode = nil
            self.errorType = String(describing: type(of: error))
            self.message = String(describing: error)
        }
    }

    var description: String {
        if let code = sqliteExtendedResultCode {
            return "\(errorType)(SQLite \(code)): \(message)"
        }
        return "\(errorType): \(message)"
    }
}

/// Typed operational restore failure distinguishing input rejection, stale/invalid plans,
/// admission contention, pre-commit storage errors, and mid-transaction rollbacks.
enum BackupRestoreFailure: Error, Equatable, Sendable {
    case inputRejected(BackupFailure)
    case restoreAlreadyInProgress
    case wrongDatabase(expected: UUID, actual: UUID)
    case unknownPlan(UUID)
    case planCancelled(UUID)
    case planAlreadyConsumed(UUID)
    case planFailedPreviously(UUID)
    case confirmationInvalid(BackupRestoreConfirmationFailure)
    case stalePlan(BackupRestoreStalenessReason)
    case storageFailureBeforeCommit(BackupStorageErrorDetail)
    case transactionRolledBack(
        error: BackupStorageErrorDetail,
        invalidatedGeneration: Int64
    )
    case transactionRolledBackExitCleanupFailed(
        originalError: BackupStorageErrorDetail,
        cleanupError: BackupStorageErrorDetail
    )
}

// MARK: - Operational Export Results & Failures

/// Result of a consistent live GRDB snapshot export encoded to canonical compact UTF-8 v3 JSON.
struct BackupExportResult: Equatable, Sendable {
    let data: Data
    let exportedAt: PortableInstant
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let preferences: PortablePreferences
    let snapshotGeneration: Int64
    let snapshotRevision: Int64
}

/// Result of atomically publishing a canonical v3 backup to a destination file URL.
struct BackupFileExportResult: Equatable, Sendable {
    let destinationURL: URL
    let byteCount: Int
    let exportedAt: PortableInstant
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let snapshotGeneration: Int64
    let snapshotRevision: Int64
}

/// Typed operational live-export error separating D-02 blocking, graph integrity, cancellation,
/// database read errors, and file publication errors.
enum BackupOperationalExportError: Error, Equatable, Sendable {
    case cancelled
    case blocked(BackupExportEligibility)
    case invalidGraph(BackupFailure)
    case databaseReadFailed(BackupStorageErrorDetail)
    case invalidDestinationURL(String)
    case filePublicationFailed(BackupStorageErrorDetail)
}

// MARK: - Internal Deterministic Fault-Injection Seam (Test-Only, Unused in Production)

enum RestoreFaultStage: Hashable, Sendable {
    case afterAdmission
    case duringPortableCleanup
    case afterMediaInsertion
    case afterAliasInsertion
    case afterGenreInsertion
    case duringSeasonAndEpisodeInsertion
    case duringPersonalFactInsertion
    case duringPreferenceReplacement
    case duringRetentionInsertion
    case duringReleaseEventReconstruction
    case beforeCommit
    case duringExitCleanup
    case duringPostCommitSideEffects
}

/// Internal-only deterministic fault-injection hook for verifying atomicity and recovery at every stage.
/// Production callers pass `nil`, incurring zero overhead and zero test behavior in production paths.
struct RestoreFaultInjector: Sendable {
    let handler: @Sendable (RestoreFaultStage, Database?) throws -> Void

    init(_ handler: @escaping @Sendable (RestoreFaultStage, Database?) throws -> Void) {
        self.handler = handler
    }

    func trigger(_ stage: RestoreFaultStage, db: Database? = nil) throws {
        try handler(stage, db)
    }
}

enum ExportFileFaultStage: Hashable, Sendable {
    case afterTempWriteBeforePublish
}

struct ExportFileFaultInjector: Sendable {
    let handler: @Sendable (ExportFileFaultStage, URL) throws -> Void

    init(_ handler: @escaping @Sendable (ExportFileFaultStage, URL) throws -> Void) {
        self.handler = handler
    }

    func trigger(_ stage: ExportFileFaultStage, tempURL: URL) throws {
        try handler(stage, tempURL)
    }
}
