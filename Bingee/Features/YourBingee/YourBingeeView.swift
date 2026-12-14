import SwiftUI

struct YourBingeeView: View {
    var body: some View {
        EmptyStateCardView(systemImage: "person.crop.rectangle.stack", title: L10n.yourBingeeTitle,
                           message: L10n.yourBingeeEmptySubtitle)
            .background(BingeeStyle.canvas)
            .navigationTitle(L10n.yourBingeeTitle)
            .toolbar {
                NavigationLink(value: ShellNavigation.Route.settings) {
                    Label(L10n.settingsTitle, systemImage: "gearshape")
                }
                .accessibilityIdentifier("your_bingee.settings_button")
            }
    }
}
