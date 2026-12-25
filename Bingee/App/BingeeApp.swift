import Combine
import Foundation
import GRDB
import SwiftUI

@main
struct BingeeApp: App {
    private enum StartupState {
        case starting
        case ready(AppContainer)
        #if DEBUG
        case preparing(AppContainer)
        #endif
        case incompatible
        case failed
    }

    @UIApplicationDelegateAdaptor(ReleaseNotificationLifecycle.self) private var notificationLifecycle
    @State private var confirmingArchive = false
    @State private var startupState: StartupState
    @State private var didBeginInitialStartup: Bool
    @State private var startupAttempt: Task<Void, Never>?
    @State private var backgroundRefresh: BackgroundRefreshLifecycle?
    private let containerFactory: AppContainerFactory
    #if BINGEE_TEST_HOST
    private let isRunningUnitTests: Bool
    #endif
    #if DEBUG
    private let preferredColorScheme: ColorScheme?
    private let launchArguments: [String]
    private let isRunningUITests: Bool
    #endif

    init() {
        #if BINGEE_TEST_HOST
        let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.isRunningUnitTests = isRunningUnitTests
        #endif

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        #if BINGEE_TEST_HOST
        let isRunningUITests = !isRunningUnitTests && (
            arguments.contains("-bingee-ui-testing")
            || arguments.contains("-bingee-reset-state")
        )
        #else
        let isRunningUITests = arguments.contains("-bingee-ui-testing")
            || arguments.contains("-bingee-reset-state")
        #endif
        self.launchArguments = arguments
        self.isRunningUITests = isRunningUITests
        self.preferredColorScheme = isRunningUITests ? Self.parsePreferredColorScheme(from: arguments) : nil
        let failureInjection = StartupFailureInjection(arguments: arguments, isRunningUITests: isRunningUITests)
        self.containerFactory = AppContainerFactory {
            try failureInjection.failIfRequested()
            return try await Self.makeLaunchContainer(
                arguments: arguments,
                isRunningUITests: isRunningUITests
            )
        }
        #else
        self.containerFactory = AppContainerFactory {
            let database = try await AppDatabase.openForLaunch { try AppDatabase.makeDatabase(inMemory: false) }
            return try AppContainer(database: database)
        }
        #endif

        #if BINGEE_TEST_HOST
        let lifecycle: BackgroundRefreshLifecycle? = isRunningUnitTests
            ? nil
            : BackgroundRefreshLifecycle(coordinator: nil, scheduler: AppleCalendarBackgroundScheduler())
        #else
        let lifecycle: BackgroundRefreshLifecycle? = BackgroundRefreshLifecycle(
            coordinator: nil,
            scheduler: AppleCalendarBackgroundScheduler()
        )
        #endif
        lifecycle?.register()
        _startupState = State(initialValue: .starting)
        _didBeginInitialStartup = State(initialValue: false)
        _startupAttempt = State(initialValue: nil)
        _backgroundRefresh = State(initialValue: lifecycle)
    }

    #if DEBUG
    private static func makeLaunchContainer(
        arguments: [String],
        isRunningUITests: Bool
    ) async throws -> AppContainer {
        if isRunningUITests {
            let runID = UUID().uuidString
            let suiteName = "com.cydoniancitizen.bingee.uitest.\(runID)"
            guard let defaults = UserDefaults(suiteName: suiteName) else {
                throw CocoaError(.fileNoSuchFile)
            }
            defaults.removePersistentDomain(forName: suiteName)
            let isolatedStore = KeychainTokenStore(service: suiteName, account: "isolated-test-token")
            var tmdbClient = TMDBClient()
            if arguments.contains("-bingee-m41-search-fixture") {
                tmdbClient = TMDBClient(session: SearchUITestURLProtocol.makeSession())
                if !arguments.contains("-bingee-m41-no-token") {
                    try? isolatedStore.saveToken(SearchUITestURLProtocol.syntheticToken)
                }
            }
            let isolatedCredentials = DefaultCredentialRepository(
                tokenStore: isolatedStore,
                tmdbClient: tmdbClient
            )
            let authorization: ReleaseNotificationAuthorization
            if arguments.contains("-bingee-notifications-denied") {
                authorization = .denied
            } else if arguments.contains("-bingee-notifications-authorized") {
                authorization = .authorized
            } else {
                authorization = .undetermined
            }
            let notificationCenter = FixtureReleaseNotificationCenter(authorization)
            let container = try AppContainer(
                database: await AppDatabase.openForLaunch { try AppDatabase.makeDatabase(inMemory: true) },
                inMemory: true,
                defaults: defaults,
                tmdbClient: tmdbClient,
                credentialRepository: isolatedCredentials,
                notificationCenter: notificationCenter
            )
            if arguments.contains("-bingee-italian-preference") {
                _ = try await container.tracking.setLanguage(.italian)
            }
            container.settingsStore.hasCompletedOnboarding = arguments.contains("-bingee-skip-onboarding")
            return container
        }

        let database = try await AppDatabase.openForLaunch { try AppDatabase.makeDatabase(inMemory: false) }
        return try AppContainer(database: database)
    }
    #endif

