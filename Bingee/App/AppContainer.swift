import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let metadataRefresh: MetadataRefreshCoordinator
    let tracking: PersonalTrackingStore
    let backupExportService: BackupExportService
    let backupRestoreService: BackupRestoreService
    let libraryRepository: any LibraryRepository
    let tmdbClient: TMDBClient
    let credentialRepository: any CredentialRepository
    let searchService: any TMDBSearchProviding
    let releaseNotifications: ReleaseNotificationCoordinator
    let settingsStore: AppSettingsStore
    let widgetPublication: WidgetPublication?

    init(
        inMemory: Bool = false,
        defaults: UserDefaults = .standard,
        tmdbClient: TMDBClient = TMDBClient(),
        credentialRepository: (any CredentialRepository)? = nil,
        searchService: (any TMDBSearchProviding)? = nil,
        notificationCenter: (any ReleaseNotificationCenter)? = nil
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
        self.libraryRepository = GRDBLibraryRepository(database: database)
        self.tmdbClient = tmdbClient
        let resolvedCredentials = credentialRepository ?? DefaultCredentialRepository(tmdbClient: tmdbClient)
        self.credentialRepository = resolvedCredentials
        self.metadataRefresh = MetadataRefreshCoordinator(store: tracking, client: tmdbClient, credentials: resolvedCredentials)
        self.searchService = searchService ?? TMDBSearchService(
            client: tmdbClient,
            credentialRepository: resolvedCredentials
        )
        let settings = AppSettingsStore(defaults: defaults)
        self.settingsStore = settings
        let notifications = ReleaseNotificationCoordinator(
            database: database, settings: settings, center: notificationCenter ?? AppleReleaseNotificationCenter(),
            clock: clock, timeZone: timeZone
        )
        self.releaseNotifications = notifications
        let projectionFile = inMemory ? nil : WidgetProjectionFile.shared()
        self.widgetPublication = projectionFile.map { WidgetPublication(file: $0) }
        self.backupRestoreService = BackupRestoreService(
            database: database, clock: clock, timeZone: timeZone, postCommitHandler: notifications,
            invalidateProjection: { try projectionFile?.invalidate() }
        )
    }
}
