import Foundation
import SwiftUI

@main
struct BingeeApp: App {
    private enum StartupState {
        case ready(AppContainer)
        case failed(String)
    }

    @State private var startupState: StartupState

    init() {
        let processInfo = ProcessInfo.processInfo
        let isRunningUnitTests = processInfo.environment["XCTestConfigurationFilePath"] != nil
        let shouldResetState = processInfo.arguments.contains("-bingee-reset-state")

        do {
            let container: AppContainer
            if isRunningUnitTests {
                let suiteName = "com.cydoniancitizen.bingee.test-host.\(UUID().uuidString)"
                let defaults = UserDefaults(suiteName: suiteName) ?? .standard
                container = try AppContainer(inMemory: true, defaults: defaults)
            } else {
                container = try AppContainer(inMemory: false)
                if shouldResetState {
                    container.settingsStore.hasCompletedOnboarding = false
                }
            }
            _startupState = State(initialValue: .ready(container))
        } catch {
            _startupState = State(initialValue: .failed(String(describing: error)))
        }
    }

    var body: some Scene {
        WindowGroup {
            switch startupState {
            case .ready(let container):
                if container.settingsStore.hasCompletedOnboarding {
                    RootTabView(container: container)
                } else {
                    OnboardingView {
                        container.settingsStore.hasCompletedOnboarding = true
                    }
                }
            case .failed(let message):
                ContentUnavailableView(
                    "Database Unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            }
        }
    }
}
