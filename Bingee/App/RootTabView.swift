import SwiftUI

enum SearchRoute: Hashable {
    case title(MediaReference, String, initialMetadata: MediaItem.PortableMetadata?, backdrop: ExactText? = nil)
    case episode(MediaReference, EpisodeReference, String, episodeCode: String)
    case privacyCredentials
}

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
        case history
        case statistics
    }
    var tab = Tab.home
    var home: [HomeRoute] = []
    var search: [SearchRoute] = []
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
    let notificationInbox: ReleaseNotificationInbox
    @State private var unavailableNotification = false
    @State private var restoreNotificationWarning = false
    @State private var navigation = ShellNavigation()
    @State private var historyFilter = HistoryFilter.all
    @State private var observationFailed = false
    @State private var completedRestoreSummary: BackupRestoreCommitSummary?
    @State private var pendingRestoreSummaryTask: Task<Void, Never>?

    var body: some View {
        tabShell
            .sheet(isPresented: Binding(
                get: { completedRestoreSummary != nil },
                set: { if !$0 { completedRestoreSummary = nil } }
            )) {
                if let summary = completedRestoreSummary {
                    BackupRestoreResultSheet(summary: summary, notificationWarning: restoreNotificationWarning) {
                        completedRestoreSummary = nil
                    }
                }
            }
            .alert("Release unavailable", isPresented: $unavailableNotification) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This release’s title is no longer available in your library.")
            }
            .task(id: notificationInbox.next?.id) {
                guard let tap = notificationInbox.next else { return }
                await openNotification(tap)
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

    private func openNotification(_ tap: ReleaseNotificationInbox.Tap) async {
        defer { if !Task.isCancelled { notificationInbox.consume(tap) } }
        guard let link = tap.link else {
            unavailableNotification = true
            return
        }
        do {
            // Recover an interrupted restore before resolving the qualified reference.
            let fence = try await container.database.captureFence()
            let destination = try await container.tracking.notificationDestination(link)
            let current = try await container.database.coordinationState()
            guard !Task.isCancelled else { return }
            guard let (route, generation) = destination,
                  generation == fence.generation, generation == current.generation else {
                unavailableNotification = true
                return
            }
            navigation.receive(generation)
            navigation.tab = .home
            if navigation.home.last != route { navigation.home.append(route) }
        } catch {
            if !Task.isCancelled { unavailableNotification = true }
        }
    }

    @ViewBuilder
    private var tabShell: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $navigation.tab) {
                Tab(L10n.tabHome, systemImage: "house", value: ShellNavigation.Tab.home) {
                    homeStack
                }
                Tab(L10n.tabYourBingee, systemImage: "person.crop.circle", value: ShellNavigation.Tab.personal) {
                    personalStack
                }
                Tab(L10n.tabSearch, systemImage: "magnifyingglass", value: ShellNavigation.Tab.search, role: .search) {
                    searchStack
                }
            }
        } else {
            TabView(selection: $navigation.tab) {
                homeStack
                    .tabItem { Label(L10n.tabHome, systemImage: "house") }
                    .tag(ShellNavigation.Tab.home)
                searchStack
                    .tabItem { Label(L10n.tabSearch, systemImage: "magnifyingglass") }
                    .tag(ShellNavigation.Tab.search)
                personalStack
                    .tabItem { Label(L10n.tabYourBingee, systemImage: "person.crop.circle") }
                    .tag(ShellNavigation.Tab.personal)
            }
        }
    }

    private var homeStack: some View {
        NavigationStack(path: $navigation.home) {
            HomeView(store: container.tracking, credentialRepository: container.credentialRepository,
                     discover: TMDBSearchService(client: container.tmdbClient, credentialRepository: container.credentialRepository))
                .navigationDestination(for: HomeRoute.self) { route in
                    switch route {
                    case .releaseCenter:
                        ReleaseCenterView(store: container.tracking, credentials: container.credentialRepository)
                    case .release(let item, let generation, let center):
                        ReleaseDestination(store: container.tracking, item: item, generation: generation, center: center)
                    case .title(let reference, let title, let metadata, let backdrop):
                        MediaDetailsView(
                            reference: reference,
                            fallbackTitle: title,
                            store: container.tracking,
                            initialMetadata: metadata,
                            initialBackdrop: backdrop,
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
    }

    private var searchStack: some View {
        NavigationStack(path: $navigation.search) {
            SearchView(
                searchService: container.searchService,
                trackingStore: container.tracking,
                credentialRepository: container.credentialRepository
            )
            .navigationDestination(for: SearchRoute.self) { route in
                switch route {
                case .title(let reference, let title, let initialMetadata, let backdrop):
                    MediaDetailsView(
                        reference: reference,
                        fallbackTitle: title,
                        store: container.tracking,
                        initialMetadata: initialMetadata,
                        initialBackdrop: backdrop,
                        makeEpisodeRoute: { series, episode, seriesTitle, code, _ in
                            SearchRoute.episode(series, episode, seriesTitle, episodeCode: code)
                        }
                    )
                case .episode(let series, let episode, _, let episodeCode):
                    EpisodeDetailsView(
                        seriesReference: series,
                        episodeReference: episode,
                        fallbackCode: episodeCode,
                        store: container.tracking
                    )
                case .privacyCredentials:
                    PrivacyAndCredentialsView(credentialRepository: container.credentialRepository)
                }
            }
        }
    }

    private var personalStack: some View {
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
                        settingsStore: container.settingsStore,
                        notifications: container.releaseNotifications
                    )
                case .settingsBackupRestore:
                    BackupRestoreView(
                        exportService: container.backupExportService,
                        restoreService: container.backupRestoreService,
                        trackingStore: container.tracking,
                        onRestoreCommitted: { summary, warning in
                            pendingRestoreSummaryTask?.cancel()
                            pendingRestoreSummaryTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(550))
                                guard !Task.isCancelled else { return }
                                restoreNotificationWarning = warning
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
                case .history:
                    HistoryView(store: container.tracking, filter: $historyFilter)
                case .statistics:
                    ViewingStatisticsView(store: container.tracking)
                }
            }
        }
    }
}
