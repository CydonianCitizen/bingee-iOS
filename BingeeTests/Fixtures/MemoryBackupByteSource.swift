import Foundation
@testable import Bingee

/// In-memory byte source that delivers bounded chunks deterministically in tests.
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
