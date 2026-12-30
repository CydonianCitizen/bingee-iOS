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

/// Committed write result and post-commit coordination coordinates returned by `AppDatabase.writeConditionalDetailed`.
struct CommittedWrite<Value: Sendable>: Sendable {
    let value: Value
    let didMutate: Bool
    let generation: Int64
    let revision: Int64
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

    private init(writer: any DatabaseWriter, lockFileURL: URL?) throws {
        self.instanceID = UUID()
        self.writer = writer
        self.lockFileURL = lockFileURL

        let incompatibleMigrations = try writer.read(Self.incompatibleMigrations)
        if !incompatibleMigrations.isEmpty {
            throw PersistenceError.incompatibleDatabaseSchema(existingMigrations: incompatibleMigrations)
        }

        let needsMigration = try writer.read { db in
            try !Self.migrator.hasCompletedMigrations(db)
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

    @concurrent
    static func openForLaunch(_ open: @Sendable () throws -> AppDatabase) async throws -> AppDatabase {
        try Task.checkCancellation()
        return try open()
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

    /// Called only after explicit user confirmation. Rename the entire directory
    /// on the same volume so the previous SQLite file and its WAL stay together.
    @concurrent
    static func archiveIncompatibleDatabase(at url: URL) async throws -> URL {
        guard url.lastPathComponent == "bingee.sqlite",
              let lock = try RestoreOwnershipLock.tryAcquire(at: restoreLockURL(for: url))
        else { throw PersistenceError.restoreActive }
        defer { lock.release() }
        var config = Configuration()
        config.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: config)
        let incompatible = try await !queue.read(Self.incompatibleMigrations).isEmpty
        try queue.close()
        guard incompatible else { throw PersistenceError.invalidRecord }
        let directory = url.deletingLastPathComponent()
        let archive = directory.deletingLastPathComponent().appendingPathComponent("Bingee-archive-\(UUID())")
        try FileManager.default.moveItem(at: directory, to: archive)
        return archive
    }

    static func makeDatabase(
        at databaseURL: URL,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        let databaseDirectory = databaseURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: databaseDirectory,
            withIntermediateDirectories: true
        )
        var directoryURL = databaseDirectory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        if databaseURL.lastPathComponent == "bingee.sqlite" {
            try directoryURL.setResourceValues(resourceValues)
        }
        let pool = try DatabasePool(path: databaseURL.path, configuration: makeConfiguration())
        do {
            return try AppDatabase(writer: pool, lockFileURL: restoreLockURL(for: databaseURL))
        } catch {
            try? pool.close()
            throw error
        }
    }

    static func makeDatabase(
        inMemory: Bool = false,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        if inMemory {
            let queue = try DatabaseQueue(configuration: makeConfiguration())
            do {
                return try AppDatabase(writer: queue, lockFileURL: nil)
            } catch {
                try? queue.close()
                throw error
            }
        }

        let databaseURL = try defaultDatabaseURL(fileManager: fileManager)
        return try makeDatabase(at: databaseURL, fileManager: fileManager)
    }

    /// Synchronously drains in-flight database operations and closes all underlying SQLite connections.
    func close() throws {
        try writer.close()
    }

    func read<Value: Sendable>(
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        try await writer.read(fetch)
    }

    // Serialize the short publication boundary with replacement without modifying SQLite.
    func publishProjection(_ publish: @Sendable (Database) throws -> Bool) async throws -> Bool {
        try await writer.writeWithoutTransaction(publish)
    }

    func observe<Value: Sendable>(
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) -> AsyncValueObservation<Value> {
        ValueObservation.tracking(fetch).values(in: writer)
    }

    func observeDistinct<Value: Equatable & Sendable>(
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) -> AsyncValueObservation<Value> {
        ValueObservation.tracking(fetch).removeDuplicates().values(in: writer)
    }

    /// Observes a coherent database snapshot and deterministically re-evaluates on `refreshHub.notify()`
    /// (for example on local civil-day rollover or timezone changes with zero DB mutations).
    /// A metadata import commits once per response, so its commits are followed at a bounded rate.
    func observeRefreshable<Value: Equatable & Sendable>(
        refreshHub: ProjectionRefreshHub,
        shouldEmit: @escaping @Sendable (_ candidate: Value, _ previous: Value?) -> Bool = { $0 != $1 },
        _ fetch: @escaping @Sendable (Database) throws -> Value
    ) -> RefreshableObservation<Value> {
        let writer = self.writer
        return RefreshableObservation { onError, onChange in
            let state = OSAllocatedUnfairLock<Value?>(initialState: nil)
            let deliveryQueue = DispatchQueue(label: "com.cydoniancitizen.bingee.projection-observation")

            let deliver: @Sendable (Value) -> Void = { candidate in
                let accepted = state.withLock { previous -> Bool in
                    guard shouldEmit(candidate, previous) else { return false }
                    previous = candidate
                    return true
                }
                if accepted {
                    onChange(candidate)
                }
            }

            let pacing = ImportPacing()
            let reevaluate: @Sendable () -> Void = {
                writer.asyncRead { dbResult in
                    let fetched: Result<Value, any Error>
                    switch dbResult {
                    case .success(let db):
                        do {
                            _ = try pacing.admits(db, always: true)
                            fetched = .success(try fetch(db))
                        } catch {
                            fetched = .failure(error)
                        }
                    case .failure(let error):
                        fetched = .failure(error)
                    }
                    deliveryQueue.async {
                        switch fetched {
                        case .success(let value):
                            deliver(value)
                        case .failure(let error):
                            onError(error)
                        }
                    }
                }
            }

            // The region must be explicit: a deferred evaluation reads too little to record it.
            let dbCancellable = ValueObservation.tracking(region: ImportPacing.region) { db -> Value? in
                guard try pacing.admits(db) else { return nil }
                return try fetch(db)
            }.start(
                in: writer,
                scheduling: .async(onQueue: deliveryQueue),
                onError: onError,
                onChange: { value in
                    if let value {
                        deliver(value)
                    } else {
                        pacing.schedule(on: deliveryQueue, reevaluate)
                    }
                }
            )

            return RefreshableObservationCancelHandle(
                dbCancellable: dbCancellable,
                refreshHub: refreshHub,
                refreshToken: refreshHub.register(reevaluate),
                pacing: pacing
            )
        }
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
        try await write(expecting: fence, onEnqueued: nil, updates)
    }

    func write<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        onEnqueued: (@Sendable () -> Void)?,
        _ updates: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        try await writeConditional(expecting: fence, onEnqueued: onEnqueued) { db in
            (try updates(db), true)
        }
    }

