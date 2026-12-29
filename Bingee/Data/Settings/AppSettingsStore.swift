import Foundation
import Observation
import SwiftUI

/// Device-local accessible text-size preference respecting iOS Dynamic Type (DOMAIN-PREF-001).
/// Defaults to `.system` (follows system Dynamic Type without override); excluded from portable backups.
enum AppTextSizePreference: String, CaseIterable, Hashable, Sendable {
    case system
    case compact
    case standard
    case large
    case extraLarge
    case accessibility

    var dynamicTypeSizeOverride: DynamicTypeSize? {
        switch self {
        case .system: nil
        case .compact: .medium
        case .standard: .large
        case .large: .xLarge
        case .extraLarge: .xxLarge
        case .accessibility: .accessibility2
        }
    }

    var localizedTitle: LocalizedStringKey {
        switch self {
        case .system: "System Dynamic Type"
        case .compact: "Compact"
        case .standard: "Default"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        case .accessibility: "Accessibility Large"
        }
    }
}

/// Non-sensitive device-local application preferences stored in `UserDefaults`.
/// Credentials are never stored here, and none of these values are exported in portable backups.
@Observable
@MainActor
final class AppSettingsStore {
    private enum Keys {
        static let hasCompletedOnboarding = "bingee.onboarding.completed"
        static let localNotificationsEnabled = "bingee.notifications.local_enabled"
        static let navy = "bingee.appearance.navy"
        static let textSizePreference = "bingee.appearance.text_size"
        static let automaticBackup = "bingee.backup.automatic"
        static let dateFormat = "bingee.appearance.date_format"
        static let listDisplayMode = "bingee.lists.display_mode"
    }

    private let defaults: UserDefaults

    var hasCompletedOnboarding: Bool {
        didSet {
            defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }

    /// Device-local notification enable switch (DOMAIN-NOTIF-001 / DOMAIN-PREF-001).
    /// Separate from portable notification category and lead-day preferences in SQLite.
    var localNotificationsEnabled: Bool {
        didSet {
            defaults.set(localNotificationsEnabled, forKey: Keys.localNotificationsEnabled)
        }
    }

    /// Device-local text-size preference respecting system Dynamic Type by default.
    var textSizePreference: AppTextSizePreference {
        didSet {
            defaults.set(textSizePreference.rawValue, forKey: Keys.textSizePreference)
        }
    }

    /// Order of day, month and year in every date shown by the app.
    var dateFormat: AppDateFormat {
        didSet { defaults.set(dateFormat.rawValue, forKey: Keys.dateFormat) }
    }

    /// Shared by all personal lists. Backup v4 has no field for it, so it stays on this device.
    var listDisplayMode: PortablePreferences.DisplayMode {
        didSet { defaults.set(listDisplayMode.rawValue, forKey: Keys.listDisplayMode) }
    }

    /// How often a JSON copy is saved in the app's folder. nil turns automatic backup off.
    var automaticBackup: AutomaticBackupFrequency? {
        didSet { defaults.set(automaticBackup?.rawValue, forKey: Keys.automaticBackup) }
    }

    // Portable DARK uses the native palette unless this device opts into navy.
    var navy: Bool {
        didSet { defaults.set(navy, forKey: Keys.navy) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        navy = defaults.bool(forKey: Keys.navy)
        dateFormat = defaults.string(forKey: Keys.dateFormat).flatMap(AppDateFormat.init) ?? .dayMonthYear
        listDisplayMode = defaults.string(forKey: Keys.listDisplayMode)
            .flatMap(PortablePreferences.DisplayMode.init) ?? .list
        automaticBackup = defaults.string(forKey: Keys.automaticBackup).flatMap(AutomaticBackupFrequency.init)
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        self.localNotificationsEnabled = defaults.bool(forKey: Keys.localNotificationsEnabled)
        if let raw = defaults.string(forKey: Keys.textSizePreference),
           let parsed = AppTextSizePreference(rawValue: raw)
        {
            self.textSizePreference = parsed
        } else {
            self.textSizePreference = .system
        }
    }
}
