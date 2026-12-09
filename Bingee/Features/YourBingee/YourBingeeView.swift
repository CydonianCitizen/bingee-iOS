import SwiftUI

struct YourBingeeView: View {
    let libraryRepository: any LibraryRepository
    let credentialRepository: any CredentialRepository

    var body: some View {
        NavigationStack {
            EmptyStateCardView(
                systemImage: "person.crop.rectangle.stack",
                title: L10n.yourBingeeTitle,
                message: L10n.yourBingeeEmptySubtitle
            )
            .navigationTitle(L10n.yourBingeeTitle)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView(credentialRepository: credentialRepository)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(L10n.settingsTitle)
                    .accessibilityIdentifier("your_bingee.settings_button")
                }
            }
        }
    }
}
