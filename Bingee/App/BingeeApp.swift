import SwiftUI

@main
struct BingeeApp: App {
    @State private var container = AppContainer()

    var body: some Scene {
        WindowGroup {
            if container.settingsStore.hasCompletedOnboarding {
                RootTabView(container: container)
            } else {
                OnboardingView {
                    container.settingsStore.hasCompletedOnboarding = true
                }
            }
        }
    }
}
