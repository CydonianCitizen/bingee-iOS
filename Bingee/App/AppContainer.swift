import Foundation

@MainActor
final class AppContainer {
    let database: AppDatabase
    let metadataRefresh: MetadataRefreshCoordinator
    let tracking: PersonalTrackingStore
    let backupExportService: BackupExportService
    let backupRestoreService: BackupRestoreService
    let automaticBackup: AutomaticBackup
    let tmdbClient: TMDBClient
    let credentialRepository: any CredentialRepository
    let searchService: any TMDBSearchProviding
    let releaseNotifications: ReleaseNotificationCoordinator
    let settingsStore: AppSettingsStore
    let widgetPublication: WidgetPublication?
    let updates: AppUpdateChecker

    init(
        database: AppDatabase,
        inMemory: Bool = false,
        defaults: UserDefaults = .standard,
        tmdbClient: TMDBClient = TMDBClient(),
        credentialRepository: (any CredentialRepository)? = nil,
        searchService: (any TMDBSearchProviding)? = nil,
        notificationCenter: (any ReleaseNotificationCenter)? = nil,
        updates: AppUpdateChecker = AppUpdateChecker()
    ) throws {
        self.database = database
        self.updates = updates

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
        self.automaticBackup = AutomaticBackup(
            database: database, exportService: backupExportService, settings: settings,
            directory: inMemory ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : .documentsDirectory,
            clock: clock, timeZone: timeZone
        )
        let notifications = ReleaseNotificationCoordinator(
            database: database, settings: settings, center: notificationCenter ?? AppleReleaseNotificationCenter(),
            clock: clock, timeZone: timeZone
        )
        self.releaseNotifications = notifications
        let projectionFile = inMemory ? nil : WidgetProjectionFile.shared()
        let widgets = projectionFile.map { WidgetPublication(file: $0, dateFormat: { settings.dateFormat }) }
        self.widgetPublication = widgets
        self.backupRestoreService = BackupRestoreService(
            database: database, postCommitHandler: notifications,
            invalidateProjection: { try widgets?.invalidateProjection() }
        )
    }
}
