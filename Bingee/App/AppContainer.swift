import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let libraryRepository: any LibraryRepository
    let credentialRepository: any CredentialRepository
    let settingsStore: AppSettingsStore

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        let database: AppDatabase
        do {
            database = try AppDatabase.makeDatabase(inMemory: inMemory)
        } catch {
            fatalError("Failed to initialize Bingee GRDB database: \(error)")
        }

        self.database = database
        self.libraryRepository = GRDBLibraryRepository(database: database)
        self.credentialRepository = DefaultCredentialRepository()
        self.settingsStore = AppSettingsStore(defaults: defaults)
    }
}
