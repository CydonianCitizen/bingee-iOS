import Foundation
import GRDB
@testable import Bingee

enum ConformanceHarnessSupport {
    static func repositoryRoot(filePath: String = #filePath) throws -> URL {
        let root = URL(fileURLWithPath: filePath)
            .deletingLastPathComponent() // Conformance
            .deletingLastPathComponent() // BingeeTests
            .deletingLastPathComponent() // repo root
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("ios-bootstrap-v2").path) else {
            throw ConformanceHarnessError.repositoryRootNotFound(filePath)
        }
        return root
    }

    static var parity: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/parity-v4.json")
    }

    /// Simulate provider enrichment separately from the offline personal restore.
    static func enrich(_ db: AppDatabase, fixture: URL = parity) async throws {
        let sql = try String(contentsOf: fixture.deletingPathExtension().appendingPathExtension("sql"), encoding: .utf8)
        try await db.write { try $0.execute(sql: sql) }
    }
}

enum ConformanceHarnessError: Error {
    case repositoryRootNotFound(String)
}
