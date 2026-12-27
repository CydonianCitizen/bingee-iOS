import Darwin
import Foundation
import GRDB

// MARK: - Streaming v4 Export Summary & Errors

struct BackupV4ExportSummary: Equatable, Sendable {
    let destinationURL: URL
    let byteCount: Int
    let exportedAt: PortableInstant
    let movieCount: Int
    let seriesCount: Int
    let listCount: Int
    let aliasCount: Int
    let watchedEpisodeCount: Int
    let snapshotGeneration: Int64
    let snapshotRevision: Int64
}

enum BackupV4OperationalError: Error, Equatable, Sendable {
    case invalidDestinationURL(String)
    case limitExceeded(String)
    case invalidYear
    case invalidData(String)
    case ioFailed(String)
    case integrityCheckFailed(String)
}

// MARK: - Streaming GRDB -> JSON v4 Exporter

struct BackupExportService: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> PortableInstant
    private let maxBytes: Int
    private let fileFaultInjector: ExportFileFaultInjector?

    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        maxBytes: Int = BackupV4Limits.maxBackupBytes,
        fileFaultInjector: ExportFileFaultInjector? = nil
    ) {
        self.database = database
        self.fileFaultInjector = fileFaultInjector
        self.clock = clock
        self.maxBytes = min(maxBytes, BackupV4Limits.maxBackupBytes)
    }

    /// Streams canonical compact UTF-8 JSON v4 from a single coherent GRDB snapshot directly
    /// to a temporary file and atomically replaces `destinationURL` on success.
    func exportV4(to destinationURL: URL) async throws -> BackupV4ExportSummary {
        try Task.checkCancellation()
        guard destinationURL.isFileURL else {
            throw BackupV4OperationalError.invalidDestinationURL("Destination URL must be a local file URL.")
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDir), isDir.boolValue {
            throw BackupV4OperationalError.invalidDestinationURL("Destination URL points to a directory.")
        }

        let exportedAt = clock()
        let parentDir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let tempURL = parentDir.appendingPathComponent(".bingee-export-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil,
            attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete])
        else { throw BackupV4OperationalError.ioFailed("Cannot create protected temporary file") }

        var keepTemp = false
        defer {
            if !keepTemp {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forWritingTo: tempURL)
        } catch {
            throw BackupV4OperationalError.ioFailed("Cannot open temporary export file: \(error.localizedDescription)")
        }

        let maxBytes = self.maxBytes
        let stats: (movieCount: Int, seriesCount: Int, listCount: Int, aliasCount: Int, watchedEpisodeCount: Int, bytes: Int, gen: Int64, rev: Int64)
        do {
            stats = try await database.read { db in
                let writer = BackupV4Writer(maxBytes: maxBytes) { try fileHandle.write(contentsOf: $0) }
                let coordRow = try Row.fetchOne(db, sql: "SELECT generation, revision FROM restore_state WHERE singleton = 1")
                guard let gen: Int64 = coordRow?["generation"], gen.isMultiple(of: 2) else {
                    throw PersistenceError.restoreActive
                }
                guard try Row.fetchOne(db, sql: """
                    SELECT 1 FROM media m WHERE NOT EXISTS (
                        SELECT 1 FROM media_aliases a WHERE a.media_id=m.id AND a.is_alias=0
                    ) LIMIT 1
                    """) == nil else { throw BackupV4OperationalError.invalidData("Missing primary ID") }
                let rev: Int64 = coordRow?["revision"] ?? 0

                fileFaultInjector?.onEncoding?()
                try Task.checkCancellation()
                try writer.begin(exportedAt)
                // Stream movies joined with personal facts.
                let movieRows = try Row.fetchCursor(db, sql: """
                    SELECT
                        m.id,
                        ma.external_id AS tmdb_id,
                        CASE WHEN length(m.title) <= 32768 THEN m.title END AS title,
                        m.release_day, m.release_year,
                        EXISTS (SELECT 1 FROM custom_list_items i WHERE i.media_id=m.id) AS listed,
                        lm.added_s, lm.added_ns,
                        f.media_id AS is_fav, f.added_s AS fav_s, f.added_ns AS fav_ns,
                        mv.watched_s, mv.watched_ns, mv.watched_day,
                        r.value AS rating_value, r.rated_s, r.rated_ns, r.updated_s, r.updated_ns
                    FROM media m
                    JOIN media_aliases ma ON ma.media_id = m.id AND ma.kind = 'MOVIE' AND ma.is_alias = 0
                    LEFT JOIN library_membership lm ON lm.media_id = m.id
                    LEFT JOIN favorites f ON f.media_id = m.id
                    LEFT JOIN movie_viewing mv ON mv.media_id = m.id
                    LEFT JOIN ratings r ON r.media_id = m.id
                    WHERE m.kind = 'MOVIE'
                      AND (lm.media_id IS NOT NULL OR f.media_id IS NOT NULL OR mv.media_id IS NOT NULL OR r.media_id IS NOT NULL
                           OR EXISTS (SELECT 1 FROM custom_list_items i WHERE i.media_id=m.id))
                    ORDER BY ma.external_id ASC
                    """)

                while let row = try movieRows.next() {
                    let facts = try Facts(db, row, remainingAliases: BackupV4Limits.maxAliases - writer.aliasCount)
                    try writer.movie(BackupV4Movie(tmdbId: row["tmdb_id"], title: facts.title,
                        tmdbAliases: facts.aliases, releaseDate: facts.releaseDate, year: facts.year, addedAt: facts.added,
                        favorite: facts.favorite, favoriteAddedAt: facts.favoriteAt,
                        watchedAt: try Facts.instant(row, "watched"), watchedDate: facts.day, rating: facts.rating),
                        listed: (row["listed"] as Int?) == 1)
                }
                try writer.beginSeries()
                // Stream series joined with personal facts.
                let seriesRows = try Row.fetchCursor(db, sql: """
                    SELECT
                        m.id,
                        ma.external_id AS tmdb_id,
                        CASE WHEN length(m.title) <= 32768 THEN m.title END AS title,
                        m.release_day, m.release_year,
                        EXISTS (SELECT 1 FROM custom_list_items i WHERE i.media_id=m.id) AS listed,
                        lm.added_s, lm.added_ns,
                        f.media_id AS is_fav, f.added_s AS fav_s, f.added_ns AS fav_ns,
                        sc.completed_s, sc.completed_ns, sc.watched_day,
                        ab.media_id AS is_abandoned,
                        r.value AS rating_value, r.rated_s, r.rated_ns, r.updated_s, r.updated_ns
                    FROM media m
                    JOIN media_aliases ma ON ma.media_id = m.id AND ma.kind = 'SERIES' AND ma.is_alias = 0
                    LEFT JOIN library_membership lm ON lm.media_id = m.id
                    LEFT JOIN favorites f ON f.media_id = m.id
                    LEFT JOIN series_completion sc ON sc.media_id = m.id
                    LEFT JOIN abandoned_series ab ON ab.media_id = m.id
                    LEFT JOIN ratings r ON r.media_id = m.id
                    WHERE m.kind = 'SERIES'
                      AND (
                          lm.media_id IS NOT NULL
                          OR f.media_id IS NOT NULL
                          OR sc.media_id IS NOT NULL
                          OR ab.media_id IS NOT NULL
                          OR r.media_id IS NOT NULL
                          OR EXISTS (SELECT 1 FROM custom_list_items i WHERE i.media_id=m.id)
                          OR EXISTS (
                              SELECT 1 FROM seasons s
                              JOIN episodes e ON e.season_id = s.id
                              JOIN episode_viewing ev ON ev.episode_id = e.id
                              WHERE s.media_id = m.id
                          )
                      )
                    ORDER BY ma.external_id ASC
                    """)

                while let row = try seriesRows.next() {
                    let mediaId: Int64 = row["id"]
                    let facts = try Facts(db, row, remainingAliases: BackupV4Limits.maxAliases - writer.aliasCount)
                    try writer.series(BackupV4Series(tmdbId: row["tmdb_id"], title: facts.title,
                        tmdbAliases: facts.aliases, releaseDate: facts.releaseDate, year: facts.year, addedAt: facts.added,
                        favorite: facts.favorite, favoriteAddedAt: facts.favoriteAt,
                        completedAt: try Facts.instant(row, "completed"), watchedDate: facts.day,
                        abandoned: (row["is_abandoned"] as Int64?) != nil, rating: facts.rating))
                    // Stream watched episodes for this series.
                    let epRows = try Row.fetchCursor(db, sql: """
                        SELECT e.external_id, s.position AS season_num, e.position AS ep_num, ev.watched_s, ev.watched_ns
                        FROM seasons s
                        JOIN episodes e ON e.season_id = s.id
                        JOIN episode_viewing ev ON ev.episode_id = e.id
                        WHERE s.media_id = ?
                        ORDER BY s.position ASC, e.position ASC
                        """, arguments: [mediaId])
                    while let ep = try epRows.next() {
                        guard let watched = try Facts.instant(ep, "watched") else {
                            throw BackupV4OperationalError.invalidData("Episode instant")
                        }
                        try writer.episode(.init(tmdbId: ep["external_id"], season: ep["season_num"],
                                                 episode: ep["ep_num"], watchedAt: watched))
                    }
                    try writer.endSeries()
                }
                let listCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_lists") ?? 0
                let itemCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_list_items") ?? 0
                guard listCount <= BackupV4Limits.maxLists, itemCount <= BackupV4Limits.maxTotalListItems else {
                    throw BackupV4OperationalError.limitExceeded("Lists or list items")
                }
                do { try PortableSchema.validateLists(db) }
                catch { throw BackupV4OperationalError.invalidData("List integrity") }
                try writer.beginLists()
                let lists = try Row.fetchCursor(db, sql: "SELECT id, name FROM custom_lists ORDER BY position")
                var firstList = true
                while let list = try lists.next() {
                    try Task.checkCancellation()
                    guard let name = String(data: list["name"], encoding: .utf8) else {
                        throw BackupV4OperationalError.invalidData("List name")
                    }
                    try writer.beginList(id: list["id"], name: name, first: firstList)
                    firstList = false
                    let items = try Row.fetchCursor(db, sql: """
                        SELECT a.kind, a.external_id FROM custom_list_items i
                        JOIN media_aliases a ON a.media_id=i.media_id AND a.is_alias=0
                        WHERE i.list_id=? ORDER BY i.position
                        """, arguments: [list["id"] as String])
                    var firstItem = true
                    while let item = try items.next() {
                        try Task.checkCancellation()
                        guard let kind = MediaKind(portableName: item["kind"]) else {
                            throw BackupV4OperationalError.invalidData("List item type")
                        }
                        try writer.listItem(.init(kind: kind, tmdbId: item["external_id"]), first: firstItem)
                        firstItem = false
                    }
                    try writer.endList()
                }
                try writer.finish()
                return (writer.movieCount, writer.seriesCount, listCount, writer.aliasCount, writer.episodeCount,
                        writer.totalBytesWritten, gen, rev)
            }

            try fileHandle.synchronize()
            try fileHandle.close()
        } catch {
            try? fileHandle.close()
            throw error
        }

        try fileFaultInjector?.trigger(.afterTempWriteBeforePublish, tempURL: tempURL)
        try Task.checkCancellation()
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
        keepTemp = true
        fileFaultInjector?.onPublished?()

        return BackupV4ExportSummary(
            destinationURL: destinationURL,
            byteCount: stats.bytes,
            exportedAt: exportedAt,
            movieCount: stats.movieCount,
            seriesCount: stats.seriesCount,
            listCount: stats.listCount,
            aliasCount: stats.aliasCount,
            watchedEpisodeCount: stats.watchedEpisodeCount,
            snapshotGeneration: stats.gen,
            snapshotRevision: stats.rev
        )
    }


    private struct Facts {
        let title: String
        var aliases: [Int64] = []
        var year: Int?
        var releaseDate: CivilDate?
        let added: PortableInstant?
        let favorite: Bool
        let favoriteAt: PortableInstant?
        var day: CivilDate?
        var rating: BackupV4Rating?

        init(_ db: Database, _ row: Row, remainingAliases: Int) throws {
            guard let bytes: Data = row["title"], let title = String(data: bytes, encoding: .utf8) else {
                throw BackupV4OperationalError.invalidData("Title")
            }
            self.title = title
            let owner: Int64 = row["id"]
            let cursor = try Int64.fetchCursor(db, sql: """
                SELECT external_id FROM media_aliases WHERE media_id=? AND is_alias=1 ORDER BY external_id
                """, arguments: [owner])
            while let alias = try cursor.next() {
                try Task.checkCancellation()
                guard aliases.count < remainingAliases else { throw BackupV4OperationalError.limitExceeded("Aliases") }
                aliases.append(alias)
            }
            if let release: Int64 = row["release_day"] {
                guard let date = CivilDate(epochDay: release) else { throw BackupV4OperationalError.invalidYear }
                guard (1...9999).contains(date.year) else { throw BackupV4OperationalError.invalidYear }
                releaseDate = date
            } else {
                year = row["release_year"]
            }
            added = try Self.instant(row, "added")
            favorite = (row["is_fav"] as Int64?) != nil
            favoriteAt = try Self.instant(row, "fav")
            if let watched: Int64 = row["watched_day"] {
                guard let date = CivilDate(epochDay: watched) else { throw BackupV4OperationalError.invalidData("Date") }
                day = date
            }
            if let value: Int = row["rating_value"] {
                guard let rated = try Self.instant(row, "rated"), let updated = try Self.instant(row, "updated") else {
                    throw BackupV4OperationalError.invalidData("Rating")
                }
                rating = .init(value: value, ratedAt: rated, updatedAt: updated)
            }
        }

        static func instant(_ row: Row, _ prefix: String) throws -> PortableInstant? {
            let seconds: Int64? = row[prefix + "_s"]
            let nanos: Int64? = row[prefix + "_ns"]
            if seconds == nil && nanos == nil { return nil }
            guard let seconds, let nanos, let ns = Int32(exactly: nanos),
                  let value = PortableInstant(epochSeconds: seconds, nanoseconds: ns) else {
                throw BackupV4OperationalError.invalidData("Instant")
            }
            return value
        }
    }
}
