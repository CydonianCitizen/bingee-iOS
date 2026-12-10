import Foundation
import GRDB

/// Single app-private SQLite persistence root backed by GRDB.
struct AppDatabase: Sendable {
    private let writer: any DatabaseWriter
    private let restores = RestoreAdmission()

    private init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
        // An odd generation can survive a process exit after restore admission.
        try writer.write { db in
            try db.execute(sql: """
                UPDATE restore_state SET generation = generation + 1
                WHERE singleton = 1 AND generation % 2 = 1
                """)
        }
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

    static func makeDatabase(
        at databaseURL: URL,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        try fileManager.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let pool = try DatabasePool(path: databaseURL.path, configuration: makeConfiguration())
        return try AppDatabase(writer: pool)
    }

    static func makeDatabase(
        inMemory: Bool = false,
        fileManager: FileManager = .default
    ) throws -> AppDatabase {
        if inMemory {
            let queue = try DatabaseQueue(configuration: makeConfiguration())
            return try AppDatabase(writer: queue)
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
        try await read { db in
            let state = try WriteState.fetch(db)
            guard state.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            return WriteFence(
                generation: state.generation,
                language: checkLanguage ? state.language : nil,
                revision: checkRevision ? state.revision : nil
            )
        }
    }

    func isRestoreActive() async -> Bool {
        await restores.isActive
    }

    func write<Value: Sendable>(
        expecting fence: WriteFence? = nil,
        _ updates: @escaping @Sendable (Database) throws -> Value
    ) async throws -> Value {
        try await writer.write { db in
            let state = try WriteState.fetch(db)
            guard state.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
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
        try Task.checkCancellation()
        try await restores.begin()
        let result: Result<Value, Error> = await withCheckedContinuation { continuation in
            // After submission the transaction and its generation cleanup run to completion.
            writer.asyncWriteWithoutTransaction { db in
                continuation.resume(returning: Result {
                    try Self.performReplacement(db, expecting: fence, updates)
                })
            }
        }
        await restores.end()
        return try result.get()
    }

    private static func performReplacement<Value>(
        _ db: Database,
        expecting fence: WriteFence?,
        _ updates: (Database) throws -> Value
    ) throws -> Value {
        var previous: WriteState?
        try db.inTransaction(.immediate) {
            let state = try WriteState.fetch(db)
            guard state.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            guard state.generation <= Int64.max - 2, state.revision < Int64.max else {
                throw PersistenceError.generationExhausted
            }
            previous = state
            try db.execute(sql: "UPDATE restore_state SET generation = generation + 1 WHERE singleton = 1")
            return .commit
        }
        guard let previous else { throw PersistenceError.invalidRecord }

        do {
            var value: Value?
            try db.inTransaction(.immediate) {
                try previous.check(fence)
                value = .some(try updates(db))
                try db.execute(sql: """
                    UPDATE restore_state SET generation = generation + 1, revision = revision + 1
                    WHERE singleton = 1
                    """)
                return .commit
            }
            guard case .some(let committed) = value else { throw PersistenceError.invalidRecord }
            return committed
        } catch {
            // The replacement and its exit update rolled back together. No portable or cache row changes here.
            try db.execute(sql: "UPDATE restore_state SET generation = generation + 1 WHERE singleton = 1")
            throw error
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
        return migrator
    }
}

struct WriteFence: Sendable {
    let generation: Int64
    let language: PortablePreferences.Language?
    let revision: Int64?
}

enum PersistenceError: Error, Equatable {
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
