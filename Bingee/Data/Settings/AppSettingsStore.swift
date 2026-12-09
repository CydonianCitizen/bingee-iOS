import Foundation
import Observation

/// Non-sensitive local application preferences. Credentials are never stored here.
@Observable
@MainActor
final class AppSettingsStore {
    private enum Keys {
        static let hasCompletedOnboarding = "bingee.onboarding.completed"
    }

    private let defaults: UserDefaults

    var hasCompletedOnboarding: Bool {
        didSet {
            defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
    }
}
