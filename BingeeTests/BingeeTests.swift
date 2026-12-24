import Foundation
import GRDB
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
        let primaryStore = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "atomic-update-check"
        )
        let siblingStore = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "atomic-update-sibling"
        )
        defer {
            try? primaryStore.deleteToken()
            try? siblingStore.deleteToken()
        }

        try primaryStore.saveToken("first.payload.sig")
        try siblingStore.saveToken("sibling.payload.sig")
        #expect(try primaryStore.readToken() == "first.payload.sig")
        #expect(try siblingStore.readToken() == "sibling.payload.sig")

        try primaryStore.saveToken("second.payload.sig")
        #expect(try primaryStore.readToken() == "second.payload.sig")
        #expect(try siblingStore.readToken() == "sibling.payload.sig")

        // Deleting primary test credential removes only its own isolated namespace.
        try primaryStore.deleteToken()
        #expect(try primaryStore.readToken() == nil)
        #expect(try siblingStore.readToken() == "sibling.payload.sig")

        try siblingStore.deleteToken()
        #expect(try siblingStore.readToken() == nil)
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
            defer { try? db.close() }
            #expect(fileManager.fileExists(atPath: databaseURL.path))
            #expect(try await db.appliedMigrations() == [PortableSchema.migration, PortableSchema.listsMigration])
            #expect(try await db.tableExists("media"))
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
            defer { try? reopened.close() }
            #expect(try await reopened.appliedMigrations() == [PortableSchema.migration, PortableSchema.listsMigration])
            #expect(try await reopened.isForeignKeysEnabled())
            #expect(try await reopened.enforcesForeignKeyConstraints())

            let repo = GRDBLibraryRepository(database: reopened)
            let items = try await repo.fetchAllItems()
            #expect(items.count == 2)
            #expect(items.map(\.id) == ["tv:202", "movie:101"])
            #expect(items.first(where: { $0.id == "movie:101" })?.personalRating == 9)

            // 3. Repeated initialization against the same database must not destroy data
            let reinitialized = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
            defer { try? reinitialized.close() }
            let repoAfterReinit = GRDBLibraryRepository(database: reinitialized)
            #expect(try await repoAfterReinit.fetchAllItems().map(\.id) == ["tv:202", "movie:101"])

            // Update + delete then verify after another reopen
            try await repoAfterReinit.delete(id: "movie:101")
        }

        // 4. Final reopen confirms mutation persisted
        let finalDB = try AppDatabase.makeDatabase(at: databaseURL, fileManager: fileManager)
        defer { try? finalDB.close() }
        let finalItems = try await GRDBLibraryRepository(database: finalDB).fetchAllItems()
        #expect(finalItems.map(\.id) == ["tv:202"])
    }

    @Test("Temporary test databases stay isolated from each other and from the default production path")
    func grdbTemporaryDatabaseIsolationAndContainerWiring() async throws {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("bingee-isolation-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let productionURL = try AppDatabase.defaultDatabaseURL(fileManager: fileManager)
        let productionExistedBefore = fileManager.fileExists(atPath: productionURL.path)
        let productionModDateBefore = (try? fileManager.attributesOfItem(atPath: productionURL.path)[.modificationDate]) as? Date

        let dbAURL = tempDir.appendingPathComponent("a.sqlite", isDirectory: false)
        let dbBURL = tempDir.appendingPathComponent("b.sqlite", isDirectory: false)
        #expect(dbAURL.standardizedFileURL != productionURL.standardizedFileURL)
        #expect(dbBURL.standardizedFileURL != productionURL.standardizedFileURL)

        let dbA = try AppDatabase.makeDatabase(at: dbAURL, fileManager: fileManager)
        defer { try? dbA.close() }
        let dbB = try AppDatabase.makeDatabase(at: dbBURL, fileManager: fileManager)
        defer { try? dbB.close() }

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

        // Verify isolated test databases never created or modified the default production database file.
        #expect(fileManager.fileExists(atPath: productionURL.path) == productionExistedBefore)
        if productionExistedBefore {
            let productionModDateAfter = (try? fileManager.attributesOfItem(atPath: productionURL.path)[.modificationDate]) as? Date
            #expect(productionModDateAfter == productionModDateBefore)
        }

        // Confirm AppContainer wires portable tracking and backup services without legacy repository injection,
        // and uses isolated defaults & credentials (never touching production stores).
        let isolatedSuite = "com.cydoniancitizen.bingee.test.container.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: isolatedSuite))
        defer { isolatedDefaults.removePersistentDomain(forName: isolatedSuite) }
        let isolatedKeychain = KeychainTokenStore(service: isolatedSuite, account: "container-token")
        defer { try? isolatedKeychain.deleteToken() }

        let (onboardingInitiallyFalse, tokenInitiallyNil, tracking, exportService, db) = try await MainActor.run {
            let isolatedDefaults = try #require(UserDefaults(suiteName: isolatedSuite))
            let db = try AppDatabase.makeDatabase(inMemory: true)
            let container = try AppContainer(
                database: db,
                inMemory: true,
                defaults: isolatedDefaults,
                credentialRepository: DefaultCredentialRepository(tokenStore: isolatedKeychain)
            )
            return (
                !container.settingsStore.hasCompletedOnboarding,
                try container.credentialRepository.readToken() == nil,
                container.tracking,
                container.backupExportService,
                db
            )
        }
        let id = try #require(ExternalIdentifier(provider: .tmdb, literal: "603"))
        let ref = MediaReference(kind: .movie, identifier: id)
        let aliases = try #require(MediaAliases([ref]))
        let metadata = try #require(MediaItem.PortableMetadata(
            aliases: aliases,
            title: ExactText("The Matrix")
        ))
        _ = try await tracking.addToLibrary(metadata: metadata)
        let exported = try await exportService.testExport()

        let restoredDB = try AppDatabase.makeDatabase(inMemory: true)
        let (restoredTracking, restoredService) = try await MainActor.run {
            let isolatedDefaults = try #require(UserDefaults(suiteName: isolatedSuite))
            let restored = try AppContainer(
                database: restoredDB,
                inMemory: true,
                defaults: isolatedDefaults,
                credentialRepository: DefaultCredentialRepository(tokenStore: isolatedKeychain)
            )
            return (restored.tracking, restored.backupRestoreService)
        }
        let plan = try await restoredService.prepareImport(data: exported.data)
        let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
        _ = try await restoredService.applyRestore(plan: plan, confirmation: confirmation)
        let exportedTitle = try await restoredTracking.mediaDetailsSnapshot(for: ref)?.metadata.title.string
        let foundationRowCount = try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM foundation_media_items") ?? -1 }

        #expect(onboardingInitiallyFalse)
        #expect(tokenInitiallyNil)
        #expect(exportedTitle == "The Matrix")
        #expect(foundationRowCount == 0)
    }
}
