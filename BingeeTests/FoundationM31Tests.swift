import Foundation
import SwiftUI
import Testing
import UIKit
import os
@testable import Bingee

@MainActor
struct FoundationM31Tests {
    @Test func firstLaunchOfflineAndRelaunch() throws {
        let suite = "m31.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AppSettingsStore(defaults: defaults)
        #expect(!first.hasCompletedOnboarding)
        first.hasCompletedOnboarding = true
        #expect(AppSettingsStore(defaults: defaults).hasCompletedOnboarding)
        #expect(defaults.persistentDomain(forName: suite)?.count == 1)
    }

    @Test func independentPathsAndStableReplacement() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        var generations = database.restoreGenerations().makeAsyncIterator()
        var state = ShellNavigation()
        state.receive(try #require(try await generations.next()))
        state.tab = .personal
        state.personal.append(.settings)
        state.tab = .search
        #expect(state.search.isEmpty && state.home.isEmpty)
        state.tab = .personal
        state.receive(1)
        #expect(state.personal == [.settings])
        try await database.replace { _ in () }
        while let value = try await generations.next() {
            state.receive(value)
            if value.isMultiple(of: 2) { break }
        }
        #expect(state.generation == 2 && state.personal.isEmpty && state.tab == .home)
    }

    @Test func appearanceAndRefreshEvents() throws {
        #expect(PortablePreferences.Theme.systemDefault.scheme == nil)
        #expect(PortablePreferences.Theme.dark.scheme == .dark)
        #expect(PortablePreferences.Theme.light.scheme == .light)
        let store = PersonalTrackingStore(database: try AppDatabase.makeDatabase(inMemory: true))
        let count = OSAllocatedUnfairLock(initialState: 0)
        let id = store.refreshHub.register { count.withLock { $0 += 1 } }
        defer { store.refreshHub.unregister(id) }
        let events = NotificationCenter()
        let subscription = ProjectionLifecycle.changes(in: events).sink { _ in store.refreshProjections() }
        defer { subscription.cancel() }
        ProjectionLifecycle.phaseChanged(.background, store: store)
        #expect(count.withLock { $0 } == 0)
        ProjectionLifecycle.phaseChanged(.active, store: store)
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
                     UIApplication.significantTimeChangeNotification] {
            events.post(name: name, object: nil)
        }
        #expect(count.withLock { $0 } == 4)
    }

    @Test func authoritativeBrandingAssets() throws {
        let logo = try #require(UIImage(named: "BingeeLogo", in: .main, compatibleWith: nil))
        #expect(logo.size.width > 0 && logo.size.height > 0)
        #expect(UIImage(named: "BingeeMark", in: .main, compatibleWith: nil) == nil)
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        #expect(primary?["CFBundleIconName"] as? String == "AppIcon")
    }
}