    /// Runs a fenced write transaction and advances `restore_state.revision` only when `didMutate` is true.
    func writeConditional<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        onEnqueued: (@Sendable () -> Void)? = nil,
        _ updates: @escaping @Sendable (Database) throws -> (value: Value, didMutate: Bool)
    ) async throws -> Value {
        try await writeConditionalDetailed(expecting: fence, onEnqueued: onEnqueued, updates).value
    }

    /// Runs a fenced write transaction, advances `restore_state.revision` only when `didMutate` is true,
    /// and returns the exact post-commit `(generation, revision)` alongside the result.
    func writeConditionalDetailed<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        onEnqueued: (@Sendable () -> Void)? = nil,
        _ updates: @escaping @Sendable (Database) throws -> (value: Value, didMutate: Bool)
    ) async throws -> CommittedWrite<Value> {
        // A private precondition failure can only originate before updates runs.
        // Recover outside the failed transaction and keep the original fence.
        do {
            return try await writeOnce(expecting: fence, onEnqueued: onEnqueued, updates)
        } catch WritePrecondition.oddGeneration {
            try await recoverForNewWork()
            do {
                return try await writeOnce(expecting: fence, onEnqueued: nil, updates)
            } catch WritePrecondition.oddGeneration {
                throw PersistenceError.restoreActive
            }
        }
    }

    private enum WritePrecondition: Error { case oddGeneration }

    private func writeOnce<Value: Sendable>(
        expecting fence: WriteFence?,
        onEnqueued: (@Sendable () -> Void)?,
        _ updates: @escaping @Sendable (Database) throws -> (value: Value, didMutate: Bool)
    ) async throws -> CommittedWrite<Value> {
        let transaction: @Sendable (Database) throws -> CommittedWrite<Value> = { db in
            let state = try WriteState.fetch(db)
            guard state.generation.isMultiple(of: 2) else { throw WritePrecondition.oddGeneration }
            guard state.revision < Int64.max else { throw PersistenceError.generationExhausted }
            try state.check(fence)
            let outcome = try updates(db)
            let committedRevision: Int64
            if outcome.didMutate {
                try db.execute(sql: "UPDATE restore_state SET revision = revision + 1 WHERE singleton = 1")
                committedRevision = state.revision + 1
            } else {
                committedRevision = state.revision
            }
            return CommittedWrite(
                value: outcome.value,
                didMutate: outcome.didMutate,
                generation: state.generation,
                revision: committedRevision
            )
        }
        guard let onEnqueued else {
            return try await writer.write(transaction)
        }
        return try await withCheckedThrowingContinuation { continuation in
            writer.asyncWrite(transaction, completion: { _, result in
                continuation.resume(with: result)
            })
            onEnqueued()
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

    private static func makeConfiguration() -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.prepareDatabase { db in
            db.add(function: HistoryQuery.dayFunction())
            db.add(function: ReleaseNotificationChange.titleFoldFunction())
            db.add(function: DatabaseFunction("widget_title", argumentCount: 1, pure: true) { values in
                guard let data = Data.fromDatabaseValue(values[0]), let title = String(data: data, encoding: .utf8)
                else { throw PersistenceError.invalidRecord }
                return title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            })
        }
        return configuration
    }

    private static func incompatibleMigrations(_ db: Database) throws -> [String] {
        guard try db.tableExists("grdb_migrations") else {
            let existing = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%')
                """)
            return existing == true ? ["unversioned"] : []
        }
        let applied = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
        let identifiers = Set(applied)
        if identifiers == PortableSchema.legacyMigrations
            || (!applied.isEmpty && PortableSchema.migrations.starts(with: applied)) {
            return []
        }
        if identifiers.isEmpty {
            let populated = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type='table'
                    AND name NOT IN ('grdb_migrations', 'sqlite_sequence') AND name NOT LIKE 'sqlite_%')
                """)
            return populated == true ? ["unversioned"] : []
        }
        return applied
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration(PortableSchema.migration, merging: PortableSchema.legacyMigrations) { db, applied in
            if applied.isEmpty {
                try db.execute(sql: PortableSchema.sql)
            } else if applied == PortableSchema.legacyMigrations {
                try PortableSchema.upgradeLegacyDatabase(db)
            } else {
                throw PersistenceError.incompatibleDatabaseSchema(existingMigrations: applied.sorted())
            }
        }
        migrator.registerMigration(PortableSchema.listsMigration) { db in
            try db.execute(sql: PortableSchema.listsSQL)
            try PortableSchema.validateLists(db)
            guard try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty,
                  try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok" else {
                throw PersistenceError.invalidRecord
            }
        }
        migrator.registerMigration(PortableSchema.listRecencyMigration) { db in
            // Pre-existing and restored lists share rank zero, with manual position breaking ties.
            try db.execute(sql: """
                ALTER TABLE custom_lists ADD COLUMN updated_revision INTEGER NOT NULL DEFAULT 0
                    CHECK (updated_revision >= 0)
                """)
        }
        migrator.registerMigration(PortableSchema.withdrawalMigration) { db in
            // A high episode number alone is never evidence of withdrawal.
            try db.execute(sql: """
                ALTER TABLE episodes ADD COLUMN is_withdrawn INTEGER NOT NULL DEFAULT 0
                    CHECK (is_withdrawn IN (0, 1));
                CREATE TRIGGER remove_withdrawn_episode AFTER DELETE ON episode_viewing BEGIN
                    DELETE FROM episodes WHERE id=OLD.episode_id AND is_withdrawn=1;
                END;
                DELETE FROM season_cache_state;
                """)
        }
        migrator.registerMigration(PortableSchema.completionOriginMigration) { db in
            try db.execute(sql: PortableSchema.completionOriginSQL)
        }
        migrator.registerMigration(PortableSchema.movieReleaseMigration) { db in
            try db.execute(sql: PortableSchema.movieReleaseSQL)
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
    case incompatibleDatabaseSchema(existingMigrations: [String])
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

/// Deterministic, timer-free invalidation hub allowing callers to re-evaluate time-dependent projections
/// (e.g. civil-day rollover or timezone changes) without any database mutation or OS background service.
final class ProjectionRefreshHub: Sendable {
    private let listeners = OSAllocatedUnfairLock<[UUID: @Sendable () -> Void]>(initialState: [:])

    init() {}

    func register(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        listeners.withLock { $0[id] = handler }
        return id
    }

    func unregister(_ id: UUID) {
        _ = listeners.withLock { $0.removeValue(forKey: id) }
    }

    func notify() {
        let current = listeners.withLock { Array($0.values) }
        for handler in current {
            handler()
        }
    }
}

/// Decides when a projection follows a commit. Only consecutive commits of a calendar job are spaced out:
/// any other write leaves `last_revision` behind `revision` and is evaluated at once.
private final class ImportPacing: Sendable {
    static let interval: Duration = .seconds(1)

    /// Every table except the notification ledger, which no projection reads and which changes after each commit.
    static let region = AnyDatabaseRegionConvertible { db in
        try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master
            WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'release_notification_%'
            """).reduce(into: DatabaseRegion()) { try $0.formUnion(Table($1).databaseRegion(db)) }
    }

    private struct State {
        var evaluated: ContinuousClock.Instant?
        var generation: Int64?
        var isScheduled = false
        var isCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func admits(_ db: Database, always: Bool = false) throws -> Bool {
        let row = try Row.fetchOne(db, sql: """
            SELECT r.generation, c.last_revision IS r.revision AS imported
            FROM restore_state r LEFT JOIN calendar_refresh c ON 1
            """)
        let generation: Int64? = row?["generation"]
        let imported: Bool = row?["imported"] ?? false
        return state.withLock { state in
            let now = ContinuousClock.now
            if !always, imported, generation == state.generation,
               let evaluated = state.evaluated, now - evaluated < Self.interval { return false }
            state.evaluated = now
            state.generation = generation
            return true
        }
    }

    /// One trailing evaluation covers every commit deferred before it runs.
    func schedule(on queue: DispatchQueue, _ evaluate: @escaping @Sendable () -> Void) {
        let isFirst = state.withLock { state in
            defer { state.isScheduled = true }
            return !state.isScheduled && !state.isCancelled
        }
        guard isFirst else { return }
        queue.asyncAfter(deadline: .now() + .seconds(Int(Self.interval.components.seconds))) { [self] in
            let isActive = state.withLock { state in
                state.isScheduled = false
                return !state.isCancelled
            }
            if isActive { evaluate() }
        }
    }

    func cancel() {
        state.withLock { $0.isCancelled = true }
    }
}

private final class RefreshableObservationCancelHandle: Sendable {
    private struct State {
        var dbCancellable: AnyDatabaseCancellable?
        var refreshToken: UUID?
    }

    private let refreshHub: ProjectionRefreshHub
    private let pacing: ImportPacing
    private let state: OSAllocatedUnfairLock<State>

    init(
        dbCancellable: AnyDatabaseCancellable,
        refreshHub: ProjectionRefreshHub,
        refreshToken: UUID,
        pacing: ImportPacing
    ) {
        self.refreshHub = refreshHub
        self.pacing = pacing
        self.state = OSAllocatedUnfairLock(initialState: State(
            dbCancellable: dbCancellable,
            refreshToken: refreshToken
        ))
    }

    deinit {
        cancel()
    }

    func cancel() {
        let extracted = state.withLock { s -> (AnyDatabaseCancellable?, UUID?) in
            let pair = (s.dbCancellable, s.refreshToken)
            s.dbCancellable = nil
            s.refreshToken = nil
            return pair
        }
        pacing.cancel()
        if let token = extracted.1 {
            refreshHub.unregister(token)
        }
        extracted.0?.cancel()
    }
}

/// Sendable `AsyncSequence` combining GRDB `ValueObservation` with deterministic `ProjectionRefreshHub` invalidations.
/// Synchronously cancels underlying GRDB subscriptions when its iterator is released or cancelled.
struct RefreshableObservation<Element: Sendable>: AsyncSequence, Sendable {
    fileprivate typealias Start = @Sendable (
        _ onError: @escaping @Sendable (any Error) -> Void,
        _ onChange: @escaping @Sendable (Element) -> Void
    ) -> RefreshableObservationCancelHandle

    private let start: Start

    fileprivate init(start: @escaping Start) {
        self.start = start
    }

    func makeAsyncIterator() -> Iterator {
        var handle: RefreshableObservationCancelHandle?
        let stream = AsyncThrowingStream<Element, any Error>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            handle = start(
                { error in
                    continuation.finish(throwing: error)
                },
                { element in
                    continuation.yield(element)
                }
            )
            continuation.onTermination = { @Sendable [weak handle] _ in
                handle?.cancel()
            }
        }
        guard let handle else {
            fatalError("Expected RefreshableObservation to start synchronously")
        }
        return Iterator(iterator: stream.makeAsyncIterator(), handle: handle)
    }

    struct Iterator: AsyncIteratorProtocol {
        private var iterator: AsyncThrowingStream<Element, any Error>.AsyncIterator
        private let handle: RefreshableObservationCancelHandle

        fileprivate init(
            iterator: AsyncThrowingStream<Element, any Error>.AsyncIterator,
            handle: RefreshableObservationCancelHandle
        ) {
            self.iterator = iterator
            self.handle = handle
        }

        mutating func next() async throws -> Element? {
            try await iterator.next()
        }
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

extension AppDatabase {
    func restoreGenerations() -> AsyncValueObservation<Int64> {
        observeDistinct { try WriteState.fetch($0).generation }
    }
}
