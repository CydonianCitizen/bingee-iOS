import Foundation
import GRDB
import SwiftUI
import os
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(2)))
struct SettingsAndBackupM34Tests {
    @Test func previewUsesLocalDayAndZoneWithoutRoundingTheInstant() throws {
        let wire = "2026-12-19T23:59:59.999999999Z"
        let instant = try #require(PortableInstant(iso8601: wire))
        let rome = try #require(TimeZone(identifier: "Europe/Rome"))
        for language in ["en_US", "it_IT"] {
            let locale = Locale(identifier: language)
            let local = BackupPreviewPresenter.localExportTime(instant, locale: locale, timeZone: rome)
            let utc = BackupPreviewPresenter.localExportTime(instant, locale: locale, timeZone: .gmt)
            #expect(local.contains("20 ") || local.contains("20,"))
            #expect(local.contains("GMT+1"))
            #expect(utc.contains("19"))
            #expect(local.contains(":59"))
        }
        #expect(instant.iso8601 == wire)
        #expect(BackupPreviewPresenter.localExportTime(.max, locale: .current, timeZone: .gmt) == PortableInstant.max.iso8601)
    }

    private static func androidFullReferenceURL() throws -> URL {
        try ConformanceHarnessSupport.fixture("valid-full.json")
    }

