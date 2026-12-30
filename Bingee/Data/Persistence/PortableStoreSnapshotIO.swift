import Foundation
import GRDB

extension PortableStore {
    /// Verifies restored portable row counts, technical-table emptiness, and foreign-key integrity before commit.
    static func verifyRestoredIntegrity(
        _ db: Database,
        expectedCounts: PortableRecordCounts,
        expectedRetainedRowCount: Int,
        expectedReleaseEventCount: Int
    ) throws {
        let actualCounts = try recordCounts(db)
        guard actualCounts == expectedCounts else {
            throw PersistenceError.invalidRecord
        }
        let retainedCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM retained_media") ?? -1
        guard retainedCount == expectedRetainedRowCount else {
            throw PersistenceError.invalidRecord
        }
        let releaseCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM release_events") ?? -1
        guard releaseCount == expectedReleaseEventCount else {
            throw PersistenceError.invalidRecord
        }
        let cacheCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM season_cache_state") ?? -1
        let shellCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM foundation_media_items") ?? -1
        let detailCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM media_details") ?? -1
        let refreshCount = try Int.fetchOne(db, sql: """
            SELECT (SELECT count(*) FROM background_refresh_titles)
                 + (SELECT count(*) FROM background_refresh_schedule
                    WHERE regular_due<>0 OR retry_due IS NOT NULL OR attempts<>1 OR not_before IS NULL)
                 + (SELECT count(*) FROM calendar_refresh)
            """)
        guard cacheCount == 0 && shellCount == 0 && detailCount == 0 && refreshCount == 0 else {
            throw PersistenceError.invalidRecord
        }
        // Check deferred and immediate foreign-key constraints before committing.
        if try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") != nil {
            throw PersistenceError.invalidRecord
        }
    }

}
