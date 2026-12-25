import Foundation
import GRDB
@testable import Bingee

enum ConformanceHarnessSupport {
    private final class BundleToken {}
    private static let bundle = Bundle(for: BundleToken.self)

    static func fixture(_ name: String) throws -> URL {
        guard let url = bundle.url(forResource: name, withExtension: nil) else {
            throw ConformanceHarnessError.fixtureNotFound(name)
        }
        return url
    }

    static func parity() throws -> URL {
        try fixture("parity-v4.json")
    }

    static func parityProjection() throws -> URL {
        try fixture("parity-projection.json")
    }

    /// Simulate provider enrichment separately from the offline personal restore.
    static func enrich(_ db: AppDatabase, fixture: URL? = nil) async throws {
        let target = try fixture ?? parity()
        let sql = try String(contentsOf: target.deletingPathExtension().appendingPathExtension("sql"), encoding: .utf8)
        try await db.write { try $0.execute(sql: sql) }
    }
}

enum ConformanceHarnessError: Error {
    case fixtureNotFound(String)
}
