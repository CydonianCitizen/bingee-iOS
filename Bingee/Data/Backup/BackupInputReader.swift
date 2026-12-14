import Foundation

/// Incremental byte source for deterministic bounded input acquisition in production and tests.
protocol BackupByteSource: Sendable {
    /// Reads up to `maxBytes` bytes. Returns an empty `Data` on EOF.
    mutating func readChunk(maxBytes: Int) throws -> Data
}

/// In-memory byte source that delivers bounded chunks deterministically.
struct MemoryBackupByteSource: BackupByteSource {
    private let data: Data
    private var cursor: Data.Index

    init(_ data: Data) {
        self.data = data
        cursor = data.startIndex
    }

    mutating func readChunk(maxBytes: Int) throws -> Data {
        guard maxBytes > 0, cursor < data.endIndex else { return Data() }
        let end = cursor + min(maxBytes, data.endIndex - cursor)
        let chunk = data[cursor..<end]
        cursor = end
        return Data(chunk)
    }
}

/// Bounded input acquisition and strict RFC 3629 UTF-8 validation.
enum BackupInputReader {
    /// Acquires bounded raw bytes from an in-memory `Data` value and validates UTF-8 strictly.
    static func acquire(
        data: Data,
        maxBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> Data {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        guard data.count <= effectiveMaxBytes else {
            throw BackupFailure(
                category: .tooLarge,
                stage: .acquisition,
                code: .byteLimitExceeded,
                detail: "Input exceeds maximum allowed size of \(effectiveMaxBytes) bytes."
            )
        }
        try validateUTF8(data)
        return data
    }

    // Read one sentinel byte only when the remaining budget is below a chunk.
    private static func requestSize(remaining: Int, chunkSize: Int) throws -> Int {
        guard remaining >= 0 else {
            throw BackupFailure(
                category: .tooLarge, stage: .acquisition, code: .byteLimitExceeded,
                detail: "Negative input byte limit."
            )
        }
        let size = min(max(1, chunkSize), BackupLimits.maxEncodedBytes)
        return remaining < size ? remaining + 1 : size
    }

    /// Acquires bounded raw bytes from a custom byte source, enforcing `maxBytes` on actual bytes read.
    static func acquire<Source: BackupByteSource>(
        from source: inout Source,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        var buffer = Data()
        var totalRead = 0

        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let requestSize = try requestSize(remaining: effectiveMaxBytes - totalRead, chunkSize: chunkSize)
            let chunk: Data
            do {
                chunk = try source.readChunk(maxBytes: requestSize)
            } catch is CancellationError {
                throw CancellationError()
            } catch let failure as BackupFailure {
                throw failure
            } catch {
                throw BackupFailure(
                    category: .unreadable,
                    stage: .acquisition,
                    code: .fileUnreadable,
                    detail: "Failed to read backup input stream."
                )
            }

            if chunk.isEmpty {
                break
            }

            let (nextTotal, overflow) = totalRead.addingReportingOverflow(chunk.count)
            if overflow || nextTotal > effectiveMaxBytes {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .acquisition,
                    code: .byteLimitExceeded,
                    detail: "Input exceeds maximum allowed size of \(effectiveMaxBytes) bytes."
                )
            }
            buffer.append(chunk)
            totalRead = nextTotal
        }

        try validateUTF8(buffer)
        return buffer
    }

    /// Acquires bounded raw bytes from a local file URL, enforcing `maxBytes` on actual bytes read
    /// rather than relying solely on file metadata.
    static func acquire(
        fileURL: URL,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        guard fileURL.isFileURL else {
            throw BackupFailure(
                category: .unreadable,
                stage: .acquisition,
                code: .fileUnreadable,
                detail: "Backup input URL is not a file URL."
            )
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            throw BackupFailure(
                category: .unreadable,
                stage: .acquisition,
                code: .fileUnreadable,
                detail: "Backup file does not exist or is a directory."
            )
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            throw BackupFailure(
                category: .unreadable,
                stage: .acquisition,
                code: .fileUnreadable,
                detail: "Unable to open backup file for reading."
            )
        }
        defer { try? handle.close() }

        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        var buffer = Data()
        if let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
           fileSize > 0, fileSize <= effectiveMaxBytes
        {
            buffer.reserveCapacity(fileSize)
        }
        var totalRead = 0

        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let requestSize = try requestSize(remaining: effectiveMaxBytes - totalRead, chunkSize: chunkSize)
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: requestSize)
            } catch {
                throw BackupFailure(
                    category: .unreadable,
                    stage: .acquisition,
                    code: .fileUnreadable,
                    detail: "I/O error while reading backup file."
                )
            }
            guard let chunk, !chunk.isEmpty else {
                break
            }

            let (nextTotal, overflow) = totalRead.addingReportingOverflow(chunk.count)
            if overflow || nextTotal > effectiveMaxBytes {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .acquisition,
                    code: .byteLimitExceeded,
                    detail: "Input exceeds maximum allowed size of \(effectiveMaxBytes) bytes."
                )
            }
            buffer.append(chunk)
            totalRead = nextTotal
        }

        try validateUTF8(buffer)
        return buffer
    }

    /// Async cooperative-cancellation wrapper for file acquisition.
    static func acquireAsync(
        fileURL: URL,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes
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
    static func validateUTF8(_ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            try validateUTF8(bytes)
        }
    }

    static func validateUTF8(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        let count = bytes.count
        var i = 0
        guard let base = bytes.baseAddress else { return }

        while i < count {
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
                guard i + 1 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                guard (b1 & 0xC0) == 0x80 else { throw invalidUTF8Error(at: i) }
                i += 2
            } else if b0 == 0xE0 {
                guard i + 2 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                guard b1 >= 0xA0 && b1 <= 0xBF, (b2 & 0xC0) == 0x80 else { throw invalidUTF8Error(at: i) }
                i += 3
            } else if (b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF) {
                guard i + 2 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { throw invalidUTF8Error(at: i) }
                i += 3
            } else if b0 == 0xED {
                guard i + 2 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                // Reject UTF-16 surrogates U+D800...U+DFFF (0xED 0xA0...0xBF).
                guard b1 >= 0x80 && b1 <= 0x9F, (b2 & 0xC0) == 0x80 else { throw invalidUTF8Error(at: i) }
                i += 3
            } else if b0 == 0xF0 {
                guard i + 3 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                guard b1 >= 0x90 && b1 <= 0xBF,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw invalidUTF8Error(at: i) }
                i += 4
            } else if b0 >= 0xF1 && b0 <= 0xF3 {
                guard i + 3 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                guard (b1 & 0xC0) == 0x80,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw invalidUTF8Error(at: i) }
                i += 4
            } else if b0 == 0xF4 {
                guard i + 3 < count else { throw invalidUTF8Error(at: i) }
                let b1 = base[i + 1]
                let b2 = base[i + 2]
                let b3 = base[i + 3]
                // Reject code points > U+10FFFF (0xF4 0x90...0xBF).
                guard b1 >= 0x80 && b1 <= 0x8F,
                      (b2 & 0xC0) == 0x80,
                      (b3 & 0xC0) == 0x80
                else { throw invalidUTF8Error(at: i) }
                i += 4
            } else {
                throw invalidUTF8Error(at: i)
            }
        }
    }

    private static func invalidUTF8Error(at offset: Int) -> BackupFailure {
        BackupFailure(
            category: .invalidUTF8,
            stage: .acquisition,
            code: .invalidUTF8Sequence,
            detail: "Invalid UTF-8 byte sequence at offset \(offset)."
        )
    }
}
