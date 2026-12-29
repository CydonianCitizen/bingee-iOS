import Foundation
import Testing
import UIKit
@testable import Bingee

@Suite(.serialized)
@MainActor
struct SystemDestinationsM74Tests {
    #if targetEnvironment(simulator)
    private static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    #endif

    @Test func destinationsRoundTripThroughShortcutTypeAndCanonicalURL() {
        #expect(SystemDestination.allCases.count == 3)
        for destination in SystemDestination.allCases {
            #expect(SystemDestination(shortcutType: destination.shortcutType) == destination)
            #expect(SystemDestination(url: destination.url) == destination)
        }
    }

    @Test func invalidAndDecoratedLinksAreRejected() {
        for text in ["bingee-widget://open/v1/destination/search?x=1", "bingee-widget://open/v1/destination/Search",
                     "bingee-widget://open/v1/destination/history", "bingee-widget://open/v1/destination/",
                     "bingee-widget://other/v1/destination/search", "https://open/v1/destination/search",
                     "bingee-widget://open/v1/destination/search/extra"] {
            #expect(SystemDestination(url: URL(string: text)!) == nil, "\(text)")
        }
        #expect(SystemDestination(shortcutType: "com.cydoniancitizen.bingee.shortcut.history") == nil)
        #expect(SystemDestination(shortcutType: "other.search") == nil)
    }

    @Test func inboxQueuesMinimalDestinationAndDeduplicatesRepeatedCallbacks() {
        let inbox = ReleaseNotificationInbox()
        inbox.receive(destination: .watching)
        inbox.receive(destination: .watching)
        inbox.receive(widgetURL: SystemDestination.watching.url)
        inbox.receive(destination: .search)
        inbox.receive(destination: .search)
        let first = inbox.next
        #expect(first?.destination == .watching)
        #expect(first?.link == nil && first?.widgetURL == nil)
        inbox.consume(first!)
        #expect(inbox.next?.destination == .search)
        inbox.consume(inbox.next!)
        #expect(inbox.next == nil)
        inbox.receive(destination: .watching)
        #expect(inbox.next?.destination == .watching)
    }

    @Test func onlyConsecutiveDestinationsCollapse() throws {
        let inbox = ReleaseNotificationInbox()
        inbox.receive(destination: .search)
        inbox.receive(destination: .watching)
        inbox.receive(widgetURL: SystemDestination.search.url)
        inbox.receive(destination: .search)
        for expected in [SystemDestination.search, .watching, .search] {
            let tap = try #require(inbox.next)
            #expect(tap.destination == expected)
            inbox.consume(tap)
        }
        #expect(inbox.next == nil)
    }

    @Test func failedFenceAdvancesQueueButCancellationAndInactiveScenesKeepRequest() async throws {
        let inbox = ReleaseNotificationInbox()
        inbox.receive(destination: .search)
        inbox.receive(destination: .watching)
        let first = try #require(inbox.next)
        let cancelled = await inbox.claimDestination(first, isActive: { true }) { throw CancellationError() }
        #expect(cancelled == nil && inbox.next == first)
        let inactive = await inbox.claimDestination(first, isActive: { false }) { 2 }
        #expect(inactive == nil && inbox.next == first)
        let failed = await inbox.claimDestination(first, isActive: { true }) { throw CocoaError(.fileReadUnknown) }
        #expect(failed == nil)
        let second = try #require(inbox.next)
        #expect(second.destination == .watching)
        let generation = await inbox.claimDestination(second, isActive: { true }) { 4 }
        #expect(generation == 4 && inbox.next == nil)
    }

    @Test func malformedWidgetURLStillFallsBackToHome() {
        let inbox = ReleaseNotificationInbox()
        inbox.receive(widgetURL: URL(string: "bingee-widget://open/v1/destination/nope")!)
        #expect(inbox.next?.widgetURL == WidgetRoute.home)
        #expect(inbox.next?.destination == nil)
    }

    @Test func installedShortcutsFollowLocalLanguageAcrossRestore() async throws {
        let app = UIApplication.shared
        let previous = app.shortcutItems
        defer { app.shortcutItems = previous }
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let restore = BackupRestoreService(database: db)
        _ = try await store.setLanguage(.italian)
        let file = try ConformanceHarnessSupport.parity()
        let plan = try await restore.prepareImport(from: file)
        _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        for (language, title) in [(PortablePreferences.Language.italian, "Cerca"), (.english, "Search")] {
            if language == .english { _ = try await store.setLanguage(language) }
            var observations = store.observePortablePreferences().makeAsyncIterator()
            let prefs = try #require(await observations.next())
            #expect(prefs.language == language)
            QuickActionCatalog.install(locale: prefs.language.locale)
            #expect(app.shortcutItems?.first?.localizedTitle == title)
        }
    }

