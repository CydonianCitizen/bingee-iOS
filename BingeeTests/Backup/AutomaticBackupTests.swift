import Foundation
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
struct AutomaticBackupTests {
    @MainActor private struct Fixture {
        let database: AppDatabase
        let settings: AppSettingsStore
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("auto-\(UUID().uuidString)")
        let now: OSAllocatedUnfairLock<PortableInstant>
        let backup: AutomaticBackup

        init() throws {
            let database = try AppDatabase.makeDatabase(inMemory: true)
            let settings = AppSettingsStore(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
            let now = OSAllocatedUnfairLock(initialState: HomeFixture.now)
            self.database = database
            self.settings = settings
            self.now = now
            let clock: @Sendable () -> PortableInstant = { now.withLock { $0 } }
            backup = AutomaticBackup(database: database, exportService: BackupExportService(database: database, clock: clock),
                                     settings: settings, directory: directory, clock: clock, timeZone: { HomeFixture.zone })
        }

        func advance(days: Int64) {
            now.withLock { $0 = PortableInstant(epochSeconds: $0.epochSeconds + days * 86_400, nanoseconds: 0)! }
        }

        var files: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        }
    }

    @Test func copiesFollowTheChosenIntervalAndKeepOnlyTheLatest() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try await HomeFixture.seed(f.database)
        await f.backup.runIfDue()
        #expect(f.files.isEmpty && f.backup.latest == nil)

        f.backup.frequency = .weekly
        await f.backup.runIfDue()
        let first = try #require(f.backup.latest)
        #expect(first.day == HomeFixture.day && f.files.count == 1)
        let document = try BackupV4Decoder.decode(data: Data(contentsOf: first.url))
        #expect(!document.movies.isEmpty && !document.series.isEmpty)

        f.advance(days: 6)
        await f.backup.runIfDue()
        #expect(f.files.count == 1)
        f.advance(days: 1)
        await f.backup.runIfDue()
        #expect(f.files.count == 2)

        // Other files in the visible folder belong to the user.
        try Data("mine".utf8).write(to: f.directory.appendingPathComponent("bingee-backup-2020-01-01.json"))
        f.backup.frequency = .daily
        for _ in 0..<6 {
            f.advance(days: 1)
            await f.backup.runIfDue()
        }
        #expect(f.files.count == AutomaticBackup.keptCopies + 1)
        #expect(f.files.contains("bingee-backup-2020-01-01.json"))
        #expect(!f.files.contains(first.url.lastPathComponent))
        #expect(!f.backup.failed)

        f.backup.frequency = nil
        f.advance(days: 60)
        await f.backup.runIfDue()
        #expect(f.files.count == AutomaticBackup.keptCopies + 1)
    }

    @Test func thirtyDayIntervalCrossesFebruary() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try await HomeFixture.seed(f.database)
        f.now.withLock { $0 = PortableInstant(iso8601: "2026-02-01T12:00:00Z")! }
        f.backup.frequency = .monthly
        await f.backup.runIfDue()
        f.advance(days: 29)
        await f.backup.runIfDue()
        #expect(f.files.count == 1)
        f.advance(days: 1)
        await f.backup.runIfDue()
        #expect(f.files.count == 2 && f.backup.latest?.day.iso8601 == "2026-03-03")
    }

    @Test func emptyCollectionNeverReplacesCopiesAndOffersRecovery() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        f.backup.frequency = .daily
        await f.backup.runIfDue()
        #expect(f.files.isEmpty && !f.backup.failed)
        #expect(await !f.backup.canRecoverEmptyCollection())

        try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: f.directory.appendingPathComponent("bingee-auto-backup-2020-01-01.json"))
        await f.backup.runIfDue()
        #expect(f.files == ["bingee-auto-backup-2020-01-01.json"])
        #expect(await f.backup.canRecoverEmptyCollection())
        try await HomeFixture.seed(f.database)
        #expect(await !f.backup.canRecoverEmptyCollection())
    }

    @Test func emptyNamedListIsBackedUp() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = PersonalTrackingStore(database: f.database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        _ = try await store.createList(name: CustomListName("Synthetic")!, expecting: store.customLists().fence)
        f.backup.frequency = .daily
        await f.backup.runIfDue()
        let file = try #require(f.backup.latest?.url)
        let doc = try BackupV4Decoder.decode(data: Data(contentsOf: file))
        #expect(doc.lists.map(\.name) == ["Synthetic"])
    }

    @Test func disablingDuringExportPreventsPublication() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try await HomeFixture.seed(f.database)
        let signal = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let hook = ExportFileFaultInjector { _, _ in
            signal.continuation.yield()
            _ = gate.wait(timeout: .now() + 10)
        }
        let backup = AutomaticBackup(database: f.database,
            exportService: BackupExportService(database: f.database, fileFaultInjector: hook),
            settings: f.settings, directory: f.directory, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        backup.frequency = .daily
        let run = Task { await backup.runIfDue() }
        for await _ in signal.stream { break }
        backup.frequency = nil
        gate.signal()
        await run.value
        #expect(f.files.isEmpty && !backup.failed && backup.latest == nil)
    }

    @Test func rotationLeavesUserEntriesAlone() async throws {
        let f = try Fixture()
        let files = FileManager.default
        defer { try? files.removeItem(at: f.directory) }
        try await HomeFixture.seed(f.database)
        func url(_ day: String) -> URL {
            f.directory.appendingPathComponent("bingee-auto-backup-2000-01-\(day).json")
        }
        try files.createDirectory(at: url("01"), withIntermediateDirectories: true)
        let marker = url("01").appendingPathComponent("synthetic.txt")
        try Data("Synthetic".utf8).write(to: marker)
        try Data("User file".utf8).write(to: url("02"))
        try files.createSymbolicLink(at: url("03"), withDestinationURL: url("02"))
        f.backup.frequency = .daily
        for _ in 0...AutomaticBackup.keptCopies {
            await f.backup.runIfDue()
            f.advance(days: 1)
        }
        #expect(f.files.count == AutomaticBackup.keptCopies + 3)
        #expect(files.fileExists(atPath: marker.path))
        #expect(try Data(contentsOf: url("02")) == Data("User file".utf8))
        #expect(try files.destinationOfSymbolicLink(atPath: url("03").path) == url("02").path)
    }
}
