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
        case failed
    }

    @UIApplicationDelegateAdaptor(ReleaseNotificationLifecycle.self) private var notificationLifecycle
    @State private var startupState: StartupState
    @State private var didBeginInitialStartup: Bool
    @State private var startupAttempt: Task<Void, Never>?
    @State private var backgroundRefresh: BackgroundRefreshLifecycle?
    private let containerFactory: AppContainerFactory
    private let preferredColorScheme: ColorScheme?
    private let launchArguments: [String]
    private let isRunningUnitTests: Bool
    private let isRunningUITests: Bool

    init() {
        let processInfo = ProcessInfo.processInfo
        let arguments = processInfo.arguments
        let isRunningUnitTests = processInfo.environment["XCTestConfigurationFilePath"] != nil
        let isRunningUITests = arguments.contains("-bingee-ui-testing")
            || arguments.contains("-bingee-reset-state")

        self.launchArguments = arguments
        self.isRunningUnitTests = isRunningUnitTests
        self.isRunningUITests = isRunningUITests
        self.preferredColorScheme = isRunningUITests ? Self.parsePreferredColorScheme(from: arguments) : nil
        #if DEBUG
        let failureInjection = StartupFailureInjection(arguments: arguments, isRunningUITests: isRunningUITests)
        #endif
        self.containerFactory = AppContainerFactory {
            #if DEBUG
            try failureInjection.failIfRequested()
            #endif
            return try await Self.makeLaunchContainer(
                arguments: arguments,
                isRunningUnitTests: isRunningUnitTests,
                isRunningUITests: isRunningUITests
            )
        }
        let lifecycle = BackgroundRefreshLifecycle(coordinator: nil, scheduler: AppleCalendarBackgroundScheduler())
        lifecycle.register()
        _startupState = State(initialValue: .starting)
        _didBeginInitialStartup = State(initialValue: false)
        _startupAttempt = State(initialValue: nil)
        _backgroundRefresh = State(initialValue: lifecycle)
    }

    private static func makeLaunchContainer(
        arguments: [String],
        isRunningUnitTests: Bool,
        isRunningUITests: Bool
    ) async throws -> AppContainer {
        if isRunningUnitTests || isRunningUITests {
            let prefix = isRunningUnitTests
                ? "com.cydoniancitizen.bingee.test-host"
                : "com.cydoniancitizen.bingee.uitest"
            let runID = UUID().uuidString
            let suiteName = "\(prefix).\(runID)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let isolatedStore = KeychainTokenStore(service: suiteName, account: "isolated-test-token")
            var tmdbClient = TMDBClient()
            #if DEBUG
            if isRunningUITests && arguments.contains("-bingee-m41-search-fixture") {
                tmdbClient = TMDBClient(session: SearchUITestURLProtocol.makeSession())
                if !arguments.contains("-bingee-m41-no-token") {
                    try? isolatedStore.saveToken(SearchUITestURLProtocol.syntheticToken)
                }
            }
            #endif
            let isolatedCredentials = DefaultCredentialRepository(
                tokenStore: isolatedStore,
                tmdbClient: tmdbClient
            )
            var notificationCenter: (any ReleaseNotificationCenter)?
            #if DEBUG
            let authorization: ReleaseNotificationAuthorization
            if arguments.contains("-bingee-notifications-denied") {
                authorization = .denied
            } else if arguments.contains("-bingee-notifications-authorized") {
                authorization = .authorized
            } else {
                authorization = .undetermined
            }
            notificationCenter = FixtureReleaseNotificationCenter(authorization)
            #endif
            let container = try AppContainer(
                inMemory: true,
                defaults: defaults,
                tmdbClient: tmdbClient,
                credentialRepository: isolatedCredentials,
                notificationCenter: notificationCenter
            )
            if isRunningUITests {
                container.settingsStore.hasCompletedOnboarding = arguments.contains("-bingee-skip-onboarding")
            }
            return container
        }

        return try AppContainer(inMemory: false)
    }

    @MainActor
    private func startStartupAttempt() {
        guard startupAttempt == nil else { return }
        didBeginInitialStartup = true
        startupState = .starting
        let task = Task { @MainActor in
            defer { startupAttempt = nil }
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
            } catch {
                backgroundRefresh?.startupFailed()
                startupState = .failed
            }
        }
        startupAttempt = task
    }

    @MainActor
    private func publish(_ container: AppContainer) {
        var automaticRefresh = !isRunningUnitTests && !isRunningUITests
        #if DEBUG
        automaticRefresh = automaticRefresh || (isRunningUITests
            && launchArguments.contains("-bingee-home-fixture")
            && launchArguments.contains("-bingee-m41-search-fixture")
            && launchArguments.contains("-bingee-m62-background-fixture"))
        #endif
        backgroundRefresh?.attach(
            coordinator: automaticRefresh ? container.metadataRefresh : nil,
            notifications: container.releaseNotifications
        )
        startupState = .ready(container)
    }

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

    @Environment(\.scenePhase) private var phase
    @State private var theme: PortablePreferences.Theme = .systemDefault
    @State private var observedLanguage: PortablePreferences.Language?
    @State private var localeOverride: Locale?

    private var observationKey: Bool {
        if case .ready = startupState { return true }
        return false
    }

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

    @Environment(\.scenePhase) private var phase
    @State private var theme: PortablePreferences.Theme = .systemDefault
    @State private var observedLanguage: PortablePreferences.Language?
    @State private var localeOverride: Locale?

    private var observationKey: Bool {
        if case .ready = startupState { return true }
        return false
    }

    var body: some Scene {
        WindowGroup {
            contentView
                .task {
                    guard !didBeginInitialStartup else { return }
                    startStartupAttempt()
                }
                .tint(BingeeStyle.accent)
                .preferredColorScheme(preferredColorScheme ?? theme.scheme)
                .modifier(OptionalLocaleModifier(locale: localeOverride))
                .modifier(OptionalDynamicTypeModifier(size: textSizeOverride))
                .task(id: observationKey) {
                    guard case .ready(let container) = startupState else { return }
                    if phase == .active { backgroundRefresh?.sceneActivated() }
                    do {
                        for try await prefs in container.tracking.observePortablePreferences() {
                            guard !Task.isCancelled else { return }
                            theme = prefs.theme
                            if let previous = observedLanguage {
                                if previous != prefs.language {
                                    localeOverride = prefs.language.locale
                                }
                            } else if prefs.language != .english {
                                localeOverride = prefs.language.locale
                            }
                            observedLanguage = prefs.language
                        }
                    } catch {
                        theme = .systemDefault
                    }
                }
                .task(id: observationKey) {
                    guard case .ready(let container) = startupState else { return }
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
                .onChange(of: localNotificationsEnabled) {
                    if case .ready(let container) = startupState {
                        _ = container.releaseNotifications.enqueue()
                    }
                }
                .onChange(of: phase, initial: true) {
                    if case .ready(let container) = startupState {
                        ProjectionLifecycle.phaseChanged(phase, store: container.tracking)
                        if phase == .active {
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
                    }
                }
        }
    }

    private var localNotificationsEnabled: Bool {
        guard case .ready(let container) = startupState else { return false }
        return container.settingsStore.localNotificationsEnabled
    }

    private var textSizeOverride: DynamicTypeSize? {
        guard case .ready(let container) = startupState else { return nil }
        return container.settingsStore.textSizePreference.dynamicTypeSizeOverride
    }

    @ViewBuilder
    private var contentView: some View {
        switch startupState {
        case .starting:
            ProgressView("Opening your library…")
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
            ProgressView("Preparing your library…").task {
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
        case .failed:
            ContentUnavailableView {
                Label("Your library couldn’t be opened", systemImage: "exclamationmark.triangle")
            } description: {
                VStack(spacing: 8) {
                    Text("Retrying does not erase your data.")
                    Text("If the problem continues, contact the Bingee team before reinstalling the app.")
                }
            } actions: {
                Button("Retry", action: startStartupAttempt)
                    .buttonStyle(.borderedProminent)
                    .disabled(startupAttempt != nil)
                    .accessibilityIdentifier("startup.retry")
            }
        #if DEBUG
        case .preparing(let container):
            ProgressView().task {
                do {
                    let args = ProcessInfo.processInfo.arguments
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
                    startupState = .ready(container)
                } catch { startupState = .failed }
            }
        #endif
        case .failed:
            ContentUnavailableView(
                "Database Unavailable",
                systemImage: "exclamationmark.triangle",
                description: Text("Unable to load your library.")
            )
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

private struct OptionalDynamicTypeModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var inheritedSize
    let size: DynamicTypeSize?

    func body(content: Content) -> some View {
        content.dynamicTypeSize(size ?? inheritedSize)
    }
}

@MainActor
enum ProjectionLifecycle {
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

private struct OptionalLocaleModifier: ViewModifier {
    @Environment(\.locale) private var inheritedLocale
    let locale: Locale?

    func body(content: Content) -> some View {
        content.environment(\.locale, locale ?? inheritedLocale)
    }
}

private struct OptionalDynamicTypeModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var inheritedSize
    let size: DynamicTypeSize?

    func body(content: Content) -> some View {
        content.dynamicTypeSize(size ?? inheritedSize)
    }
}

@MainActor
enum ProjectionLifecycle {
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
