import Combine
import Foundation
import SwiftUI

@main
struct BingeeApp: App {
    private enum StartupState {
        case ready(AppContainer)
        #if DEBUG
        case preparing(AppContainer)
        #endif
        case failed
    }

    @State private var startupState: StartupState
    private let preferredColorScheme: ColorScheme?

    init() {
        let processInfo = ProcessInfo.processInfo
        let arguments = processInfo.arguments
        let isRunningUnitTests = processInfo.environment["XCTestConfigurationFilePath"] != nil
        let isRunningUITests = arguments.contains("-bingee-ui-testing")
            || arguments.contains("-bingee-reset-state")

        if isRunningUITests {
            preferredColorScheme = Self.parsePreferredColorScheme(from: arguments)
        } else {
            preferredColorScheme = nil
        }

        do {
            let container: AppContainer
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
                container = try AppContainer(
                    inMemory: true,
                    defaults: defaults,
                    tmdbClient: tmdbClient,
                    credentialRepository: isolatedCredentials
                )
                if isRunningUITests {
                    container.settingsStore.hasCompletedOnboarding = arguments.contains("-bingee-skip-onboarding")
                }
            } else {
                container = try AppContainer(inMemory: false)
            }
            #if DEBUG
            if isRunningUITests && (arguments.contains("-bingee-home-fixture") || arguments.contains("-bingee-m33-fixture")) {
                _startupState = State(initialValue: .preparing(container))
                return
            }
            #endif
            _startupState = State(initialValue: .ready(container))
        } catch {
            _startupState = State(initialValue: .failed)
        }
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
                .tint(BingeeStyle.accent)
                .preferredColorScheme(preferredColorScheme ?? theme.scheme)
                .modifier(OptionalLocaleModifier(locale: localeOverride))
                .modifier(OptionalDynamicTypeModifier(size: textSizeOverride))
                .task(id: observationKey) {
                    guard case .ready(let container) = startupState else { return }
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
                .onChange(of: phase, initial: true) {
                    if case .ready(let container) = startupState {
                        ProjectionLifecycle.phaseChanged(phase, store: container.tracking)
                    }
                }
                .onReceive(ProjectionLifecycle.changes(in: .default)) { _ in
                    if case .ready(let container) = startupState { container.tracking.refreshProjections() }
                }
        }
    }

    private var textSizeOverride: DynamicTypeSize? {
        guard case .ready(let container) = startupState else { return nil }
        return container.settingsStore.textSizePreference.dynamicTypeSizeOverride
    }

    @ViewBuilder
    private var contentView: some View {
        switch startupState {
        case .ready(let container):
            if container.settingsStore.hasCompletedOnboarding {
                RootTabView(container: container)
                    .environment(\.metadataRefresh, container.metadataRefresh)
            } else {
                OnboardingView(repository: container.credentialRepository) {
                    container.settingsStore.hasCompletedOnboarding = true
                }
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
