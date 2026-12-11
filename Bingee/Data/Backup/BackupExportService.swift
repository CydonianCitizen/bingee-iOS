import Darwin
import Foundation
import GRDB
import os

/// Operational headless live backup export service backed by single-snapshot GRDB reads
/// and the canonical compact UTF-8 v3 encoder.
/// Independent of SwiftUI, network access, credentials, and document pickers.
struct BackupExportService: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> PortableInstant
    private let maxEncodedBytes: Int
    private let fileFaultInjector: ExportFileFaultInjector?

    /// Production initializer (zero test-only hooks).
    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) {
        self.database = database
        self.clock = clock
        self.maxEncodedBytes = maxEncodedBytes
        self.fileFaultInjector = nil
    }

    /// Internal initializer with deterministic file-publication fault hook for testing only.
    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        fileFaultInjector: ExportFileFaultInjector?
    ) {
        self.database = database
        self.clock = clock
        self.maxEncodedBytes = maxEncodedBytes
        self.fileFaultInjector = fileFaultInjector
    }

    // MARK: - Live Export Eligibility Evaluation

    /// Dynamically evaluates lossless canonical v3 export eligibility against one consistent
    /// committed GRDB read snapshot (never relying on stale preview flags or separate reads).
    func evaluateExportEligibility() async throws -> BackupExportEligibility {
        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }
        let exportedAt = clock()
        let extracted = try await readConsistentPortableSnapshot()
        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }

        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try BackupGraphValidator.validateForExport(
                extracted.graph,
                exportedAt: exportedAt,
                checkEncodedByteLimit: false
            )
        } catch let failure as BackupFailure {
            throw BackupOperationalExportError.invalidGraph(failure)
        }

        return BackupExportEligibilityEvaluator.evaluate(
            media: snapshot.media,
            seasons: snapshot.seasons,
            episodes: snapshot.episodes,
            preferences: snapshot.preferences,
            counts: snapshot.counts,
            exportedAt: exportedAt,
            extraBlockers: unsupportedProviderBlockers(from: snapshot.exportEligibility),
            checkEncodedByteLimit: true,
            maxEncodedBytes: maxEncodedBytes
        )
    }

    // MARK: - Operational Live Export (Bytes)

    /// Acquires one consistent GRDB read snapshot, evaluates lossless eligibility against that exact
    /// snapshot, and encodes it through the canonical compact UTF-8 v3 writer.
    func exportCanonicalV3() async throws -> BackupExportResult {
        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }
        let exportedAt = clock()
        let (snapshot, generation, revision): (ValidatedBackupSnapshot, Int64, Int64) = try await {
            let extracted = try await readConsistentPortableSnapshot()
            if Task.isCancelled {
                throw BackupOperationalExportError.cancelled
            }
            let validated: ValidatedBackupSnapshot
            do {
                validated = try BackupGraphValidator.validateForExport(
                    extracted.graph,
                    exportedAt: exportedAt,
                    checkEncodedByteLimit: false
                )
            } catch let failure as BackupFailure {
                throw BackupOperationalExportError.invalidGraph(failure)
            }
            return (validated, extracted.generation, extracted.revision)
        }()

        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }

        let bytes: Data
        do {
            bytes = try CanonicalBackupV3Encoder.encode(
                snapshot,
                exportedAt: exportedAt,
                maxEncodedBytes: maxEncodedBytes
            )
        } catch BackupExportError.blocked(let eligibility) {
            throw BackupOperationalExportError.blocked(eligibility)
        } catch BackupExportError.invalidGraph(let failure) {
            throw BackupOperationalExportError.invalidGraph(failure)
        }

        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }

        return BackupExportResult(
            data: bytes,
            exportedAt: exportedAt,
            counts: snapshot.counts,
            favoriteCount: snapshot.favoriteCount,
            preferences: snapshot.preferences,
            snapshotGeneration: generation,
            snapshotRevision: revision
        )
    }

    // MARK: - Safe Atomic File Publication

    /// Exports a consistent snapshot and atomically publishes it to `destinationURL`.
    /// Never overwrites an existing destination file with incomplete, blocked, or invalid bytes,
    /// and cleans up any temporary staging file on failure or cancellation.
    func exportCanonicalV3(to destinationURL: URL) async throws -> BackupFileExportResult {
        guard destinationURL.isFileURL else {
            throw BackupOperationalExportError.invalidDestinationURL("Destination URL must be a local file URL.")
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDirectory),
           isDirectory.boolValue
        {
            throw BackupOperationalExportError.invalidDestinationURL("Destination URL points to a directory.")
        }

        // Complete snapshot read, validation, eligibility check, and canonical encoding BEFORE touching destination.
        let exported = try await exportCanonicalV3()
        if Task.isCancelled {
            throw BackupOperationalExportError.cancelled
        }

        let parentDirectory = destinationURL.deletingLastPathComponent()
        let tempFileName = ".\(destinationURL.lastPathComponent).bingee-export-\(UUID().uuidString).tmp"
        let tempURL = parentDirectory.appendingPathComponent(tempFileName, isDirectory: false)

        var published = false
        var tempCreated = false
        defer {
            if tempCreated && !published {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        do {
            try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)

            let fd = Darwin.open(tempURL.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard fd >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            tempCreated = true

            var closed = false
            defer {
                if !closed {
                    _ = Darwin.close(fd)
                }
            }

            try writeAllBytes(exported.data, to: fd)

            if Task.isCancelled {
                throw BackupOperationalExportError.cancelled
            }

            guard Darwin.fsync(fd) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            guard Darwin.close(fd) == 0 else {
                closed = true
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            closed = true

            if let fileFaultInjector {
                try fileFaultInjector.trigger(.afterTempWriteBeforePublish, tempURL: tempURL)
            }
            if Task.isCancelled {
                throw BackupOperationalExportError.cancelled
            }

            // Atomic same-directory rename replaces any existing destination in a single kernel operation.
            guard Darwin.rename(tempURL.path, destinationURL.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            published = true
        } catch let exportError as BackupOperationalExportError {
            throw exportError
        } catch is CancellationError {
            throw BackupOperationalExportError.cancelled
        } catch {
            throw BackupOperationalExportError.filePublicationFailed(BackupStorageErrorDetail(error: error))
        }

        return BackupFileExportResult(
            destinationURL: destinationURL,
            byteCount: exported.data.count,
            exportedAt: exported.exportedAt,
            counts: exported.counts,
            favoriteCount: exported.favoriteCount,
            snapshotGeneration: exported.snapshotGeneration,
            snapshotRevision: exported.snapshotRevision
        )
    }

    // MARK: - Helpers

    private struct ExtractedSnapshot: Sendable {
        let graph: PortableBackupGraph
        let generation: Int64
        let revision: Int64
    }

    private func readConsistentPortableSnapshot() async throws -> ExtractedSnapshot {
        let cancelState = OSAllocatedUnfairLock(initialState: Task.isCancelled)
        let isCancelled: @Sendable () -> Bool = { cancelState.withLock { $0 } }

        do {
            return try await withTaskCancellationHandler {
                try await database.read { db in
                    if isCancelled() { throw CancellationError() }
                    guard let stateRow = try Row.fetchOne(
                        db,
                        sql: "SELECT generation, revision FROM restore_state WHERE singleton = 1"
                    ) else {
                        throw PersistenceError.invalidRecord
                    }
                    let generation: Int64 = stateRow[0]
                    let revision: Int64 = stateRow[1]
                    let graph = try PortableStore.extractPortableGraph(db, isCancelled: isCancelled)
                    return ExtractedSnapshot(graph: graph, generation: generation, revision: revision)
                }
            } onCancel: {
                cancelState.withLock { $0 = true }
            }
        } catch is CancellationError {
            throw BackupOperationalExportError.cancelled
        } catch {
            throw BackupOperationalExportError.databaseReadFailed(BackupStorageErrorDetail(error: error))
        }
    }

    private func unsupportedProviderBlockers(
        from eligibility: BackupExportEligibility
    ) -> [BackupExportBlockingReason] {
        eligibility.blockingReasons.filter {
            if case .unsupportedExternalProvider = $0 { return true }
            return false
        }
    }

    private func writeAllBytes(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                if Task.isCancelled {
                    throw CancellationError()
                }
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
                }
                offset += written
                remaining -= written
            }
        }
    }
}
