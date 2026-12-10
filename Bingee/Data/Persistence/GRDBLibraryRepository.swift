import Foundation
import GRDB

/// Foundation GRDB repository replacing the bootstrap SwiftData store.
struct GRDBLibraryRepository: LibraryRepository {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func fetchAllItems() async throws -> [MediaItem] {
        try await database.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, kind_raw_value, title, release_year, status_raw_value, personal_rating, updated_s, updated_ns
                    FROM foundation_media_items
                    ORDER BY updated_s DESC, updated_ns DESC, id DESC
                    """
            )
            return rows.map(Self.mapRow)
        }
    }

    func fetchContinueWatching() async throws -> [MediaItem] {
        let watchingRaw = WatchStatus.watching.rawValue
        return try await database.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, kind_raw_value, title, release_year, status_raw_value, personal_rating, updated_s, updated_ns
                    FROM foundation_media_items
                    WHERE status_raw_value = ?
                    ORDER BY updated_s DESC, updated_ns DESC, id DESC
                    """,
                arguments: [watchingRaw]
            )
            return rows.map(Self.mapRow)
        }
    }

    func upsert(_ item: MediaItem) async throws {
        let instant = try Self.shellInstant(item.updatedAt.timeIntervalSince1970)
        try await database.write { db in
            try db.execute(
                sql: """
                    INSERT INTO foundation_media_items (
                        id,
                        kind_raw_value,
                        title,
                        release_year,
                        status_raw_value,
                        personal_rating,
                        updated_s,
                        updated_ns
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        kind_raw_value = excluded.kind_raw_value,
                        title = excluded.title,
                        release_year = excluded.release_year,
                        status_raw_value = excluded.status_raw_value,
                        personal_rating = excluded.personal_rating,
                        updated_s = excluded.updated_s,
                        updated_ns = excluded.updated_ns
                    """,
                arguments: [
                    item.id,
                    item.kind.rawValue,
                    item.title,
                    item.releaseYear,
                    item.status.rawValue,
                    item.personalRating,
                    instant.epochSeconds,
                    instant.nanoseconds
                ]
            )
        }
    }

    func delete(id: String) async throws {
        try await database.write { db in
            try db.execute(
                sql: "DELETE FROM foundation_media_items WHERE id = ?",
                arguments: [id]
            )
        }
    }

    private static func mapRow(_ row: Row) -> MediaItem {
        let id: String = row["id"]
        let kindRawValue: String = row["kind_raw_value"]
        let title: String = row["title"]
        let releaseYear: Int? = row["release_year"]
        let statusRawValue: String = row["status_raw_value"]
        let personalRating: Int? = row["personal_rating"]
        let seconds: Int64 = row["updated_s"]
        let nanos: Int32 = row["updated_ns"]
        return MediaItem(
            id: id,
            kind: MediaKind(rawValue: kindRawValue) ?? .movie,
            title: title,
            releaseYear: releaseYear,
            status: WatchStatus(rawValue: statusRawValue) ?? .planned,
            personalRating: personalRating,
            updatedAt: Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000)
        )
    }

    static func migrateFoundationRows(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE foundation_media_items RENAME TO foundation_media_items_v0;
            CREATE TABLE foundation_media_items (
                id TEXT NOT NULL PRIMARY KEY,
                kind_raw_value TEXT NOT NULL,
                title TEXT NOT NULL,
                release_year INTEGER,
                status_raw_value TEXT NOT NULL,
                personal_rating INTEGER,
                updated_s INTEGER NOT NULL CHECK (updated_s BETWEEN -31557014167219200 AND 31556889864403199),
                updated_ns INTEGER NOT NULL CHECK (updated_ns BETWEEN 0 AND 999999999)
            ) STRICT;
            """)
        for row in try Row.fetchAll(db, sql: "SELECT * FROM foundation_media_items_v0") {
            let instant = try shellInstant(row["updated_at_epoch_seconds"])
            try db.execute(sql: """
                INSERT INTO foundation_media_items VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    row["id"] as String, row["kind_raw_value"] as String, row["title"] as String,
                    row["release_year"] as Int64?, row["status_raw_value"] as String, row["personal_rating"] as Int64?,
                    instant.epochSeconds, instant.nanoseconds
                ])
        }
        try db.execute(sql: """
            DROP TABLE foundation_media_items_v0;
            CREATE INDEX foundation_media_items_chronology ON foundation_media_items (updated_s, updated_ns, id);
            """)
    }

    private static func shellInstant(_ value: Double) throws -> PortableInstant {
        let whole = value.rounded(.down)
        guard let seconds = Int64(exactly: whole),
              let nanos = Int64(exactly: ((value - whole) * 1_000_000_000).rounded()),
              let instant = PortableInstant(epochSeconds: seconds, nanoseconds: 0)?.adding(nanoseconds: nanos)
        else { throw PersistenceError.invalidRecord }
        return instant
    }
}
