import Darwin
import Foundation
import Observation

enum AutomaticBackupFrequency: String, CaseIterable, Sendable {
    case daily, weekly, monthly

    var days: Int64 {
        switch self {
        case .daily: 1
        case .weekly: 7
        case .monthly: 30
        }
    }
}

/// Periodic JSON v4 copies in the app's Documents folder. Unlike the database, that folder is
/// visible in Files and included in the device backup, so the copies survive a lost phone.
@MainActor
@Observable
final class AutomaticBackup {
    static let keptCopies = 5
    nonisolated private static let marker = "com.cydoniancitizen.bingee.automatic-backup"
    private static let prefix = "bingee-auto-backup-"

    struct Copy: Equatable, Sendable {
        let url: URL
        let day: CivilDate
        var isManaged: Bool {
            getxattr(url.path, AutomaticBackup.marker, nil, 0, 0, XATTR_NOFOLLOW) == 0
        }
    }

    private(set) var latest: Copy?
    private(set) var failed = false
    @ObservationIgnored private var running: Task<Void, Never>?
    private let database: AppDatabase
    private let exportService: BackupExportService
    private let settings: AppSettingsStore
    private let directory: URL
    private let clock: @Sendable () -> PortableInstant
    private let timeZone: @Sendable () -> TimeZone

    init(database: AppDatabase, exportService: BackupExportService, settings: AppSettingsStore, directory: URL,
         clock: @escaping @Sendable () -> PortableInstant, timeZone: @escaping @Sendable () -> TimeZone) {
        self.database = database
        self.exportService = exportService
        self.settings = settings
        self.directory = directory
        self.clock = clock
        self.timeZone = timeZone
        latest = copies().first
    }

    var frequency: AutomaticBackupFrequency? {
        get { settings.automaticBackup }
        set {
            settings.automaticBackup = newValue
            if newValue == nil {
                running?.cancel()
                failed = false
            }
        }
    }

    /// Writes a copy when the chosen interval has passed. Simultaneous requests share one export.
    func runIfDue() async {
        while let running {
            await running.value
            if !running.isCancelled { return }
        }
        guard frequency != nil else { return }
        let task = Task {
            defer { running = nil }
            await run()
        }
        running = task
        await task.value
    }

    /// After moving to a new phone the database starts empty while the copies are already there.
    func canRecoverEmptyCollection() async -> Bool {
        latest = copies().first
        guard latest != nil else { return false }
        guard let contents = try? await database.read(BackupContentsSummary.fetch) else { return false }
        return contents.titles + contents.lists == 0
    }

    private func run() async {
        latest = copies().first
        guard let frequency = settings.automaticBackup, let today = clock().civilDate(in: timeZone()) else { return }
        if let day = latest?.day, (0..<frequency.days).contains(today.epochDay - day.epochDay) { return }
        let files = FileManager.default
        let staging = files.temporaryDirectory.appendingPathComponent("bingee-auto-\(UUID().uuidString).json")
        defer { try? files.removeItem(at: staging) }
        do {
            let summary = try await exportService.exportV4(to: staging)
            try Task.checkCancellation()
            guard settings.automaticBackup == frequency else { return }
            // An empty collection must never push out the copies it could be recovered from.
            guard summary.movieCount + summary.seriesCount + summary.listCount > 0 else { return }
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(Self.prefix + today.iso8601 + ".json")
            // Files is user-writable. Never replace an existing entry or recursively remove a directory.
            guard setxattr(staging.path, Self.marker, nil, 0, 0, XATTR_NOFOLLOW) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try files.moveItem(at: staging, to: destination)
            let previous = copies().filter { $0.day != today && $0.isManaged }
            for old in previous.dropFirst(Self.keptCopies - 1) {
                guard unlink(old.url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            }
            failed = false
        } catch {
            failed = !Task.isCancelled && !(error is CancellationError)
        }
        latest = copies().first
    }

    /// Newest first. Any other file the user keeps in the folder is ignored.
    private func copies() -> [Copy] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url -> Copy? in
            let name = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "json", name.hasPrefix(Self.prefix),
                  let day = CivilDate(iso8601: String(name.dropFirst(Self.prefix.count))),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false else { return nil }
            return Copy(url: url, day: day)
        }.sorted { $0.day > $1.day }
    }
}