    @MainActor
    private func startStartupAttempt() {
        guard startupAttempt == nil else { return }
        let initial = !didBeginInitialStartup
        didBeginInitialStartup = true
        startupState = .starting
        let task = Task { @MainActor in
            defer { startupAttempt = nil }
            if initial { await BackupTemporaryShareStore.sweepExpired() }
            do {
                let container = try await containerFactory.makeContainer()
                #if DEBUG
                if isRunningUITests && (launchArguments.contains("-bingee-home-fixture")
                    || launchArguments.contains("-bingee-m33-fixture")) {
                    startupState = .preparing(container)
                    return
                }
                #endif
                publish(container)
            } catch PersistenceError.incompatibleDatabaseSchema {
                backgroundRefresh?.startupFailed()
                startupState = .incompatible
            } catch {
                backgroundRefresh?.startupFailed()
                startupState = .failed
            }
        }
        startupAttempt = task
    }

    @MainActor
    private func publish(_ container: AppContainer) {
        #if DEBUG
        let automaticRefresh = !isRunningUITests
            || (isRunningUITests
                && launchArguments.contains("-bingee-home-fixture")
                && launchArguments.contains("-bingee-m41-search-fixture")
                && launchArguments.contains("-bingee-m62-background-fixture"))
        let coordinator: MetadataRefreshCoordinator? = automaticRefresh ? container.metadataRefresh : nil
        #else
        let coordinator: MetadataRefreshCoordinator? = container.metadataRefresh
        #endif
        backgroundRefresh?.attach(
            coordinator: coordinator,
            notifications: container.releaseNotifications
        )
        startupState = .ready(container)
    }

    #if DEBUG
    private static func parsePreferredColorScheme(from arguments: [String]) -> ColorScheme? {
        guard let index = arguments.firstIndex(of: "-bingee-appearance"),
              arguments.indices.contains(index + 1) else {
            return nil
        }
        switch arguments[index + 1].lowercased() {
        case "light":
            return .light
        case "dark":
            return .dark
        default:
            return nil
        }
    }
    #endif

    @Environment(\.scenePhase) private var phase
    @State private var theme: PortablePreferences.Theme = .systemDefault
    @State private var localeOverride: Locale?

    @State private var preferenceObservation = ObservationRestart()
    @State private var notificationObservation = ObservationRestart()
    @State private var widgetObservation = ObservationRestart()
    private var observationKey: Bool {
        if case .ready = startupState { return true }
        return false
    }

    var body: some Scene {
        WindowGroup {
            #if BINGEE_TEST_HOST
            if isRunningUnitTests {
                Color.clear
            } else {
                appRootView
            }
            #else
            appRootView
            #endif
        }
    }

