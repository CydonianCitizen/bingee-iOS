import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Typed file-provider / security-scoped access errors surfaced during Files import/export.
enum BackupFileAccessError: Error, Equatable, Sendable {
    case securityScopeDenied
    case fileProviderUnavailable
    case emptyExportData
}

/// Read-only `FileDocument` wrapper for already-validated canonical v3 UTF-8 JSON bytes
/// produced exclusively by `BackupExportService.exportCanonicalV3()`.
/// Never performs JSON serialization or modifies bytes in the presentation layer.
struct BackupExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    static var writableContentTypes: [UTType] { [.json] }

    let data: Data

    init(canonicalV3Data: Data) {
        self.data = canonicalV3Data
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Coordinates security-scoped Files access, `NSFileCoordinator` reading for local and cloud
/// file providers, single-read immutable import plan preparation, and owned temporary share files.
enum BackupFileAccessCoordinator {
    static func defaultExportFileName(exportedAt: PortableInstant, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let day = exportedAt.civilDate(in: timeZone)?.iso8601 ?? "backup"
        return "bingee-backup-\(day).json"
    }

    /// Acquires security-scoped access and coordinates reading `sourceURL` from local or cloud
    /// Files providers, copying into a bounded private temporary buffer or streaming directly
    /// into `BackupRestoreService.prepareImport(from:)` exactly once.
    /// Releases security-scoped access before returning; the resulting immutable plan never rereads `sourceURL`.
    static func prepareImport(
        from sourceURL: URL,
        using restoreService: BackupRestoreService,
        requireSecurityScope: Bool = false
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

        // Coordinate reading with NSFileCoordinator so cloud file providers (iCloud Drive, etc.)
        // materialize the file safely before single bounded acquisition.
        let coordinatedURL = try await coordinateReadURL(for: sourceURL)
        try Task.checkCancellation()
        return try await restoreService.prepareImport(from: coordinatedURL)
    }

    private static func coordinateReadURL(for sourceURL: URL) async throws -> URL {
        guard sourceURL.isFileURL else {
            throw BackupFileAccessError.fileProviderUnavailable
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var coordinatorError: NSError?
                var resolvedURL: URL?
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(readingItemAt: sourceURL, options: [], error: &coordinatorError) { url in
                    resolvedURL = url
                }
                if coordinatorError != nil {
                    continuation.resume(throwing: BackupFileAccessError.fileProviderUnavailable)
                } else if let resolvedURL {
                    continuation.resume(returning: resolvedURL)
                } else {
                    continuation.resume(throwing: BackupFileAccessError.fileProviderUnavailable)
                }
            }
        }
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
        self.stagingDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("com.cydoniancitizen.bingee.share-exports", isDirectory: true)
    }

    /// Exports canonical v3 backup through `BackupExportService` into a newly owned temporary file.
    func stageForShare(
        using exportService: BackupExportService,
        timeZone: TimeZone = .autoupdatingCurrent
    ) async throws -> (url: URL, result: BackupFileExportResult) {
        cleanupAll()
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let uniqueFolder = stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: uniqueFolder, withIntermediateDirectories: true)

        let tempFileName = "bingee-backup-\(CivilDate(epochDay: BackupSystemClock.now().epochSeconds / 86_400)?.iso8601 ?? "export").json"
        let destinationURL = uniqueFolder.appendingPathComponent(tempFileName, isDirectory: false)
        ownedURLs.insert(uniqueFolder)

        do {
            let result = try await exportService.exportCanonicalV3(to: destinationURL)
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
