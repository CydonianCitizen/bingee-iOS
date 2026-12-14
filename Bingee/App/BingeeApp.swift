import Foundation
import SwiftUI

@main
struct BingeeApp: App {
    @State private var container: AppContainer

    init() {
        let processInfo = ProcessInfo.processInfo
        let isRunningUnitTests = processInfo.environment["XCTestConfigurationFilePath"] != nil
        let shouldResetState = processInfo.arguments.contains("-bingee-reset-state")

        if isRunningUnitTests {
            let suiteName = "com.cydoniancitizen.bingee.test-host.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName) ?? .standard
            _container = State(initialValue: AppContainer(inMemory: true, defaults: defaults))
        } else {
            let container = AppContainer(inMemory: false)
            if shouldResetState {
                container.settingsStore.hasCompletedOnboarding = false
            }
            _container = State(initialValue: container)
        }
    }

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
