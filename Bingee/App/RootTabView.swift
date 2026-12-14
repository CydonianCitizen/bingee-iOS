import SwiftUI

struct ShellNavigation: Equatable {
    enum Tab: Hashable { case home, search, personal }
    enum Route: Hashable {
        case settings
        case settingsAppearance
        case settingsNotifications
        case settingsBackupRestore
        case settingsPrivacyCredentials
        case settingsAbout
        case collection(CollectionKind)
        case title(MediaReference, String)
        case episode(MediaReference, EpisodeReference, String, episodeCode: String)
        case historyPlaceholder
        case statisticsPlaceholder
    }
    var tab = Tab.home
    var home: [HomeRoute] = []
    var search: [Route] = []
    var personal: [Route] = []
    private(set) var generation: Int64?

    mutating func receive(_ value: Int64) {
        guard value.isMultiple(of: 2), value != generation else { return }
        if generation != nil { self = Self() }
        generation = value
    }
}

struct RootTabView: View {
    let container: AppContainer
    @State private var navigation = ShellNavigation()
    @State private var observationFailed = false
    @State private var completedRestoreSummary: BackupRestoreCommitSummary?
    @State private var pendingRestoreSummaryTask: Task<Void, Never>?

    var body: some View {
        TabView(selection: $navigation.tab) {
            NavigationStack(path: $navigation.home) {
                HomeView(store: container.tracking, credentialRepository: container.credentialRepository)
                    .navigationDestination(for: HomeRoute.self) { route in
                        switch route {
                        case .title(let reference, let title):
                            MediaDetailsView(
                                reference: reference,
                                fallbackTitle: title,
                                store: container.tracking,
                                makeEpisodeRoute: { series, episode, seriesTitle, code, visibleTitle in
                                    HomeRoute.episode(series, episode, seriesTitle, episodeCode: code, episodeTitle: visibleTitle)
                                }
                            )
                        case .episode(let series, let episode, _, let episodeCode, _):
                            EpisodeDetailsView(
                                seriesReference: series,
                                episodeReference: episode,
                                fallbackCode: episodeCode,
                                store: container.tracking
                            )
                        }
                    }
            }
            .tabItem { Label(L10n.tabHome, systemImage: "house") }.tag(ShellNavigation.Tab.home)

            NavigationStack(path: $navigation.search) {
                SearchView()
            }
            .tabItem { Label(L10n.tabSearch, systemImage: "magnifyingglass") }.tag(ShellNavigation.Tab.search)

            NavigationStack(path: $navigation.personal) {
                YourBingeeView(
                    store: container.tracking,
                    onOpenSearch: { navigation.tab = .search }
                )
                .navigationDestination(for: ShellNavigation.Route.self) { route in
                    switch route {
                    case .settings:
                        SettingsView(
                            store: container.tracking,
                            settingsStore: container.settingsStore,
                            credentialRepository: container.credentialRepository
                        )
                    case .settingsAppearance:
                        AppearanceSettingsView(
                            store: container.tracking,
                            settingsStore: container.settingsStore
                        )
                    case .settingsNotifications:
                        NotificationSettingsView(
                            store: container.tracking,
                            settingsStore: container.settingsStore
                        )
                    case .settingsBackupRestore:
                        BackupRestoreView(
                            exportService: container.backupExportService,
                            restoreService: container.backupRestoreService,
                            trackingStore: container.tracking,
                            onRestoreCommitted: { summary in
                                pendingRestoreSummaryTask?.cancel()
                                pendingRestoreSummaryTask = Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(550))
                                    guard !Task.isCancelled else { return }
                                    completedRestoreSummary = summary
                                }
                            }
                        )
                    case .settingsPrivacyCredentials:
                        PrivacyAndCredentialsView(credentialRepository: container.credentialRepository)
                    case .settingsAbout:
                        AboutSettingsView()
                    case .collection(let kind):
                        CollectionDetailView(collection: kind, store: container.tracking)
                    case .title(let reference, let title):
                        MediaDetailsView(
                            reference: reference,
                            fallbackTitle: title,
                            store: container.tracking,
                            makeEpisodeRoute: { series, episode, seriesTitle, code, _ in
                                ShellNavigation.Route.episode(series, episode, seriesTitle, episodeCode: code)
                            }
                        )
                    case .episode(let series, let episode, _, let episodeCode):
                        EpisodeDetailsView(
                            seriesReference: series,
                            episodeReference: episode,
                            fallbackCode: episodeCode,
                            store: container.tracking
                        )
                    case .historyPlaceholder:
                        FutureMilestoneDestinationView(feature: .history)
                    case .statisticsPlaceholder:
                        FutureMilestoneDestinationView(feature: .statistics)
                    }
                }
            }
            .tabItem { Label(L10n.tabYourBingee, systemImage: "person.crop.circle") }
            .tag(ShellNavigation.Tab.personal)
        }
        .sheet(isPresented: Binding(
            get: { completedRestoreSummary != nil },
            set: { if !$0 { completedRestoreSummary = nil } }
        )) {
            if let summary = completedRestoreSummary {
                BackupRestoreResultSheet(summary: summary) {
                    completedRestoreSummary = nil
                }
            }
        }
        .onDisappear {
            pendingRestoreSummaryTask?.cancel()
        }
        .safeAreaInset(edge: .top) {
            if observationFailed { StatusMessage(error: "Unable to load your library.") }
        }
        .task {
            do {
                for try await generation in container.database.restoreGenerations() {
                    let previous = navigation.generation
                    navigation.receive(generation)
                    if previous != nil, previous != navigation.generation {
                        container.tracking.refreshProjections()
                    }
                }
            } catch {
                if !Task.isCancelled { observationFailed = true }
            }
        }
    }
}
