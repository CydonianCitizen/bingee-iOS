import Foundation
import SwiftUI

enum L10n {
    static var appName: LocalizedStringKey { LocalizedStringKey("app.name") }
    static var tabHome: LocalizedStringKey { LocalizedStringKey("tab.home") }
    static var tabSearch: LocalizedStringKey { LocalizedStringKey("tab.search") }
    static var tabYourBingee: LocalizedStringKey { LocalizedStringKey("tab.your_bingee") }

    static var onboardingTitle: LocalizedStringKey { LocalizedStringKey("onboarding.title") }
    static var onboardingSubtitle: LocalizedStringKey { LocalizedStringKey("onboarding.subtitle") }
    static var onboardingContinueOffline: LocalizedStringKey { LocalizedStringKey("onboarding.continue_offline") }

    static var homeContinueWatchingTitle: LocalizedStringKey { LocalizedStringKey("home.continue_watching.title") }
    static var homeContinueWatchingEmpty: LocalizedStringKey { LocalizedStringKey("home.continue_watching.empty") }

    static var searchTitle: LocalizedStringKey { LocalizedStringKey("search.title") }
    static var searchOfflineNotice: LocalizedStringKey { LocalizedStringKey("search.offline_notice") }

    static var yourBingeeTitle: LocalizedStringKey { LocalizedStringKey("your_bingee.title") }
    static var yourBingeeEmptySubtitle: LocalizedStringKey { LocalizedStringKey("your_bingee.empty_subtitle") }

    static var settingsTitle: LocalizedStringKey { LocalizedStringKey("settings.title") }
    static var settingsTMDBConfigured: LocalizedStringKey { LocalizedStringKey("settings.tmdb_status.configured") }
    static var settingsTMDBNotConfigured: LocalizedStringKey { LocalizedStringKey("settings.tmdb_status.not_configured") }

    /// Resolves a localized string explicitly against the active SwiftUI/portable `locale`
    /// so programmatic labels (season headings, VoiceOver descriptions, backup errors)
    /// switch immediately with the in-app language preference.
    static func string(
        _ value: String.LocalizationValue,
        locale: Locale,
        bundle: Bundle = .main
    ) -> String {
        var resource = LocalizedStringResource(
            value,
            locale: locale,
            bundle: bundle == .main ? .main : .atURL(bundle.bundleURL)
        )
        resource.locale = locale
        return String(localized: resource)
    }
}
