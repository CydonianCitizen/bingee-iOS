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
        case customLists
        case customList(CustomListID)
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

private struct AutomaticNavigationBarBackground: ViewModifier {
    @Environment(\.palette) private var palette

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.toolbarBackgroundVisibility(.automatic, for: .navigationBar)
        } else {
            content
                .toolbarBackground(palette.canvas, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

private struct AutomaticTabBarBackground: ViewModifier {
    @Environment(\.palette) private var palette

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.toolbarBackgroundVisibility(.automatic, for: .tabBar)
        } else {
            content
                .toolbarBackground(palette.canvas, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        }
    }
}

struct RootTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    let container: AppContainer
    let notificationInbox: ReleaseNotificationInbox
    @State private var unavailableNotification = false
    @State private var offersRecovery = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigation = ShellNavigation()
    @State private var historyFilter = HistoryFilter.all
    @State private var observationFailed = false
    @State private var restorePreview: RestorePreview?
    @State private var restoreResult: RestoreResult?

    private struct RestorePreview: Identifiable {
        let plan: PreparedBackupImportPlan
        let language: PortablePreferences.Language
        var id: UUID { plan.id }
    }

    private struct RestoreResult {
        let summary: BackupRestoreCommitSummary
        let notificationWarning: Bool
    }

    private struct RestoreFlowSheet: View {
        let preview: RestorePreview
        let restoreService: BackupRestoreService
        let coordinator: MetadataRefreshCoordinator
        @Binding var result: RestoreResult?
        let onClose: () -> Void

        var body: some View {
            if let result {
                BackupRestoreResultSheet(summary: result.summary, notificationWarning: result.notificationWarning,
                                         coordinator: coordinator) {
                    onClose()
                }
            } else {
                BackupRestorePreviewSheet(
                    plan: preview.plan,
                    language: preview.language,
                    restoreService: restoreService,
                    onCancelled: onClose,
                    onCommitted: { summary, warning in
                        result = RestoreResult(summary: summary, notificationWarning: warning)
                    }
                )
            }
        }
    }

    private var restorePreviewBinding: Binding<RestorePreview?> {
        Binding(
            get: { restorePreview },
            set: { preview in
                if preview == nil, let plan = restorePreview?.plan, restoreResult == nil {
                    Task { _ = try? await container.backupRestoreService.cancelImport(plan) }
                }
                restorePreview = preview
            }
        )
    }

    var body: some View {
        tabShell
            // Keep the sheet mounted when the committed generation resets Settings navigation.
            .sheet(item: restorePreviewBinding, onDismiss: { restoreResult = nil }) { preview in
                RestoreFlowSheet(
                    preview: preview,
                    restoreService: container.backupRestoreService,
                    coordinator: container.metadataRefresh,
                    result: $restoreResult,
                    onClose: { restorePreview = nil }
                )
            }
            .alert("Release unavailable", isPresented: $unavailableNotification) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This release’s title is no longer available in your collection.")
            }
            .alert(container.automaticBackup.foundFile == nil ? "Automatic backup found" : "Backup file found",
                   isPresented: $offersRecovery) {
                Button("Open Backup & Restore") {
                    navigation.personal = [.settings, .settingsBackupRestore]
                    navigation.tab = .personal
                }
                Button("Not now", role: .cancel) {}
            } message: {
                if container.automaticBackup.foundFile == nil {
                    Text("Your collection is empty, but this device has an automatic copy you can restore.")
                } else {
                    Text("Your collection is empty, but this device has a file that may be a backup. bingee checks it before restoring anything.")
                }
            }
            .task { offersRecovery = await container.automaticBackup.canRecoverEmptyCollection() }
            .task(id: InboxKey(id: notificationInbox.next?.id, active: scenePhase == .active)) {
                // Only the foreground scene claims a queued destination, so other scenes never navigate.
                guard scenePhase == .active, let tap = notificationInbox.next else { return }
                if let destination = tap.destination {
                    await openDestination(destination, tap: tap)
                } else if let url = tap.widgetURL {
                    defer { if !Task.isCancelled { notificationInbox.consume(tap) } }
                    await openWidget(url)
                } else {
                    await openNotification(tap)
                }
            }
            .safeAreaInset(edge: .top) {
                if observationFailed { StatusMessage(error: "Unable to load your collection.") }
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

    private struct InboxKey: Equatable {
        let id: String?
        let active: Bool
    }

    /// Resolves data-free system destinations after the database fence (which recovers an interrupted
    /// restore). Onboarding and startup recovery gate this view, so the queue simply waits for them.
    private func openDestination(_ destination: SystemDestination, tap: ReleaseNotificationInbox.Tap) async {
        let generation = await notificationInbox.claimDestination(tap, isActive: { scenePhase == .active }) {
            do {
                return try await container.database.captureFence().generation
            } catch PersistenceError.restoreActive {
                return try await container.database.restoreGenerations()
                    .first(where: { @Sendable generation in generation.isMultiple(of: 2) })
            }
        }
        guard let generation else { return }
        navigation.receive(generation)
        switch destination {
        case .search:
            navigation.tab = .search
        case .watching, .watchLater:
            let route = ShellNavigation.Route.collection(destination == .watching ? .watching : .watchLater)
            navigation.tab = .personal
            if navigation.personal.last != route { navigation.personal = [route] }
        }
    }

    private func openWidget(_ url: URL) async {
        let destination: (HomeRoute, Int64)?
        if let route = WidgetRoute(url) {
            destination = try? await container.tracking.widgetDestination(route)
        } else {
            destination = nil
        }
        guard !Task.isCancelled else { return }
        navigation.tab = .home
        guard let (route, generation) = destination,
              navigation.generation.map({ $0 <= generation }) ?? true else {
            navigation.home = []
            return
        }
        navigation.receive(generation)
        if navigation.home != [route] { navigation.home = [route] }
    }

    @ViewBuilder
    private var tabShell: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $navigation.tab) {
                Tab(L10n.tabHome, systemImage: "house", value: ShellNavigation.Tab.home) {
                    homeStack.toolbarColorScheme(colorScheme, for: .tabBar)
                }
                Tab(L10n.tabYourBingee, systemImage: "person.crop.circle", value: ShellNavigation.Tab.personal) {
                    personalStack.toolbarColorScheme(colorScheme, for: .tabBar)
                }
                Tab(L10n.tabSearch, systemImage: "magnifyingglass", value: ShellNavigation.Tab.search, role: .search) {
                    searchStack.toolbarColorScheme(colorScheme, for: .tabBar)
                }
            }
            .modifier(AutomaticTabBarBackground())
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
                     discover: TMDBSearchService(client: container.tmdbClient, credentialRepository: container.credentialRepository)) {
                navigation.personal = [.settings, .settingsBackupRestore]
                navigation.tab = .personal
            }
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
        .modifier(AutomaticNavigationBarBackground())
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
        .modifier(AutomaticNavigationBarBackground())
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
                        automaticBackup: container.automaticBackup,
                        previewPresentation: .parent(onPrepared: { plan, language in
                            restorePreview = RestorePreview(plan: plan, language: language)
                        })
                    )
                case .settingsPrivacyCredentials:
                    PrivacyAndCredentialsView(credentialRepository: container.credentialRepository)
                case .settingsAbout:
                    AboutSettingsView()
                case .customLists:
                    CustomListsView(store: container.tracking)
                case .customList(let id):
                    CustomListDetailView(store: container.tracking, id: id) {
                        navigation.search = []
                        navigation.tab = .search
                    }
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
        .modifier(AutomaticNavigationBarBackground())
    }
}
