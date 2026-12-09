import SwiftUI

struct SearchView: View {
    let credentialRepository: any CredentialRepository
    @State private var query = ""

    var body: some View {
        NavigationStack {
            EmptyStateCardView(
                systemImage: "magnifyingglass",
                title: L10n.searchTitle,
                message: L10n.searchOfflineNotice
            )
            .navigationTitle(L10n.searchTitle)
            .searchable(text: $query)
        }
    }
}
