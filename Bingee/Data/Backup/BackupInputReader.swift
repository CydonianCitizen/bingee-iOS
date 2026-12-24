import Foundation

/// Incremental byte source for deterministic bounded input acquisition in production and tests.
protocol BackupByteSource: Sendable {
    /// Reads up to `maxBytes` bytes. Returns an empty `Data` on EOF.
    mutating func readChunk(maxBytes: Int) throws -> Data
}

/// Bounded input acquisition and strict RFC 3629 UTF-8 validation.
enum BackupInputReader {
    // Read one sentinel byte only when the remaining budget is below a chunk.
    private static func requestSize(remaining: Int, chunkSize: Int) throws -> Int {
        guard remaining >= 0 else {
            throw BackupV4Error.limitExceeded("Negative byte limit")
        }
        let size = min(max(1, chunkSize), BackupV4Limits.maxBackupBytes)
        return remaining < size ? remaining + 1 : size
    }

    /// Acquires bounded raw bytes from a custom byte source, enforcing `maxBytes` on actual bytes read.
    static func acquire<Source: BackupByteSource>(
        from source: inout Source,
        maxBytes: Int = BackupV4Limits.maxBackupBytes,
        chunkSize: Int = 65_536,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        try acquireChunks(
            maxBytes: maxBytes,
            chunkSize: chunkSize,
            isCancelled: isCancelled
        ) { requestSize in
            try source.readChunk(maxBytes: requestSize)
        }
    }

    /// Acquires bounded raw bytes from a local file URL, enforcing `maxBytes` on actual bytes read
    /// rather than relying solely on file metadata.
    static func acquire(
        fileURL: URL,
        ceiling: Int = BackupV4Limits.maxBackupBytes,
        maxBytes: Int = BackupV4Limits.maxBackupBytes,
        chunkSize: Int = 65_536,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        guard fileURL.isFileURL else {
            throw BackupV4Error.unreadable
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            throw BackupV4Error.unreadable
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            throw BackupV4Error.unreadable
        }
        defer { try? handle.close() }

        let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return try acquireChunks(
            maxBytes: maxBytes,
            chunkSize: chunkSize,
            initialCapacity: fileSize,
            ceiling: ceiling,
            isCancelled: isCancelled
        ) { requestSize in
            try handle.read(upToCount: requestSize) ?? Data()
        }
    }

    private static func acquireChunks(
        maxBytes: Int,
        chunkSize: Int,
        initialCapacity: Int = 0,
        ceiling: Int = BackupV4Limits.maxBackupBytes,
        isCancelled: () -> Bool,
        readNextChunk: (Int) throws -> Data
    ) throws -> Data {
        let effectiveMaxBytes = min(maxBytes, ceiling)
        var buffer = Data()
        if initialCapacity > 0, initialCapacity <= effectiveMaxBytes {
            buffer.reserveCapacity(initialCapacity)
        }
        var totalRead = 0

        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let size = try requestSize(remaining: effectiveMaxBytes - totalRead, chunkSize: chunkSize)
            let chunk: Data
            do {
                chunk = try readNextChunk(size)
            } catch is CancellationError {
                throw CancellationError()
            } catch let failure as BackupV4Error {
                throw failure
            } catch {
                throw BackupV4Error.unreadable
            }

            if chunk.isEmpty {
                break
            }

            let (nextTotal, overflow) = totalRead.addingReportingOverflow(chunk.count)
            if overflow || nextTotal > effectiveMaxBytes {
                throw BackupV4Error.sizeLimitExceeded(actual: nextTotal, limit: effectiveMaxBytes)
            }
            buffer.append(chunk)
            totalRead = nextTotal
        }

        return buffer
    }

    /// Async cooperative-cancellation wrapper for file acquisition.
    static func acquireAsync(
        fileURL: URL,
        maxBytes: Int = BackupV4Limits.maxBackupBytes,
        chunkSize: Int = 65_536
    ) async throws -> Data {
        try Task.checkCancellation()
        return try acquire(
            fileURL: fileURL,
            maxBytes: maxBytes,
            chunkSize: chunkSize,
            isCancelled: { Task.isCancelled }
        )
    }

    /// Strict RFC 3629 UTF-8 validation directly over raw bytes without allocating a `String` copy.
    /// Rejects overlong sequences, encoded UTF-16 surrogates (U+D800–U+DFFF), code points > U+10FFFF,
    /// truncated multibyte sequences, stray continuation bytes, and invalid lead bytes.
    static func validateUTF8(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        let count = bytes.count
        var i = 0
        guard let base = bytes.baseAddress else { return }

        while i < count {
            if i.isMultiple(of: 65_536) { try Task.checkCancellation() }
            // Fast-path 8 ASCII bytes at a time when aligned/within bounds.
            while i + 8 <= count {
                var word: UInt64 = 0
                withUnsafeMutableBytes(of: &word) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(start: base + i, count: 8))
                }
                if (word & 0x8080_8080_8080_8080) == 0 {
                    i += 8
                } else {
                    break
                }
            }
            if i >= count { break }

            let b0 = base[i]
            if b0 < 0x80 {
                i += 1
                continue
            }

            if b0 >= 0xC2 && b0 <= 0xDF {
                guard i + 1 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                guard (b1 & 0xC0) == 0x80 else { throw BackupV4Error.invalidUTF8 }
                i += 2
            } else if b0 == 0xE0 {
                guard i + 2 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                guard b1 >= 0xA0 && b1 <= 0xBF, (b2 & 0xC0) == 0x80 else { throw BackupV4Error.invalidUTF8 }
                i += 3
            } else if (b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF) {
                guard i + 2 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { throw BackupV4Error.invalidUTF8 }
                i += 3
            } else if b0 == 0xED {
                guard i + 2 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                // Reject UTF-16 surrogates U+D800...U+DFFF (0xED 0xA0...0xBF).
                guard b1 >= 0x80 && b1 <= 0x9F, (b2 & 0xC0) == 0x80 else { throw BackupV4Error.invalidUTF8 }
                i += 3
            } else if b0 == 0xF0 {
                guard i + 3 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                guard b1 >= 0x90 && b1 <= 0xBF,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw BackupV4Error.invalidUTF8 }
                i += 4
            } else if b0 >= 0xF1 && b0 <= 0xF3 {
                guard i + 3 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                guard (b1 & 0xC0) == 0x80,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw BackupV4Error.invalidUTF8 }
                i += 4
            } else if b0 == 0xF4 {
                guard i + 3 < count else { throw BackupV4Error.invalidUTF8 }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                // Reject code points > U+10FFFF (0xF4 0x90...0xBF).
                guard b1 >= 0x80 && b1 <= 0x8F,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw BackupV4Error.invalidUTF8 }
                i += 4
            } else {
                throw BackupV4Error.invalidUTF8
            }
        }
    }

}