    private var appRootView: some View {
        contentView
                .task {
                    guard !didBeginInitialStartup else { return }
                    startStartupAttempt()
                }
                .onOpenURL { notificationLifecycle.inbox.receive(widgetURL: $0) }
                .environment(\.palette, BingeeStyle.Palette(navy: usesNavy))
                .tint(BingeeStyle.accent)
                .preferredColorScheme(effectiveColorScheme)
                .modifier(OptionalLocaleModifier(locale: localeOverride))
                .modifier(OptionalDynamicTypeModifier(size: textSizeOverride))
                .task(id: observationKey ? preferenceObservation.attempt : nil) {
                    guard case .ready(let container) = startupState else { return }
                    await preferenceObservation.run {
                        if phase == .active { backgroundRefresh?.sceneActivated() }
                        do {
                            for try await prefs in container.tracking.observePortablePreferences() {
                                guard !Task.isCancelled else { return }
                                theme = prefs.theme
                                localeOverride = prefs.language.locale
                                QuickActionCatalog.install(locale: prefs.language.locale)
                            }
                        } catch {
                            // Keep the last committed preferences until activation.
                        }
                    }
                }
                .task(id: observationKey ? notificationObservation.attempt : nil) {
                    guard case .ready(let container) = startupState else { return }
                    await notificationObservation.run {
                        let changes = container.database.observeDistinct(ReleaseNotificationChange.fetch)
                        do {
                            for try await state in changes {
                                guard !Task.isCancelled else { return }
                                if state.generation.isMultiple(of: 2) {
                                    _ = container.releaseNotifications.enqueue()
                                }
                            }
                        } catch {
                            if !Task.isCancelled { _ = container.releaseNotifications.enqueue() }
                        }
                    }
                }
                .task(id: observationKey ? widgetObservation.attempt : nil) {
                    guard case .ready(let container) = startupState else { return }
                    await widgetObservation.run {
                        await container.widgetPublication?.observe(container.tracking)
                    }
                }
                .onReceive(ProjectionLifecycle.artworkChanges(in: .default)) { _ in
                    if case .ready(let container) = startupState, let widgets = container.widgetPublication {
                        widgets.refresh(store: container.tracking)
                    }
                }
                .onChange(of: localNotificationsEnabled) {
                    if case .ready(let container) = startupState {
                        _ = container.releaseNotifications.enqueue()
                    }
                }
                .onChange(of: phase, initial: true) {
                    if case .ready(let container) = startupState {
                        ProjectionLifecycle.phaseChanged(phase, store: container.tracking)
                        if phase == .active {
                            preferenceObservation.activate()
                            notificationObservation.activate()
                            widgetObservation.activate()
                            container.widgetPublication?.refresh(store: container.tracking)
                            backgroundRefresh?.sceneActivated()
                            _ = container.releaseNotifications.enqueue()
                        }
                        if phase == .background {
                            Task { await backgroundRefresh?.schedule() }
                        }
                    }
                }
                .onReceive(ProjectionLifecycle.changes(in: .default)) { _ in
                    if case .ready(let container) = startupState {
                        container.tracking.refreshProjections()
                        container.releaseNotifications.calendarChanged()
                        container.widgetPublication?.refresh(store: container.tracking)
                    }
                }
    }

    private var localNotificationsEnabled: Bool {
        guard case .ready(let container) = startupState else { return false }
        return container.settingsStore.localNotificationsEnabled
    }

    private var effectiveColorScheme: ColorScheme? {
        #if DEBUG
        preferredColorScheme ?? theme.scheme
        #else
        theme.scheme
        #endif
    }

    private var usesNavy: Bool {
        guard theme == .dark, effectiveColorScheme != .light,
              case .ready(let container) = startupState else { return false }
        return container.settingsStore.navy
    }

    private var textSizeOverride: DynamicTypeSize? {
        guard case .ready(let container) = startupState else { return nil }
        return container.settingsStore.textSizePreference.dynamicTypeSizeOverride
    }

