import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Typed file-provider / security-scoped access errors surfaced during Files import/export.
enum BackupFileAccessError: Error, Equatable, Sendable {
    case securityScopeDenied
    case fileProviderUnavailable
    case emptyExportData
}

struct BackupExportDocument: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { SentTransferredFile($0.url) }
    }
}

/// Coordinates security-scoped Files access, `NSFileCoordinator` reading for local and cloud
/// file providers, single-read immutable import plan preparation, and owned temporary share files.
enum BackupFileAccessCoordinator {
    static func defaultExportFileName(exportedAt: PortableInstant, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let day = exportedAt.civilDate(in: timeZone)?.iso8601 ?? "backup"
        return "bingee-backup-\(day).json"
    }

    @concurrent
    static func prepareImport(
        from sourceURL: URL,
        using restoreService: BackupRestoreService,
        requireSecurityScope: Bool = false,
        personalBackup: Bool = false,
        coordinate: @Sendable (URL, (URL) -> Void) throws -> Void = coordinateRead
    ) async throws -> PreparedBackupImportPlan {
        try Task.checkCancellation()

        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        if requireSecurityScope && !didStartAccessing {
            throw BackupFileAccessError.securityScopeDenied
        }

        guard sourceURL.isFileURL else { throw BackupFileAccessError.fileProviderUnavailable }
        var result: Result<Data, Error>?
        try coordinate(sourceURL) { url in
            result = Result {
                let limit = personalBackup ? BackupV4Limits.maxBackupBytes : restoreService.maxEncodedBytes
                return try BackupInputReader.acquire(fileURL: url, ceiling: limit, maxBytes: limit,
                                              isCancelled: { Task.isCancelled })
            }
        }
        try Task.checkCancellation()
        guard let result else { throw BackupFileAccessError.fileProviderUnavailable }
        do {
            if personalBackup { return try await restoreService.preparePersonalImport(data: result.get()) }
            return try await restoreService.prepareImport(data: result.get())
        } catch let failure as BackupFailure {
            throw BackupRestoreFailure.inputRejected(failure)
        }
    }

    private static func coordinateRead(_ url: URL, read: (URL) -> Void) throws {
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error, byAccessor: read)
        if error != nil { throw BackupFileAccessError.fileProviderUnavailable }
    }
}

/// Manages owned temporary `.json` export files staged for the iOS Share Sheet,
/// guaranteeing cleanup on dismissal, replacement, or view teardown.
@MainActor
final class BackupTemporaryShareStore {
    private let fileManager: FileManager
    private let stagingDirectory: URL
    private var ownedURLs: Set<URL> = []

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.stagingDirectory = Self.directory(in: fileManager.temporaryDirectory)
    }

    private nonisolated static func directory(in root: URL) -> URL {
        root.appendingPathComponent("com.cydoniancitizen.bingee.share-exports", isDirectory: true)
    }

    // Run once before any scene can stage a share. Give external readers a full day.
    @concurrent
    static func sweepExpired(in root: URL = FileManager.default.temporaryDirectory, now: Date = Date()) async {
        let manager = FileManager.default
        let directory = directory(in: root)
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let folders = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for folder in folders {
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  info.isDirectory == true, info.isSymbolicLink == false,
                  let date = info.contentModificationDate, now.timeIntervalSince(date) >= 86_400,
                  let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
                  files.allSatisfy({ file in
                      let name = file.lastPathComponent
                      guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
                      let stem = file.deletingPathExtension().lastPathComponent
                      if name.hasPrefix("bingee-backup-"), file.pathExtension == "json" {
                          let date = String(stem.dropFirst("bingee-backup-".count))
                          return date == "backup" || date == "export" || CivilDate(iso8601: date) != nil
                      }
                      return name.hasPrefix(".bingee-export-") && file.pathExtension == "tmp" &&
                          UUID(uuidString: String(stem.dropFirst(".bingee-export-".count))) != nil
                  })
            else { continue }
            try? manager.removeItem(at: folder)
        }
    }

    /// Exports streaming v4 backup through `BackupExportService` into a newly owned temporary file.
    func stageForShare(
        using exportService: BackupExportService,
        timeZone: TimeZone = .autoupdatingCurrent
    ) async throws -> (url: URL, result: BackupV4ExportSummary) {
        cleanupAll()
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let uniqueFolder = stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: uniqueFolder, withIntermediateDirectories: false,
                                        attributes: [.protectionKey: FileProtectionType.complete])

        let tempFileName = "bingee-backup-\(CivilDate(epochDay: BackupSystemClock.now().epochSeconds / 86_400)?.iso8601 ?? "export").json"
        let destinationURL = uniqueFolder.appendingPathComponent(tempFileName, isDirectory: false)
        ownedURLs.insert(uniqueFolder)

        do {
            let result = try await exportService.exportV4(to: destinationURL)
            try fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destinationURL.path)
            let finalName = BackupFileAccessCoordinator.defaultExportFileName(exportedAt: result.exportedAt, timeZone: timeZone)
            let finalURL = uniqueFolder.appendingPathComponent(finalName, isDirectory: false)
            if finalURL != destinationURL {
                try? fileManager.removeItem(at: finalURL)
                try fileManager.moveItem(at: destinationURL, to: finalURL)
                return (finalURL, result)
            }
            return (destinationURL, result)
        } catch {
            cleanup(folderURL: uniqueFolder)
            throw error
        }
    }

    func cleanup(fileURL: URL) {
        cleanup(folderURL: fileURL.deletingLastPathComponent())
    }

    func cleanupAll() {
        for folder in ownedURLs {
            try? fileManager.removeItem(at: folder)
        }
        ownedURLs.removeAll()
    }

    private func cleanup(folderURL: URL) {
        if ownedURLs.remove(folderURL) != nil {
            try? fileManager.removeItem(at: folderURL)
        }
    }
}
