import SwiftUI

struct SearchView: View {
    var body: some View {
        EmptyStateCardView(systemImage: "magnifyingglass", title: L10n.searchTitle, message: L10n.searchOfflineNotice)
            .background(BingeeStyle.canvas)
            .navigationTitle(L10n.searchTitle)
    }
}
