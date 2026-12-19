import AppIntents
import Foundation
import UIKit

/// Minimal, data-free destinations reachable from system surfaces (Quick Actions and App Shortcuts).
/// They carry no database identifier, so they never go stale across restore generations.
enum SystemDestination: String, CaseIterable, Sendable {
    case search
    case watching
    case watchLater = "watch-later"

    static let shortcutTypePrefix = "com.cydoniancitizen.bingee.shortcut."

    var shortcutType: String { Self.shortcutTypePrefix + rawValue }
    var url: URL { URL(string: "\(WidgetRoute.scheme)://open/v1/destination/\(rawValue)")! }

    init?(shortcutType: String) {
        guard shortcutType.hasPrefix(Self.shortcutTypePrefix),
              let value = Self(rawValue: String(shortcutType.dropFirst(Self.shortcutTypePrefix.count))) else { return nil }
        self = value
    }

    /// Strict parser: exact canonical URL only, so malformed or decorated links fall back to Home.
    init?(url: URL) {
        guard url.scheme == WidgetRoute.scheme, url.host == "open",
              let value = Self.allCases.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = value
    }

    var titleKey: String.LocalizationValue {
        switch self {
        case .search: "tab.search"
        case .watching: "Watching"
        case .watchLater: "Watch Later"
        }
    }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .watching: "play.circle"
        case .watchLater: "bookmark"
        }
    }
}

/// Single entry point for system surfaces. Destinations raised before the inbox exists
/// (cold App Intent launch) are buffered, bounded and de-duplicated.
@MainActor
enum SystemDestinationDispatcher {
    private static var pending: [SystemDestination] = []
    private static weak var inbox: ReleaseNotificationInbox?

    static func attach(_ inbox: ReleaseNotificationInbox) {
        self.inbox = inbox
        let queued = pending
        pending = []
        queued.forEach(inbox.receive(destination:))
    }

    static func deliver(_ destination: SystemDestination) {
        if let inbox {
            inbox.receive(destination: destination)
        } else if pending.last != destination, pending.count < 4 {
            pending.append(destination)
        }
    }
}

// MARK: - Quick Actions

enum QuickActionCatalog {
    /// Titles resolve against the in-app language, not the system language.
    @MainActor
    static func install(locale: Locale, application: UIApplication = .shared) {
        application.shortcutItems = SystemDestination.allCases.map { destination in
            UIApplicationShortcutItem(
                type: destination.shortcutType,
                localizedTitle: L10n.string(destination.titleKey, locale: locale),
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: destination.symbol),
                userInfo: nil
            )
        }
    }
}

final class ShortcutSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let item = connectionOptions.shortcutItem else { return }
        Self.handle(item)
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(Self.handle(shortcutItem))
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let destination = SystemDestination(shortcutType: item.type) else { return false }
        SystemDestinationDispatcher.deliver(destination)
        return true
    }
}

// MARK: - App Shortcuts

struct OpenSearchIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Search"
    static let description = IntentDescription("Opens bingee on Search.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        SystemDestinationDispatcher.deliver(.search)
        return .result()
    }
}

struct OpenWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Watching"
    static let description = IntentDescription("Opens bingee on Watching.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        SystemDestinationDispatcher.deliver(.watching)
        return .result()
    }
}

struct OpenWatchLaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Watch Later"
    static let description = IntentDescription("Opens bingee on Watch Later.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        SystemDestinationDispatcher.deliver(.watchLater)
        return .result()
    }
}

struct BingeeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenSearchIntent(),
                    phrases: ["Open search in \(.applicationName)", "Search \(.applicationName)"],
                    shortTitle: "Search", systemImageName: "magnifyingglass")
        AppShortcut(intent: OpenWatchingIntent(),
                    phrases: ["Open watching in \(.applicationName)", "Show what I'm watching in \(.applicationName)"],
                    shortTitle: "Watching", systemImageName: "play.circle")
        AppShortcut(intent: OpenWatchLaterIntent(),
                    phrases: ["Open watch later in \(.applicationName)", "Show my watch later in \(.applicationName)"],
                    shortTitle: "Watch Later", systemImageName: "bookmark")
    }
}
