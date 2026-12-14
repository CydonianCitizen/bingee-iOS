import Darwin
import Foundation
import GRDB
import os

/// Outcome of checking persisted restore coordination state when opening or recovering a database.
enum RestoreRecoveryOutcome: Equatable, Sendable {
    case clean
    case recoveredAbandonedGeneration(to: Int64)
    case activeRestoreOwnerDetected
}

/// Committed result metadata returned by `AppDatabase.replaceDetailed`.
struct ReplaceExecutionSummary<Value: Sendable>: Sendable {
    let value: Value
    let generation: Int64
    let revision: Int64
    let wasCancelledAfterCommit: Bool
}

/// Explicit failure boundary reported by `AppDatabase.replaceDetailed`.
enum ReplaceExecutionFailure: Error, Sendable {
    case cancelledBeforeAdmission
    case cancelledAfterAdmissionRolledBack(invalidatedGeneration: Int64)
    case failedBeforeAdmission(any Error)
    case rolledBackAfterAdmission(error: any Error, invalidatedGeneration: Int64)
    case rolledBackExitCleanupFailed(originalError: any Error, cleanupError: any Error)
}

/// Internal deterministic fault-injection hooks for interruption and commit-boundary verification.
struct ReplaceFaultHooks: Sendable {
    let afterAdmission: (@Sendable () throws -> Void)?
    let beforeCommit: (@Sendable () throws -> Void)?
    let onExitCleanup: (@Sendable () throws -> Void)?

    init(
        afterAdmission: (@Sendable () throws -> Void)? = nil,
        beforeCommit: (@Sendable () throws -> Void)? = nil,
        onExitCleanup: (@Sendable () throws -> Void)? = nil
    ) {
        self.afterAdmission = afterAdmission
        self.beforeCommit = beforeCommit
        self.onExitCleanup = onExitCleanup
    }
}

/// Single app-private SQLite persistence root backed by GRDB.
struct AppDatabase: Sendable {
    let instanceID: UUID
    let lockFileURL: URL?
    let initialRecoveryOutcome: RestoreRecoveryOutcome

    private let writer: any DatabaseWriter
    private let restores = RestoreAdmission()

    private static let requiredMigrationIDs: Set<String> = [
        "v0_foundation_bootstrap",
        PortableSchema.migration,
        PortableSchema.integrityMigration,
        PortableSchema.releaseEventIndexMigration
    ]

    private init(writer: any DatabaseWriter, lockFileURL: URL?) throws {
        self.instanceID = UUID()
        self.writer = writer
        self.lockFileURL = lockFileURL

        let needsMigration = try writer.read { db -> Bool in
            guard try db.tableExists("grdb_migrations") else { return true }
            let applied = try Set(String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations"))
            return !applied.isSuperset(of: Self.requiredMigrationIDs)
        }
        if needsMigration {
            try Self.migrator.migrate(writer)
        }

        // Only advance a persisted odd generation when no legitimate active restore owner holds the OS lock.
        self.initialRecoveryOutcome = try Self.recoverAbandonedRestoreState(
            writer: writer,
            lockFileURL: lockFileURL
        )
    }

    static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return appSupportURL
            .appendingPathComponent("Bingee", isDirectory: true)
            .appendingPathComponent("bingee.sqlite", isDirectory: false)
    }

    static func restoreLockURL(for databaseURL: URL) -> URL {
        URL(fileURLWithPath: databaseURL.path + ".restore.lock")
    }

    static func makeDatabase(
        at databaseURL: URL,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        try fileManager.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let pool = try DatabasePool(path: databaseURL.path, configuration: makeConfiguration())
        return try AppDatabase(writer: pool, lockFileURL: restoreLockURL(for: databaseURL))
    }

    static func makeDatabase(
        inMemory: Bool = false,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        if inMemory {
            let queue = try DatabaseQueue(configuration: makeConfiguration())
            return try AppDatabase(writer: queue, lockFileURL: nil)
        }

        let databaseURL = try defaultDatabaseURL(fileManager: fileManager)
        return try makeDatabase(at: databaseURL, fileManager: fileManager)
    }

