import Foundation
import SwiftUI

enum L10n {
    static let appName = LocalizedStringKey("app.name")
    static let tabHome = LocalizedStringKey("tab.home")
    static let tabSearch = LocalizedStringKey("tab.search")
    static let tabYourBingee = LocalizedStringKey("tab.your_bingee")

    static let onboardingTitle = LocalizedStringKey("onboarding.title")
    static let onboardingSubtitle = LocalizedStringKey("onboarding.subtitle")
    static let onboardingContinueOffline = LocalizedStringKey("onboarding.continue_offline")

    static let homeContinueWatchingTitle = LocalizedStringKey("home.continue_watching.title")
    static let homeContinueWatchingEmpty = LocalizedStringKey("home.continue_watching.empty")

    static let searchTitle = LocalizedStringKey("search.title")
    static let searchOfflineNotice = LocalizedStringKey("search.offline_notice")

    static let yourBingeeTitle = LocalizedStringKey("your_bingee.title")
    static let yourBingeeEmptySubtitle = LocalizedStringKey("your_bingee.empty_subtitle")

    static let settingsTitle = LocalizedStringKey("settings.title")
    static let settingsTMDBConfigured = LocalizedStringKey("settings.tmdb_status.configured")
    static let settingsTMDBNotConfigured = LocalizedStringKey("settings.tmdb_status.not_configured")
}
