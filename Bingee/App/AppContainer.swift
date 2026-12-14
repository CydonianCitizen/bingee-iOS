import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let tracking: PersonalTrackingStore
    let backupExportService: BackupExportService
    let backupRestoreService: BackupRestoreService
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

        let clock: @Sendable () -> PortableInstant
        let timeZone: @Sendable () -> TimeZone
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if inMemory && (args.contains("-bingee-home-fixture") || args.contains("-bingee-m33-fixture")) {
            clock = { HomeFixture.now }
            timeZone = { HomeFixture.zone }
        } else {
            clock = BackupSystemClock.now
            timeZone = { .autoupdatingCurrent }
        }
        #else
        clock = BackupSystemClock.now
        timeZone = { .autoupdatingCurrent }
        #endif

        self.tracking = PersonalTrackingStore(database: database, clock: clock, timeZone: timeZone)
        self.backupExportService = BackupExportService(database: database, clock: clock)
        self.backupRestoreService = BackupRestoreService(database: database, clock: clock, timeZone: timeZone)
        self.libraryRepository = GRDBLibraryRepository(database: database)
        self.credentialRepository = credentialRepository
        self.settingsStore = AppSettingsStore(defaults: defaults)
    }
}
