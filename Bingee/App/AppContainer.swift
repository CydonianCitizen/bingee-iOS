import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let libraryRepository: any LibraryRepository
    let credentialRepository: any CredentialRepository
    let settingsStore: AppSettingsStore

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) throws {
        let database = try AppDatabase.makeDatabase(inMemory: inMemory)
        self.database = database
        self.libraryRepository = GRDBLibraryRepository(database: database)
        self.credentialRepository = DefaultCredentialRepository()
        self.settingsStore = AppSettingsStore(defaults: defaults)
    }
}