    func read<Value: Sendable>(
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        try await writer.read(fetch)
    }

    func observe<Value: Sendable>(
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) -> AsyncValueObservation<Value> {
        ValueObservation.tracking(fetch).values(in: writer)
    }

    func captureFence(checkLanguage: Bool = false, checkRevision: Bool = false) async throws -> WriteFence {
        var state = try await read(WriteState.fetch)
        if !state.generation.isMultiple(of: 2) {
            try await recoverForNewWork()
            state = try await read(WriteState.fetch)
            guard state.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
        }
        return WriteFence(
            generation: state.generation,
            language: checkLanguage ? state.language : nil,
            revision: checkRevision ? state.revision : nil
        )
    }

    private func recoverForNewWork() async throws {
        if try await recoverAbandonedRestoreIfNeeded() == .activeRestoreOwnerDetected {
            throw PersistenceError.restoreActive
        }
    }

    func coordinationState() async throws -> (generation: Int64, revision: Int64, language: PortablePreferences.Language) {
        try await read { db in
            let state = try WriteState.fetch(db)
            return (state.generation, state.revision, state.language)
        }
    }

    func isRestoreActive() async -> Bool {
        await restores.isActive
    }

    /// Safely checks for and recovers an abandoned odd restore generation without touching portable data.
    /// Leaves the odd generation untouched if another legitimate restore owner holds the ownership lock.
    func recoverAbandonedRestoreIfNeeded() async throws -> RestoreRecoveryOutcome {
        if await restores.isActive {
            return .activeRestoreOwnerDetected
        }
        return try Self.recoverAbandonedRestoreState(writer: writer, lockFileURL: lockFileURL)
    }

