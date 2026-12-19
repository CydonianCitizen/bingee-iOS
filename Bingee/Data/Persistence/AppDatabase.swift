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

            let dbCancellable = ValueObservation.tracking(fetch).start(
                in: writer,
                scheduling: .async(onQueue: deliveryQueue),
                onError: onError,
                onChange: deliver
            )

            let refreshToken = refreshHub.register {
                writer.asyncRead { dbResult in
                    let fetched: Result<Value, any Error>
                    switch dbResult {
                    case .success(let db):
                        do {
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

            return RefreshableObservationCancelHandle(
                dbCancellable: dbCancellable,
                refreshHub: refreshHub,
                refreshToken: refreshToken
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
        }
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
        migrator.registerMigration("v4_media_details") { db in
            try db.execute(sql: """
                CREATE TABLE media_details (
                    media_id INT NOT NULL PRIMARY KEY REFERENCES media ON DELETE CASCADE,
                    language TEXT NOT NULL CHECK(language IN ('ENGLISH','ITALIAN')),
                    fetched_s INTEGER NOT NULL, fetched_ns INTEGER NOT NULL,
                    status TEXT, backdrop TEXT, season_count INTEGER, episode_count INTEGER
                ) STRICT;
                CREATE TRIGGER invalidate_moved_season AFTER UPDATE OF external_id, position ON seasons
                WHEN OLD.external_id != NEW.external_id OR OLD.position != NEW.position
                BEGIN
                    DELETE FROM season_cache_state WHERE season_id = OLD.id;
                END;
                """)
        }
        migrator.registerMigration("v5_calendar_refresh") { db in
            try db.execute(sql: """
                CREATE TABLE calendar_refresh (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
                    attempted TEXT NOT NULL, succeeded TEXT,
                    job TEXT NOT NULL, base_revision INTEGER, last_revision INTEGER
                ) STRICT
                """)
        }
        migrator.registerMigration("v6_background_refresh") { db in
            try db.execute(sql: """
                CREATE TABLE background_refresh_titles (
                    media_id INTEGER PRIMARY KEY REFERENCES media ON DELETE CASCADE,
                    attempted_s INTEGER NOT NULL, attempted_ns INTEGER NOT NULL,
                    season_first INTEGER, season_cursor INTEGER
                ) STRICT;
                CREATE TABLE background_refresh_schedule (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
                    regular_due INTEGER NOT NULL,
                    retry_due INTEGER, attempts INTEGER NOT NULL CHECK(attempts BETWEEN 1 AND 3),
                    not_before INTEGER
                ) STRICT;
                """)
        }
        migrator.registerMigration("v7_release_notifications") { db in
            try db.execute(sql: """
                CREATE TABLE release_notification_ledger (
                    request_id TEXT PRIMARY KEY NOT NULL,
                    state TEXT NOT NULL CHECK(state IN ('planned','submitting','accepted','pending',
                        'delivered','failed','cancelled','ambiguous')),
                    updated REAL NOT NULL, token TEXT, expires REAL,
                    catch_up INTEGER NOT NULL CHECK(catch_up IN (0, 1)),
                    CHECK((token IS NULL AND expires IS NULL) OR (token IS NOT NULL AND expires IS NOT NULL))
                ) STRICT;
                CREATE TABLE release_notification_aliases (
                    identity TEXT NOT NULL,
                    request_id TEXT NOT NULL REFERENCES release_notification_ledger ON DELETE CASCADE,
                    PRIMARY KEY(identity, request_id)
                ) STRICT;
                CREATE INDEX release_notification_alias_owner ON release_notification_aliases(request_id);
                """)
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

private final class RefreshableObservationCancelHandle: Sendable {
    private struct State {
        var dbCancellable: AnyDatabaseCancellable?
        var refreshToken: UUID?
    }

    private let refreshHub: ProjectionRefreshHub
    private let state: OSAllocatedUnfairLock<State>

    init(
        dbCancellable: AnyDatabaseCancellable,
        refreshHub: ProjectionRefreshHub,
        refreshToken: UUID
    ) {
        self.refreshHub = refreshHub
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
        let stream = AsyncThrowingStream<Element, any Error> { continuation in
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

    func themes() -> AsyncValueObservation<PortablePreferences.Theme> {
        observeDistinct { try PortableStore.preferences($0).theme }
    }
}
