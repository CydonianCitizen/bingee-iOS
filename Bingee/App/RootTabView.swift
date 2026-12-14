import SwiftUI

struct ShellNavigation: Equatable {
    enum Tab: Hashable { case home, search, personal }
    enum Route: Hashable { case settings }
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

    var body: some View {
        TabView(selection: $navigation.tab) {
            NavigationStack(path: $navigation.home) {
                HomeView(store: container.tracking)
                    .id(navigation.generation)
                    .navigationDestination(for: HomeRoute.self) { route in
                        ContentUnavailableView("Details coming soon", systemImage: "film",
                                               description: Text(verbatim: route.caption))
                    }
            }
            .tabItem { Label(L10n.tabHome, systemImage: "house") }.tag(ShellNavigation.Tab.home)

            NavigationStack(path: $navigation.search) {
                SearchView()
            }
            .tabItem { Label(L10n.tabSearch, systemImage: "magnifyingglass") }.tag(ShellNavigation.Tab.search)

            NavigationStack(path: $navigation.personal) {
                YourBingeeView()
                    .navigationDestination(for: ShellNavigation.Route.self) { route in
                        switch route {
                        case .settings: SettingsView(credentialRepository: container.credentialRepository)
                        }
                    }
            }
            .tabItem { Label(L10n.tabYourBingee, systemImage: "person.crop.circle") }
            .tag(ShellNavigation.Tab.personal)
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