    func write<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        _ updates: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        // A private precondition failure can only originate before updates runs.
        // Recover outside the failed transaction and keep the original fence.
        do {
            return try await writeOnce(expecting: fence, updates)
        } catch WritePrecondition.oddGeneration {
            try await recoverForNewWork()
            do {
                return try await writeOnce(expecting: fence, updates)
            } catch WritePrecondition.oddGeneration {
                throw PersistenceError.restoreActive
            }
        }
    }

    private enum WritePrecondition: Error { case oddGeneration }

    private func writeOnce<Value: Sendable>(
        expecting fence: WriteFence?,
        _ updates: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        return try await writer.write { db in
            let state = try WriteState.fetch(db)
            guard state.generation.isMultiple(of: 2) else { throw WritePrecondition.oddGeneration }
            guard state.revision < Int64.max else { throw PersistenceError.generationExhausted }
            try state.check(fence)
            let value = try updates(db)
            try db.execute(sql: "UPDATE restore_state SET revision = revision + 1 WHERE singleton = 1")
            return value
        }
    }

    /// Runs a prepared replacement on the single writer. Admission is committed
    /// separately so even a failed replacement invalidates already-issued fences.
    func replace<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        _ updates: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        let outcome = await replaceDetailed(expecting: fence) { db, _ in
            try updates(db)
        }
        switch outcome {
        case .success(let summary):
            return summary.value
        case .failure(.cancelledBeforeAdmission), .failure(.cancelledAfterAdmissionRolledBack):
            throw CancellationError()
        case .failure(.failedBeforeAdmission(let error)):
            throw error
        case .failure(.rolledBackAfterAdmission(let error, _)):
            throw error
        case .failure(.rolledBackExitCleanupFailed(let originalError, _)):
            throw originalError
        }
    }

    /// Runs an atomic replacement with explicit admission, cancellation, ownership-lock, and commit-boundary tracking.
    func replaceDetailed<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        faultHooks: ReplaceFaultHooks? = nil,
        _ updates: @escaping @Sendable (Database, @escaping @Sendable () -> Bool) throws -> Value
    ) async -> Result<ReplaceExecutionSummary<Value>, ReplaceExecutionFailure> {
        if Task.isCancelled {
            return .failure(.cancelledBeforeAdmission)
        }
        do {
            try await restores.begin()
        } catch {
            return .failure(.failedBeforeAdmission(error))
        }
        if Task.isCancelled {
            await restores.end()
            return .failure(.cancelledBeforeAdmission)
        }

        let cancelState = OSAllocatedUnfairLock(initialState: false)
        let isCancelled: @Sendable () -> Bool = {
            cancelState.withLock { $0 }
        }
        let lockURL = lockFileURL

        let result: Result<ReplaceExecutionSummary<Value>, ReplaceExecutionFailure> =
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    // After submission the transaction and its generation cleanup run to completion.
                    writer.asyncWriteWithoutTransaction { db in
                        let execution = Self.performReplacementDetailed(
                            db,
                            lockFileURL: lockURL,
                            expecting: fence,
                            faultHooks: faultHooks,
                            isCancelled: isCancelled,
                            updates
                        )
                        continuation.resume(returning: execution)
                    }
                }
            } onCancel: {
                cancelState.withLock { $0 = true }
            }

        await restores.end()
        return result
    }

    private static func recoverAbandonedRestoreState(
        writer: any DatabaseWriter,
        lockFileURL: URL?
    ) throws -> RestoreRecoveryOutcome {
        let currentGeneration = try writer.read { db in
            try Int64.fetchOne(db, sql: "SELECT generation FROM restore_state WHERE singleton = 1")
        }
        guard let currentGeneration else { throw PersistenceError.invalidRecord }
        guard !currentGeneration.isMultiple(of: 2) else {
            return .clean
        }

        let lock: RestoreOwnershipLock?
        if let lockFileURL {
            guard let acquired = try RestoreOwnershipLock.tryAcquire(at: lockFileURL) else {
                // Another live instance or process owns this odd generation; do not disturb it.
                return .activeRestoreOwnerDetected
            }
            lock = acquired
        } else {
            lock = nil
        }
        defer { lock?.release() }

        return try writer.write { db in
            let latest = try Int64.fetchOne(db, sql: "SELECT generation FROM restore_state WHERE singleton = 1")
            guard let latest else { throw PersistenceError.invalidRecord }
            guard !latest.isMultiple(of: 2) else { return .clean }
            guard latest < Int64.max else { throw PersistenceError.generationExhausted }
            try db.execute(sql: """
                UPDATE restore_state SET generation = generation + 1
                WHERE singleton = 1 AND generation % 2 = 1
                """)
            return .recoveredAbandonedGeneration(to: latest + 1)
        }
    }

    private static func performReplacementDetailed<Value: Sendable>(
        _ db: Database,
        lockFileURL: URL?,
        expecting fence: WriteFence?,
        faultHooks: ReplaceFaultHooks?,
        isCancelled: @escaping @Sendable () -> Bool,
        _ updates: (Database, @escaping @Sendable () -> Bool) throws -> Value
    ) -> Result<ReplaceExecutionSummary<Value>, ReplaceExecutionFailure> {
        if isCancelled() {
            return .failure(.cancelledBeforeAdmission)
        }

        let lock: RestoreOwnershipLock?
        if let lockFileURL {
            do {
                guard let acquired = try RestoreOwnershipLock.tryAcquire(at: lockFileURL) else {
                    return .failure(.failedBeforeAdmission(PersistenceError.restoreActive))
                }
                lock = acquired
            } catch {
                return .failure(.failedBeforeAdmission(error))
            }
        } else {
            lock = nil
        }
        defer { lock?.release() }

        if isCancelled() {
            return .failure(.cancelledBeforeAdmission)
        }

        var previous: WriteState?
        do {
            try db.inTransaction(.immediate) {
                let state = try WriteState.fetch(db)
                let wasAbandonedOdd = !state.generation.isMultiple(of: 2)
                let requiredHeadroom: Int64 = wasAbandonedOdd ? 3 : 2
                guard state.generation <= Int64.max - requiredHeadroom, state.revision < Int64.max else {
                    throw PersistenceError.generationExhausted
                }
                if isCancelled() { throw CancellationError() }
                if wasAbandonedOdd {
                    // Ownership lock is already held; recover the abandoned odd generation and admit in one step.
                    previous = WriteState(
                        generation: state.generation + 1,
                        revision: state.revision,
                        language: state.language
                    )
                    try db.execute(sql: "UPDATE restore_state SET generation = generation + 2 WHERE singleton = 1")
                } else {
                    previous = state
                    try db.execute(sql: "UPDATE restore_state SET generation = generation + 1 WHERE singleton = 1")
                }
                return .commit
            }
        } catch is CancellationError {
            return .failure(.cancelledBeforeAdmission)
        } catch {
            return .failure(.failedBeforeAdmission(error))
        }
        guard let previous else {
            return .failure(.failedBeforeAdmission(PersistenceError.invalidRecord))
        }

        do {
            if isCancelled() {
                throw CancellationError()
            }
            if let afterAdmission = faultHooks?.afterAdmission {
                try afterAdmission()
            }

            var value: Value?
            let nextGeneration = previous.generation + 2
            let nextRevision = previous.revision + 1
            try db.inTransaction(.immediate) {
                if isCancelled() {
                    throw CancellationError()
                }
                try previous.check(fence)
                value = .some(try updates(db, isCancelled))
                if isCancelled() {
                    throw CancellationError()
                }
                if let beforeCommit = faultHooks?.beforeCommit {
                    try beforeCommit()
                }
                try db.execute(sql: """
                    UPDATE restore_state SET generation = generation + 1, revision = revision + 1
                    WHERE singleton = 1
                    """)
                // Final cooperative handoff to GRDB COMMIT. From here SQLite decides the outcome.
                if isCancelled() { throw CancellationError() }
                return .commit
            }
            guard case .some(let committed) = value else {
                throw PersistenceError.invalidRecord
            }
            return .success(ReplaceExecutionSummary(
                value: committed,
                generation: nextGeneration,
                revision: nextRevision,
                wasCancelledAfterCommit: isCancelled()
            ))
        } catch {
            // The replacement and its exit update rolled back together. No portable or cache row changes here.
            let invalidatedGeneration = previous.generation + 2
            do {
                if let onExitCleanup = faultHooks?.onExitCleanup {
                    try onExitCleanup()
                }
                try db.execute(sql: "UPDATE restore_state SET generation = generation + 1 WHERE singleton = 1")
            } catch let cleanupError {
                return .failure(.rolledBackExitCleanupFailed(originalError: error, cleanupError: cleanupError))
            }
            if error is CancellationError {
                return .failure(.cancelledAfterAdmissionRolledBack(invalidatedGeneration: invalidatedGeneration))
            }
            return .failure(.rolledBackAfterAdmission(error: error, invalidatedGeneration: invalidatedGeneration))
        }
    }

    func isForeignKeysEnabled() async throws -> Bool {
        let readEnabled = try await writer.read { db in
            try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false
        }
        let writeEnabled = try await writer.write { db in
            try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false
        }
        return readEnabled && writeEnabled
    }

    func sqliteVersion() async throws -> String {
        try await writer.read { db in
            try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown"
        }
    }

    func appliedMigrations() async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
        }
    }

    func tableExists(_ tableName: String) async throws -> Bool {
        try await writer.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?)",
                arguments: [tableName]
            ) ?? false
        }
    }

    func enforcesForeignKeyConstraints() async throws -> Bool {
        try await writer.write { db in
            var rejectedOrphanInsert = false
            try db.inSavepoint {
                try db.execute(sql: """
                    CREATE TEMP TABLE fk_smoke_parent (id INTEGER PRIMARY KEY);
                    CREATE TEMP TABLE fk_smoke_child (
                        id INTEGER PRIMARY KEY,
                        parent_id INTEGER NOT NULL REFERENCES fk_smoke_parent(id)
                    );
                    """)
                do {
                    try db.execute(sql: "INSERT INTO fk_smoke_child (id, parent_id) VALUES (1, 999)")
                } catch let error as DatabaseError
                    where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
                {
                    rejectedOrphanInsert = true
                }
                return .rollback
            }
            return rejectedOrphanInsert
        }
    }

    private static func makeConfiguration() -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        return configuration
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // shortcut: placeholder table for foundation kickoff; replaced by M1 portable schema in Increment 3
        migrator.registerMigration("v0_foundation_bootstrap") { db in
            try db.create(table: "foundation_media_items") { t in
                t.column("id", .text).primaryKey()
                t.column("kind_raw_value", .text).notNull()
                t.column("title", .text).notNull()
                t.column("release_year", .integer)
                t.column("status_raw_value", .text).notNull()
                t.column("personal_rating", .integer)
                t.column("updated_at_epoch_seconds", .double).notNull()
            }
        }
        migrator.registerMigration(PortableSchema.migration) { db in
            try db.execute(sql: PortableSchema.sql)
            try GRDBLibraryRepository.migrateFoundationRows(db)
        }
        migrator.registerMigration(PortableSchema.integrityMigration) { db in
            // Do not infer missing identities, runtime provenance or which imported value to discard.
            let inconsistent = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (
                    SELECT 1 FROM media m
                    WHERE NOT EXISTS (SELECT 1 FROM media_aliases a WHERE a.media_id = m.id)
                       OR (m.kind = 'SERIES' AND m.runtime_minutes IS NOT NULL) <>
                          EXISTS (SELECT 1 FROM retained_media r
                                  WHERE r.media_id = m.id AND r.reason = 'POSITIVE_SERIES_RUNTIME')
                    UNION ALL
                    SELECT media_id FROM retained_media GROUP BY media_id
                    HAVING min(source_version) <> max(source_version)
                )
                """)
            guard inconsistent == false else { throw PersistenceError.inconsistentMediaRequiresReview }
            try db.execute(sql: PortableSchema.integritySQL)
        }
        migrator.registerMigration(PortableSchema.releaseEventIndexMigration) { db in
            try db.execute(sql: PortableSchema.releaseEventIndexSQL)
        }
        return migrator
    }
}

struct WriteFence: Equatable, Sendable {
    let generation: Int64
    let language: PortablePreferences.Language?
    let revision: Int64?
}

enum PersistenceError: Error, Equatable {
    case inconsistentMediaRequiresReview
    case invalidRecord
    case unsupportedProvider
    case missingParent
    case restoreActive
    case staleGeneration
    case staleLanguage
    case staleRevision
    case generationExhausted
}

private struct WriteState {
    let generation: Int64
    let revision: Int64
    let language: PortablePreferences.Language

    static func fetch(_ db: Database) throws -> Self {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT generation, revision, language FROM restore_state
            JOIN portable_preferences USING (singleton) WHERE singleton = 1
            """),
            let language = PortablePreferences.Language(rawValue: row["language"])
        else { throw PersistenceError.invalidRecord }
        return Self(generation: row["generation"], revision: row["revision"], language: language)
    }

    func check(_ fence: WriteFence?) throws {
        guard let fence else { return }
        guard fence.generation == generation else { throw PersistenceError.staleGeneration }
        if let expectedLanguage = fence.language, expectedLanguage != language {
            throw PersistenceError.staleLanguage
        }
        if let expectedRevision = fence.revision, expectedRevision != revision {
            throw PersistenceError.staleRevision
        }
    }
}

private actor RestoreAdmission {
    private(set) var isActive = false

    func begin() throws {
        guard !isActive else { throw PersistenceError.restoreActive }
        isActive = true
    }

    func end() {
        isActive = false
    }
}

/// Kernel-managed per-open-file-description advisory lock (`O_EXLOCK | O_NONBLOCK`, backed by BSD `flock`)
/// coordinating restore ownership across multiple `AppDatabase` handles and process lifetimes.
/// Automatically released by Darwin when the owning process terminates abnormally (including `SIGKILL`).
private final class RestoreOwnershipLock {
    private var fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    deinit {
        release()
    }

    static func tryAcquire(at url: URL) throws -> RestoreOwnershipLock? {
        while true {
            let fd = Darwin.open(
                url.path,
                O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK,
                S_IRUSR | S_IWUSR
            )
            if fd >= 0 {
                return RestoreOwnershipLock(fd: fd)
            }
            let code = errno
            if code == EINTR {
                continue
            }
            if code == EWOULDBLOCK || code == EAGAIN {
                return nil
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    func release() {
        guard fd >= 0 else { return }
        _ = Darwin.close(fd)
        fd = -1
    }
}
