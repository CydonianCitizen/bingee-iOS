import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let tracking: PersonalTrackingStore
    let libraryRepository: any LibraryRepository
    let credentialRepository: any CredentialRepository
    let settingsStore: AppSettingsStore

    init(
        inMemory: Bool = false,
        defaults: UserDefaults = .standard,
        credentialRepository: any CredentialRepository = DefaultCredentialRepository()
    ) throws {
        let database = try AppDatabase.makeDatabase(inMemory: inMemory)
        self.database = database
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if inMemory && (args.contains("-bingee-home-fixture") || args.contains("-bingee-m33-fixture")) {
            self.tracking = PersonalTrackingStore(database: database, clock: { HomeFixture.now },
                                                  timeZone: { HomeFixture.zone })
        } else {
            self.tracking = PersonalTrackingStore(database: database)
        }
        #else
        self.tracking = PersonalTrackingStore(database: database)
        #endif
        self.libraryRepository = GRDBLibraryRepository(database: database)
        self.credentialRepository = credentialRepository
        self.settingsStore = AppSettingsStore(defaults: defaults)
    }
}