    @MainActor
    private func makeIsolatedSettingsStore() throws -> (AppSettingsStore, String) {
        let suite = "com.cydoniancitizen.bingee.test.m34.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (AppSettingsStore(defaults: defaults), suite)
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-m34-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    @Test func exportScreenStreamsOnlyWhenRequested() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = BackupExportService(database: db, clock: {
            calls.withLock { $0 += 1 }
            return HomeFixture.now
        })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let (settings, suite) = try makeIsolatedSettingsStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        window.rootViewController = UIHostingController(rootView: BackupRestoreView(
            exportService: service, restoreService: BackupRestoreService(database: db),
            trackingStore: store,
            automaticBackup: AutomaticBackup(database: db, exportService: service, settings: settings,
                                             directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite),
                                             clock: { HomeFixture.now }, timeZone: { HomeFixture.zone }),
            previewPresentation: .local(onCommitted: { _, _ in })))
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(250))
        #expect(calls.withLock { $0 } == 0)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("backup.json")
        let result = try await service.exportV4(to: file)
        #expect(calls.withLock { $0 } == 1)
        #expect(result.byteCount > 0)
        #expect(try BackupV4Decoder.decode(data: Data(contentsOf: file)).movies.count > 0)
    }

    @MainActor
    @Test func localAppearanceSurvivesReopening() throws {
        let (settings, suite) = try makeIsolatedSettingsStore()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(settings.textSizePreference == .system)
        #expect(!settings.navy)
        settings.navy = true
        for size in AppTextSizePreference.allCases {
            settings.textSizePreference = size
            let reopened = AppSettingsStore(defaults: defaults)
            #expect(reopened.navy)
            #expect(reopened.textSizePreference == size)
        }
    }

    @MainActor
    @Test func dateFormatSurvivesReopeningAndNeverChangesTheBackup() async throws {
        let (settings, suite) = try makeIsolatedSettingsStore()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let service = BackupExportService(database: database, clock: { HomeFixture.now })
        let original = try await service.testExport().data
        #expect(settings.dateFormat == .dayMonthYear)
        for format in AppDateFormat.allCases {
            settings.dateFormat = format
            #expect(AppSettingsStore(defaults: defaults).dateFormat == format)
            #expect(try await service.testExport().data == original)
        }
    }

    @MainActor
    @Test func listDisplayModeSurvivesReopeningAndNeverChangesTheBackup() async throws {
        let (settings, suite) = try makeIsolatedSettingsStore()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let service = BackupExportService(database: database, clock: { HomeFixture.now })
        let original = try await service.testExport().data
        #expect(settings.listDisplayMode == .list)
        settings.listDisplayMode = .grid
        #expect(AppSettingsStore(defaults: defaults).listDisplayMode == .grid)
        #expect(try await service.testExport().data == original)
    }

    @MainActor
    @Test func rapidPreferenceEditsAdvanceOnlyOwnCommits() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let store = PersonalTrackingStore(database: database)
        var edits = store.observePreferenceEdits().makeAsyncIterator()
        let initial = try #require(try await edits.next())
        let writes = PreferenceWrites()
        for theme in [PortablePreferences.Theme.dark, .dark, .systemDefault] {
            writes.enqueue(initial, error: .constant(nil)) { try await store.setTheme(theme, expecting: $0) }
        }
        writes.enqueue(initial, error: .constant(nil)) { try await store.setLanguage(.italian, expecting: $0) }
        let result = try #require(await writes.tail?.value)
        #expect(result.revision == initial.revision + 3)
        #expect(result.value.theme == .systemDefault)
        #expect(result.value.language == .italian)
        try await store.setTheme(.light)
        writes.enqueue(result, error: .constant(nil)) { try await store.setTheme(.dark, expecting: $0) }
        _ = await writes.tail?.value
        #expect(try await store.portablePreferences().theme == .light)
    }

    @Test func interruptedShareCleanupPreservesRecentAndUnrelatedFiles() async throws {
        let root = try makeTempDir()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let directory = root.appendingPathComponent("com.cydoniancitizen.bingee.share-exports")
        for (folder, name, age, keep) in [
            (UUID().uuidString, "bingee-backup-2026-01-01.json", 90000, false),
            (UUID().uuidString, ".bingee-export-\(UUID().uuidString).tmp", 90000, false),
            (UUID().uuidString, "bingee-backup-2026-01-01.json", 60, true),
            (UUID().uuidString, "bingee-backup-unrelated.json", 90000, true),
            ("unrelated", "bingee-backup-2026-01-01.json", 90000, true)
        ] {
            let url = directory.appendingPathComponent(folder)
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: url.appendingPathComponent(name))
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(-Double(age))], ofItemAtPath: url.path)
            await BackupTemporaryShareStore.sweepExpired(in: root, now: now)
            #expect(manager.fileExists(atPath: url.path) == keep)
        }
    }

    @Test func portableAndDeviceLocalPreferencesStaySeparateAndObservable() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )
        let (settingsStore, suite) = try await MainActor.run { try makeIsolatedSettingsStore() }
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        var prefStream = store.observePortablePreferences().makeAsyncIterator()
        let initial = try #require(try await prefStream.next())
        #expect(initial.theme == .systemDefault)
        #expect(initial.language == .english)
        #expect(!initial.hideEpisodeSpoilers)

        // Portable preference mutations emit immediately and preserve no-op revision purity.
        let coords0 = try await database.coordinationState()
        _ = try await store.setTheme(.systemDefault) // No-op
        #expect((try await database.coordinationState()).revision == coords0.revision)

        _ = try await store.setTheme(.dark)
        let afterTheme = try #require(try await prefStream.next())
        #expect(afterTheme.theme == .dark && afterTheme.theme.scheme == .dark)

        _ = try await store.setLanguage(.italian)
        let afterLang = try #require(try await prefStream.next())
        #expect(afterLang.language == .italian && afterLang.language.locale == Locale(identifier: "it"))

        _ = try await store.setHideEpisodeSpoilers(true)
        let afterSpoilers = try #require(try await prefStream.next())
        #expect(afterSpoilers.hideEpisodeSpoilers)

        _ = try await store.setNotificationPreferences(
            movieReleases: false,
            seasonPremieres: true,
            episodeAirings: false,
            leadDays: .seven
        )
        let afterNotif = try #require(try await prefStream.next())
        #expect(!afterNotif.notifyMovieReleases)
        #expect(afterNotif.notifySeasonPremieres)
        #expect(!afterNotif.notifyEpisodeAirings)
        #expect(afterNotif.notificationLeadDays == .seven)

        // Device-local settings live exclusively in UserDefaults and never enter canonical v4 export.
        await MainActor.run {
            #expect(!settingsStore.navy)
            settingsStore.navy = true
            settingsStore.localNotificationsEnabled = true
            settingsStore.textSizePreference = .accessibility
            settingsStore.hasCompletedOnboarding = true
        }

        let exportService = BackupExportService(database: database, clock: { HomeFixture.now })
        let exported = try await exportService.testExport()
        let jsonString = try #require(String(data: exported.data, encoding: .utf8))
        #expect(!jsonString.contains("theme"))
        #expect(!jsonString.contains("language"))
        #expect(!jsonString.contains("hideEpisodeSpoilers"))
        #expect(!jsonString.contains("notificationLeadDays"))
        #expect(!jsonString.contains("localNotificationsEnabled"))
        #expect(!jsonString.contains("navy"))
        #expect(!jsonString.contains("textSizePreference"))
        #expect(!jsonString.contains("hasCompletedOnboarding"))
    }

    @Test func offlineAndroidReferenceRestorePreviewSourceMutationProtectionCredentialAndNavigationReset() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )
        let restoreService = BackupRestoreService(
            database: database
        )
        let exportService = BackupExportService(database: database, clock: { HomeFixture.now })

        // Isolated Keychain credential + device-local preferences before restore.
        let credService = "com.cydoniancitizen.bingee.test.m34.cred.\(UUID().uuidString)"
        let tokenStore = KeychainTokenStore(service: credService, account: "token")
        let sentinelToken = "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.signature1234567890"
        try tokenStore.saveToken(sentinelToken)
        defer { try? tokenStore.deleteToken() }

        let (settingsStore, suite) = try await MainActor.run { try makeIsolatedSettingsStore() }
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await MainActor.run {
            #expect(!settingsStore.navy)
            settingsStore.navy = true
            settingsStore.localNotificationsEnabled = true
            settingsStore.textSizePreference = .large
            settingsStore.hasCompletedOnboarding = true
        }

        // Copy sealed genuine Android full v4 backup to a mutable temp path.
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let mutableSourceURL = tempDir.appendingPathComponent("android-full.json")
        try FileManager.default.copyItem(at: Self.androidFullReferenceURL(), to: mutableSourceURL)

        let beforeCoords = try await database.coordinationState()
        let beforeNorthbound = try await store.mediaDetailsSnapshot(
            for: MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "1")!)
        )
        #expect(beforeNorthbound != nil)

        // 1. Prepare import via BackupFileAccessCoordinator -> ZERO database mutation during preview!
        let plan = try await BackupFileAccessCoordinator.prepareImport(from: mutableSourceURL, using: restoreService) {
            url, read in
            read(url)
            try Data("REPLACED AT ACCESSOR EXIT".utf8).write(to: url, options: .atomic)
        }
        #expect(plan.preview.sourceVersion == 4)
        #expect((try await database.coordinationState()) == beforeCoords)
        let stillNorthbound = try await store.mediaDetailsSnapshot(
            for: MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "1")!)
        )
        #expect(stillNorthbound?.metadata.title.string == "Northbound")

        // 2. Corrupt and delete the source file AFTER preview (IA-01: immutable plan never rereads source!).
        try Data("CORRUPTED AFTER PREVIEW".utf8).write(to: mutableSourceURL)
        try FileManager.default.removeItem(at: mutableSourceURL)

        // 3. Setup deep ShellNavigation state across tabs, then apply confirmed restore.
        var nav = ShellNavigation()
        nav.receive(beforeCoords.generation)
        nav.tab = .personal
        nav.personal = [.settings, .settingsBackupRestore]
        nav.home = [.title(beforeNorthbound!.primaryReference, "Northbound")]

        let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
        var edits = store.observePreferenceEdits().makeAsyncIterator()
        let beforeRestore = try #require(try await edits.next())
        let outcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
        guard case .committed(let summary) = outcome else {
            Issue.record("Expected committed restore outcome, got \(outcome)")
            return
        }

        let restored = try await store.portablePreferences()
        let member = try #require(try await store.memberReferences().first)
        await #expect(throws: PersistenceError.staleGeneration) {
            try await store.removeFromLibrary(reference: member, expecting: beforeRestore.fence)
        }
        let writes = PreferenceWrites()
        await writes.enqueue(beforeRestore, error: .constant(nil)) {
            try await store.setTheme(restored.theme == .dark ? .light : .dark, expecting: $0)
        }
        await writes.enqueue(beforeRestore, error: .constant(nil)) {
            try await store.setLanguage(restored.language == .english ? .italian : .english, expecting: $0)
        }
        await writes.enqueue(beforeRestore, error: .constant(nil)) {
            try await store.setHideEpisodeSpoilers(!restored.hideEpisodeSpoilers, expecting: $0)
        }
        await writes.enqueue(beforeRestore, error: .constant(nil)) {
            try await store.setNotificationPreferences(movieReleases: !restored.notifyMovieReleases, expecting: $0)
        }
        _ = await writes.tail?.value
        #expect(try await store.membership(for: member) != nil)
        #expect(try await store.portablePreferences() == restored)

        // 4. Navigation invalidation on new even restore generation.
        nav.receive(summary.committedGeneration)
        #expect(nav.generation == summary.committedGeneration)
        #expect(nav.home.isEmpty && nav.personal.isEmpty && nav.search.isEmpty && nav.tab == .home)

        // 5. Keychain token and device-local settings survived untouched!
        #expect(try tokenStore.readToken() == sentinelToken)
        await MainActor.run {
            #expect(settingsStore.localNotificationsEnabled == true)
            #expect(settingsStore.navy)
            #expect(settingsStore.textSizePreference == .large)
            #expect(settingsStore.hasCompletedOnboarding == true)
        }

        // 6. Restored Android media is immediately available offline via MediaDetailsSnapshot and Collections!
        let collections = try await store.collectionsSnapshot()
        let allRestoredItems = collections.watching + collections.watchLater + collections.watched + collections.favorites + collections.abandoned
        #expect(!allRestoredItems.isEmpty)
        let firstRestored = try #require(allRestoredItems.first)
        let restoredDetails = try #require(try await store.mediaDetailsSnapshot(for: firstRestored.primaryReference))
        #expect(restoredDetails.metadata.title == firstRestored.title)

        // 7. Re-consuming the already-committed plan is rejected cleanly.
        await #expect(throws: BackupRestoreFailure.planAlreadyConsumed(plan.id)) {
            _ = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
        }

        // 8. Edit restored personal facts and export canonically again (verifying no credentials leak & temp cleanup).
        _ = try await store.setRating(10, for: firstRestored.primaryReference, expecting: restoredDetails.writeFence)
        let exportedURL = tempDir.appendingPathComponent("re-exported.json")
        let fileExport = try await exportService.exportV4(to: exportedURL)
        #expect(fileExport.byteCount > 0)
        let exportedBytes = try Data(contentsOf: exportedURL)
        let exportedText = try #require(String(data: exportedBytes, encoding: .utf8))
        #expect(!exportedText.contains(sentinelToken))

        // Round-trip the edited export into a fresh database and re-export for independent compare.py verification.
        let freshDB = try AppDatabase.makeDatabase(inMemory: true)
        let freshRestore = BackupRestoreService(database: freshDB)
        let freshExport = BackupExportService(database: freshDB, clock: { HomeFixture.now })
        let freshPlan = try await BackupFileAccessCoordinator.prepareImport(from: exportedURL, using: freshRestore)
        let freshOutcome = try await freshRestore.applyRestore(
            plan: freshPlan,
            confirmation: .confirmReplaceAllPortableData(for: freshPlan)
        )
        #expect(freshOutcome.didCommitDatabaseChanges)
        let roundTripBytes = try await freshExport.testExport().data
        #expect(roundTripBytes == exportedBytes)

        // Verify share-sheet staging cleans up owned temp files cleanly.
        let shareStore = await MainActor.run { BackupTemporaryShareStore() }
        let staged = try await shareStore.stageForShare(using: exportService)
        #expect(FileManager.default.fileExists(atPath: staged.url.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: staged.url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        let protection = (attributes[.protectionKey] as? FileProtectionType)?.rawValue
            ?? attributes[.protectionKey] as? String
        #if targetEnvironment(simulator)
        // The simulator can omit Data Protection metadata.
        #expect(protection == nil || protection == FileProtectionType.complete.rawValue)
        #else
        #expect(protection == FileProtectionType.complete.rawValue)
        #endif
        await MainActor.run { shareStore.cleanup(fileURL: staged.url) }
        #expect(!FileManager.default.fileExists(atPath: staged.url.path))
    }

    @Test func boundedFileProviderFailuresAndCancellation() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let restoreService = BackupRestoreService(database: database)
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Failed file-provider / security-scope / missing-file access throws typed errors without DB mutation.
        let beforeFailureCoords = try await database.coordinationState()
        let missingURL = tempDir.appendingPathComponent("does-not-exist.json")
        do {
            _ = try await BackupFileAccessCoordinator.prepareImport(from: missingURL, using: restoreService)
            Issue.record("Expected missing file to fail import preparation")
        } catch let failure as BackupRestoreFailure {
            guard case .inputRejected(let backupFailure) = failure else {
                Issue.record("Expected .inputRejected for missing file, got \(failure)")
                return
            }
            #expect(backupFailure == .unreadable)
            #expect(!BackupRestoreErrorPresentation.describe(failure, language: .english).isEmpty)
            #expect(!BackupRestoreErrorPresentation.describe(failure, language: .italian).isEmpty)
        }
        let limited = BackupRestoreService(database: database, maxEncodedBytes: 8)
        do {
            _ = try await BackupFileAccessCoordinator.prepareImport(from: Self.androidFullReferenceURL(), using: limited)
            Issue.record("Oversized input accepted")
        } catch BackupRestoreFailure.inputRejected(let failure) {
            guard case .sizeLimitExceeded = failure else { Issue.record("Expected size rejection"); return }
        }
        await #expect(throws: CancellationError.self) {
            let task = Task {
                try await BackupFileAccessCoordinator.prepareImport(from: Self.androidFullReferenceURL(), using: restoreService) {
                    url, read in
                    withUnsafeCurrentTask { $0?.cancel() }
                    read(url)
                }
            }
            _ = try await task.value
        }
        let remoteURL = try #require(URL(string: "https://example.invalid/backup.json"))
        await #expect(throws: BackupFileAccessError.fileProviderUnavailable) {
            _ = try await BackupFileAccessCoordinator.prepareImport(from: remoteURL, using: restoreService)
        }
        #expect((try await database.coordinationState()) == beforeFailureCoords)

    }

    @MainActor
    @Test func localPreviewSwipeDismissCancelsUncommittedPlanAndKeepsCommittedPlan() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? database.close() }
        let service = BackupRestoreService(database: database)
        let fixture = try Self.androidFullReferenceURL()

        var presented: PreparedBackupImportPlan? = try await service.prepareImport(from: fixture)
        let uncommittedID = try #require(presented?.id)
        var committed = false
        let binding = BackupRestoreView.localPreviewBinding(
            plan: Binding(get: { presented }, set: { presented = $0 }),
            isCommitted: { committed },
            restoreService: service
        )

        // Simulate SwiftUI swipe-to-dismiss clearing the sheet binding before onDismiss runs.
        binding.wrappedValue = nil
        #expect(presented == nil)
        for _ in 0..<50 {
            if await service.planStatus(for: uncommittedID) == .cancelled { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await service.planStatus(for: uncommittedID) == .cancelled)

        // A committed plan dismissed by the sheet must stay committed.
        let second = try await service.prepareImport(from: fixture)
        presented = second
        _ = try await service.applyRestore(plan: second, confirmation: .confirmReplaceAllPortableData(for: second))
        committed = true
        binding.wrappedValue = nil
        #expect(presented == nil)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await service.planStatus(for: second.id) == .consumed)
    }
}
