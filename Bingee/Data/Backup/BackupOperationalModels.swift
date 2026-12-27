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
    let sourceVersion: Int64
    let exportedAt: PortableInstant
    let committedGeneration: Int64
    let committedRevision: Int64
    let counts: PortableStore.PortableRecordCounts
    let preferences: PortablePreferences
    let reconstructedReleaseEventCount: Int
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

/// Explicit, plan-bound replacement confirmation token.
struct BackupRestoreConfirmation: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case replaceAllPortableData
    }

    let planID: UUID
    let scope: Scope
    let expectedSourceVersion: Int64
    let expectedExportedAt: PortableInstant
    let expectedCounts: PortableStore.PortableRecordCounts
    private init(plan: PreparedBackupImportPlan) {
        self.planID = plan.id
        self.scope = .replaceAllPortableData
        self.expectedSourceVersion = plan.preview.sourceVersion
        self.expectedExportedAt = plan.preview.exportedAt
        self.expectedCounts = plan.preview.counts
    }

    static func confirmReplaceAllPortableData(for plan: PreparedBackupImportPlan) -> BackupRestoreConfirmation {
        BackupRestoreConfirmation(plan: plan)
    }
}

// MARK: - Operational Restore Outcomes & Failures

/// Durable commit summary produced only after SQLite commits the atomic replacement transaction.
struct BackupRestoreCommitSummary: Equatable, Sendable {
    let planID: UUID
    let sourceVersion: Int64
    let exportedAt: PortableInstant
    let committedGeneration: Int64
    let committedRevision: Int64
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let contents: BackupContentsSummary
    let retainedRowCount: Int
    let reconstructedReleaseEventCount: Int
    let preferences: PortablePreferences
    /// Cancellation observed after a successful commit. The request may have raced COMMIT.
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
    case inputRejected(BackupV4Error)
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

// MARK: - Internal Deterministic Fault-Injection Seam (Test-Only, Unused in Production)

enum RestoreFaultStage: Hashable, Sendable {
    case afterAdmission
    case duringPortableCleanup
    case afterMediaInsertion
    case afterAliasInsertion
    case duringSeasonAndEpisodeInsertion
    case duringPersonalFactInsertion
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

    let onEncoding: (@Sendable () -> Void)?
    let onPublished: (@Sendable () -> Void)?

    init(
        onEncoding: (@Sendable () -> Void)? = nil,
        onPublished: (@Sendable () -> Void)? = nil,
        _ handler: @escaping @Sendable (ExportFileFaultStage, URL) throws -> Void
    ) {
        self.onEncoding = onEncoding
        self.onPublished = onPublished
        self.handler = handler
    }

    func trigger(_ stage: ExportFileFaultStage, tempURL: URL) throws {
        try handler(stage, tempURL)
    }
}