    @ViewBuilder
    private var contentView: some View {
        switch startupState {
        case .starting:
            ProgressView("Opening your collection…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let container):
            if container.settingsStore.hasCompletedOnboarding {
                RootTabView(container: container, notificationInbox: notificationLifecycle.inbox)
                    .environment(\.metadataRefresh, container.metadataRefresh)
            } else {
                OnboardingView(container: container) { container.settingsStore.hasCompletedOnboarding = true }
            }
        #if DEBUG
        case .preparing(let container):
            ProgressView("Preparing your collection…").task {
                do {
                    let args = launchArguments
                    if args.contains("-bingee-m33-fixture") {
                        try await HomeFixture.seedM33(
                            container.database,
                            hideSpoilers: args.contains("-bingee-hide-spoilers")
                        )
                        if args.contains("-bingee-m52-fixture") {
                            try await HomeFixture.seedViewing(container.database)
                        }
                    } else {
                        try await HomeFixture.seed(container.database)
                    }
                    if args.contains("-bingee-notification-cold-tap") {
                        notificationLifecycle.inbox.receive(
                            id: ReleaseNotificationRequest.prefix + "fixture",
                            link: ReleaseNotificationLink(["v": "1", "source": "TMDB", "kind": "MOVIE", "id": "3"])
                        )
                    }
                    publish(container)
                } catch {
                    backgroundRefresh?.startupFailed()
                    startupState = .failed
                }
            }
        #endif
        case .incompatible:
            ContentUnavailableView {
                Label("Incompatible collection", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text("Your database is still on this device. You can retry with a compatible app version or archive this collection locally and restore a JSON backup.")
            } actions: {
                Button("Retry", action: startStartupAttempt)
                Button("Archive and start over…") { confirmingArchive = true }
            }
            .confirmationDialog("Archive this collection and start with an empty database?",
                                isPresented: $confirmingArchive, titleVisibility: .visible) {
                Button("Archive and start over", role: .destructive) {
                    startupState = .starting
                    Task {
                        do {
                            _ = try await AppDatabase.archiveIncompatibleDatabase(at: AppDatabase.defaultDatabaseURL())
                            startStartupAttempt()
                        } catch { startupState = .failed }
                    }
                }
            } message: {
                Text("The archive stays inside the app and is excluded from device backups. Deleting the app will erase it.")
            }
        case .failed:
            ContentUnavailableView {
                Label("Your collection couldn’t be opened", systemImage: "exclamationmark.triangle")
            } description: {
                VStack(spacing: 8) {
                    Text("Retrying does not erase your data.")
                    Text("If the problem continues, contact the bingee team before reinstalling the app.")
                }
            } actions: {
                Button("Retry", action: startStartupAttempt)
                    .buttonStyle(.borderedProminent)
                    .disabled(startupAttempt != nil)
                    .accessibilityIdentifier("startup.retry")
            }
        }
    }
}

private struct OptionalLocaleModifier: ViewModifier {
    @Environment(\.locale) private var inheritedLocale
    let locale: Locale?

    func body(content: Content) -> some View {
        content.environment(\.locale, locale ?? inheritedLocale)
    }
}

extension EnvironmentValues {
    @Entry var systemTextSize = DynamicTypeSize.large
}

private struct OptionalDynamicTypeModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var inheritedSize
    let size: DynamicTypeSize?

    func body(content: Content) -> some View {
        content.dynamicTypeSize(size ?? inheritedSize)
            .environment(\.systemTextSize, inheritedSize)
    }
}

@MainActor
enum ProjectionLifecycle {
    static func artworkChanges(in center: NotificationCenter) -> some Publisher<Notification, Never> {
        center.publisher(for: ArtworkService.didCacheArtwork)
            .receive(on: DispatchQueue.main)
    }

    static func phaseChanged(_ phase: ScenePhase, store: PersonalTrackingStore) {
        if phase == .active { store.refreshProjections() }
    }

    static func changes(in center: NotificationCenter) -> some Publisher<Notification, Never> {
        Publishers.Merge3(center.publisher(for: UIApplication.significantTimeChangeNotification),
                          center.publisher(for: .NSCalendarDayChanged),
                          center.publisher(for: .NSSystemTimeZoneDidChange))
    }
}

extension PortablePreferences.Theme {
    var scheme: ColorScheme? {
        switch self {
        case .systemDefault: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension PortablePreferences.Language {
    var locale: Locale {
        switch self {
        case .english: Locale(identifier: "en")
        case .italian: Locale(identifier: "it")
        }
    }
}

@MainActor @Observable
final class ObservationRestart {
    private(set) var attempt = 0
    private var running = false
    private var ended = false

    func run(_ observe: () async -> Void) async {
        guard !running, !Task.isCancelled else { return }
        running = true
        ended = false
        await observe()
        running = false
        ended = !Task.isCancelled
    }

    func activate() {
        guard ended else { return }
        ended = false
        attempt += 1
    }
}
