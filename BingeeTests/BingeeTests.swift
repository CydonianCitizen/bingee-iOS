import Foundation
import Security
import Testing
@testable import Bingee

struct BingeeBootstrapTests {
    @Test("Token sanitizer trims whitespace and validates 3-segment JWT Bearer structure")
    func tokenSanitizerValidatesBearerFormat() throws {
        let valid = "  header.payload.signature\n"
        let sanitized = try KeychainTokenStore.sanitizeAndValidateFormat(valid)
        #expect(sanitized == "header.payload.signature")

        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("   ")
        }
        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("not-a-jwt-token")
        }
        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("a.b.c with space")
        }
        for invalid in ["a\0.b.c", "é.ö.ü", "a.b.c\r\nX-Test:1", "a..c", "a.b.c.d"] {
            #expect(throws: BingeeError.invalidTokenFormat) {
                _ = try KeychainTokenStore.sanitizeAndValidateFormat(invalid)
            }
        }
        let validWithBase64URL = try KeychainTokenStore.sanitizeAndValidateFormat("eyJ_0-9.pay-load_1.sig_2=")
        #expect(validWithBase64URL == "eyJ_0-9.pay-load_1.sig_2=")
    }

    @Test("KeychainTokenStore saves, updates in place, and deletes isolated credentials")
    func keychainStoreUpdatesTokenInPlace() throws {
        let store = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "atomic-update-check"
        )
        defer { try? store.deleteToken() }

        do {
            try store.saveToken("first.payload.sig")
            #expect(try store.readToken() == "first.payload.sig")

            try store.saveToken("second.payload.sig")
            #expect(try store.readToken() == "second.payload.sig")

            try store.deleteToken()
            #expect(try store.readToken() == nil)
        } catch BingeeError.keychainFailure(errSecMissingEntitlement) {
            // Host sandbox without Keychain entitlement cannot run live SecItem writes.
        }
    }

    @Test("InMemoryLibraryRepository filters continue watching deterministically")
    func inMemoryFixtureFiltersWatching() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let repo = InMemoryLibraryRepository(initialItems: [
            MediaItem(id: "tv:1", kind: .tvSeries, title: "Severance", status: .watching, updatedAt: now),
            MediaItem(id: "movie:2", kind: .movie, title: "Arrival", status: .completed, personalRating: 9, updatedAt: now)
        ])

        let watching = try await repo.fetchContinueWatching()
        #expect(watching.map(\.id) == ["tv:1"])
    }

    @Test("GRDBLibraryRepository enables foreign keys and persists, filters, and deletes items in memory")
    func grdbRepositoryRoundTrip() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let foreignKeysEnabled = try await database.isForeignKeysEnabled()
        #expect(foreignKeysEnabled)

        let repository = GRDBLibraryRepository(database: database)

        let movie = MediaItem(
            id: "movie:42",
            kind: .movie,
            title: "Blade Runner 2049",
            releaseYear: 2017,
            status: .completed,
            personalRating: 9,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let series = MediaItem(
            id: "tv:100",
            kind: .tvSeries,
            title: "Andor",
            releaseYear: 2022,
            status: .watching,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_200)
        )

        try await repository.upsert(movie)
        try await repository.upsert(series)

        let all = try await repository.fetchAllItems()
        #expect(all.map(\.id) == ["tv:100", "movie:42"])

        let watching = try await repository.fetchContinueWatching()
        #expect(watching.map(\.id) == ["tv:100"])

        let updatedSeries = MediaItem(
            id: "tv:100",
            kind: .tvSeries,
            title: "Andor",
            releaseYear: 2022,
            status: .completed,
            personalRating: 10,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_300)
        )
        try await repository.upsert(updatedSeries)

        let watchingAfterUpdate = try await repository.fetchContinueWatching()
        #expect(watchingAfterUpdate.isEmpty)

        try await repository.delete(id: "movie:42")
        let remaining = try await repository.fetchAllItems()
        #expect(remaining.map(\.id) == ["tv:100"])
        #expect(remaining.first?.personalRating == 10)
    }

    @Test("Isolated temporary SQLite database initializes, enforces foreign keys, reopens, and survives repeated init")
    func grdbIsolatedTemporaryDatabasePersistenceSmoke() async throws {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("bingee-foundation-smoke-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let databaseURL = tempDir.appendingPathComponent("smoke.sqlite", isDirectory: false)
        let productionURL = try AppDatabase.defaultDatabaseURL(fileManager: fileManager)
        #expect(databaseURL.standardizedFileURL != productionURL.standardizedFileURL)

        let movie = MediaItem(
            id: "movie:101",
            kind: .movie,
            title: "Dune",
            releaseYear: 2021,
            status: .completed,
            personalRating: 9,
            updatedAt: Date(timeIntervalSince1970: 1_700_001_000)
        )
        let series = MediaItem(
            id: "tv:202",
            kind: .tvSeries,
            title: "Severance",
            releaseYear: 2022,
            status: .watching,
            updatedAt: Date(timeIntervalSince1970: 1_700_002_000)
        )

        // 1. Creation, migration, FK enforcement, and initial writes
        do {
            let db = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
            #expect(fileManager.fileExists(atPath: databaseURL.path))
            #expect(try await db.appliedMigrations() == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes"])
            #expect(try await db.tableExists("foundation_media_items"))
            #expect(try await db.isForeignKeysEnabled())
            #expect(try await db.enforcesForeignKeyConstraints())

            let repo = GRDBLibraryRepository(database: db)
            try await repo.upsert(movie)
            try await repo.upsert(series)
            #expect(try await repo.fetchAllItems().map(\.id) == ["tv:202", "movie:101"])
            #expect(try await repo.fetchContinueWatching().map(\.id) == ["tv:202"])
        }

        // 2. Reopen and verify persistence across close/reopen
        do {
            let reopened = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
            #expect(try await reopened.appliedMigrations() == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes"])
            #expect(try await reopened.isForeignKeysEnabled())
            #expect(try await reopened.enforcesForeignKeyConstraints())

            let repo = GRDBLibraryRepository(database: reopened)
            let items = try await repo.fetchAllItems()
            #expect(items.count == 2)
            #expect(items.map(\.id) == ["tv:202", "movie:101"])
            #expect(items.first(where: { $0.id == "movie:101" })?.personalRating == 9)

            // 3. Repeated initialization against the same database must not destroy data
            let reinitialized = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
            let repoAfterReinit = GRDBLibraryRepository(database: reinitialized)
            #expect(try await repoAfterReinit.fetchAllItems().map(\.id) == ["tv:202", "movie:101"])

            // Update + delete then verify after another reopen
            try await repoAfterReinit.delete(id: "movie:101")
        }

        // 4. Final reopen confirms mutation persisted
        let finalDB = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
        let finalItems = try await GRDBLibraryRepository(database: finalDB).fetchAllItems()
        #expect(finalItems.map(\.id) == ["tv:202"])
    }

    @Test("Temporary test databases stay isolated from each other and from the default production path")
    func grdbTemporaryDatabaseIsolationAndContainerWiring() async throws {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("bingee-isolation-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let dbA = try AppDatabase.makeDatabase(
            at: tempDir.appendingPathComponent("a.sqlite", isDirectory: false),
            fileManager: fileManager
        )
        let dbB = try AppDatabase.makeDatabase(
            at: tempDir.appendingPathComponent("b.sqlite", isDirectory: false),
            fileManager: fileManager
        )

        let sentinelID = "sentinel:\(UUID().uuidString)"
        let sentinel = MediaItem(
            id: sentinelID,
            kind: .movie,
            title: "Isolation Sentinel",
            status: .planned,
            updatedAt: Date(timeIntervalSince1970: 1_700_003_000)
        )
        try await GRDBLibraryRepository(database: dbA).upsert(sentinel)

        #expect(try await GRDBLibraryRepository(database: dbA).fetchAllItems().map(\.id) == [sentinelID])
        #expect(try await GRDBLibraryRepository(database: dbB).fetchAllItems().isEmpty)

        // Read-only check against production default DB verifies test sentinel never leaked there
        let prodDB = try AppDatabase.makeDatabase(inMemory: false, fileManager: fileManager)
        let prodIDs = try await GRDBLibraryRepository(database: prodDB).fetchAllItems().map(\.id)
        #expect(!prodIDs.contains(sentinelID))

        // Confirm AppContainer wires GRDBLibraryRepository (no active SwiftData path)
        let usesGRDB = try await MainActor.run {
            try AppContainer(inMemory: true).libraryRepository is GRDBLibraryRepository
        }
        #expect(usesGRDB)
    }
}