    @Test func quickActionsAreLocalizedWithInAppLanguageAndUseSystemSymbols() {
        let titles = { (locale: Locale) in SystemDestination.allCases.map { L10n.string($0.titleKey, locale: locale) } }
        #expect(titles(Locale(identifier: "en")) == ["Search", "Watching", "Watch Later"])
        #expect(titles(Locale(identifier: "it")) == ["Cerca", "In visione", "Da vedere"])
        #expect(SystemDestination.allCases.map(\.symbol) == ["magnifyingglass", "play.circle", "bookmark"])
        for symbol in SystemDestination.allCases.map(\.symbol) { #expect(UIImage(systemName: symbol) != nil) }
    }

    #if targetEnvironment(simulator)
    @Test func intentAndShortcutStringsExistInEnglishAndItalian() throws {
        let catalog = try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.repoRoot.appending(path: "Bingee/Resources/Localizable.xcstrings"))
        ) as! [String: Any]
        let strings = catalog["strings"] as! [String: [String: Any]]
        for key in ["Open Search", "Open Watching", "Open Watch Later", "Search", "Watching", "Watch Later", "Links",
                    "TMDB website", "TMDB API terms of use", "bingee on GitHub", "Unavailable"] {
            let localizations = strings[key]?["localizations"] as? [String: Any]
            #expect(localizations?["en"] != nil && localizations?["it"] != nil, "\(key)")
        }
        let shortcuts = try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.repoRoot.appending(path: "Bingee/Resources/AppShortcuts.xcstrings"))
        ) as! [String: Any]
        let phrases = try #require(shortcuts["strings"] as? [String: [String: Any]])
        #expect(phrases.count == 3)
        for (key, entry) in phrases {
            #expect(key.contains("${applicationName}"), "\(key)")
            #expect(entry["extractionState"] as? String != "stale", "\(key)")
            let localizations = try #require(entry["localizations"] as? [String: [String: Any]], "\(key)")
            for language in ["en", "it"] {
                let stringSet = try #require(localizations[language]?["stringSet"] as? [String: Any], "\(key).\(language)")
                let values = try #require(stringSet["values"] as? [String], "\(key).\(language)")
                #expect(values.count == 2, "\(key).\(language)")
                #expect(values.allSatisfy { $0.contains("${applicationName}") }, "\(key).\(language)")
                if language == "it" {
                    #expect(stringSet["state"] as? String == "translated", "\(key).it")
                }
            }
        }
    }
    #endif

    @Test func dispatcherDeliversToAttachedInboxAndDeduplicates() {
        let inbox = ReleaseNotificationInbox()
        SystemDestinationDispatcher.attach(inbox)
        SystemDestinationDispatcher.deliver(.watchLater)
        SystemDestinationDispatcher.deliver(.watchLater)
        #expect(inbox.next?.destination == .watchLater)
        inbox.consume(inbox.next!)
        #expect(inbox.next == nil)
    }

    @Test func quickActionAndIntentCallbacksDeliverAllDestinations() async throws {
        let inbox = ReleaseNotificationInbox()
        SystemDestinationDispatcher.attach(inbox)
        for destination in SystemDestination.allCases {
            let item = UIApplicationShortcutItem(type: destination.shortcutType, localizedTitle: destination.rawValue)
            #expect(ShortcutSceneDelegate.handle(item))
            let tap = try #require(inbox.next)
            #expect(tap.destination == destination)
            inbox.consume(tap)
        }

        _ = try await OpenSearchIntent().perform()
        _ = try await OpenWatchingIntent().perform()
        _ = try await OpenWatchLaterIntent().perform()
        for destination in SystemDestination.allCases {
            let tap = try #require(inbox.next)
            #expect(tap.destination == destination)
            #expect(tap.link == nil && tap.widgetURL == nil)
            inbox.consume(tap)
        }
    }

    @Test func aboutReportsBundleVersionAndOnlyApprovedHTTPSLinks() {
        let info = Bundle.main.infoDictionary
        #expect(AboutInfo.value("CFBundleShortVersionString") == info?["CFBundleShortVersionString"] as? String)
        #expect(AboutInfo.value("CFBundleVersion") == info?["CFBundleVersion"] as? String)
        #expect(AboutInfo.value("NoSuchKey") == nil)
        let allowed: Set<String> = ["www.themoviedb.org", "github.com"]
        for link in AboutInfo.officialLinks {
            #expect(link.url.scheme == "https" && allowed.contains(link.url.host ?? ""))
            let text = link.url.absoluteString.lowercased()
            #expect(!text.contains(".apk") && !text.contains("android") && !text.contains("releases"))
        }
        #expect(AboutInfo.officialLinks.count == 3)
    }

    #if targetEnvironment(simulator)
    /// D-12 approves one update check, in one file. Nothing may download or install a build.
    @Test func updateNetworkingStaysInItsApprovedFile() throws {
        let sources = Self.repoRoot.appending(path: "Bingee")
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let files = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        let forbidden = [".apk", ".ipa", "itms-services", "itunes.apple.com/lookup"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden { #expect(!text.contains(token), "\(file.lastPathComponent): \(token)") }
            for token in ["api.github.com", "/releases/latest"] {
                #expect(text.contains(token) == (file.lastPathComponent == "AppUpdateChecker.swift"),
                        "\(file.lastPathComponent): \(token)")
            }
        }
    }
    #endif

    @Test func packagedThirdPartyNoticeAndAppShortcutCatalogShipInBundle() throws {
        let app = Bundle.main
        let notice = L10n.string("MIT License · Copyright © Gwendal Roué. Provides local SQLite persistence and reactive observation.",
                                 locale: Locale(identifier: "it"), bundle: app)
        #expect(notice.contains("Gwendal Roué"))
        let italian = app.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "it")
        #expect(italian != nil)
        let license = try #require(app.url(forResource: "GRDB-LICENSE", withExtension: "txt"))
        #expect(try String(contentsOf: license, encoding: .utf8).contains("Permission is hereby granted"))
        #expect(UIImage(named: "TMDBLogo", in: app, compatibleWith: nil) != nil)
    }
}
