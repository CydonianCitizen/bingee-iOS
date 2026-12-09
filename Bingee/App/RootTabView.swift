import SwiftUI

struct RootTabView: View {
    let container: AppContainer

    var body: some View {
        TabView {
            HomeView(libraryRepository: container.libraryRepository)
                .tabItem {
                    Label(L10n.tabHome, systemImage: "house")
                }

            SearchView(credentialRepository: container.credentialRepository)
                .tabItem {
                    Label(L10n.tabSearch, systemImage: "magnifyingglass")
                }

            YourBingeeView(
                libraryRepository: container.libraryRepository,
                credentialRepository: container.credentialRepository
            )
            .tabItem {
                Label(L10n.tabYourBingee, systemImage: "person.crop.circle")
            }
        }
    }
}
