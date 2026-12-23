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
    let aliasCount: Int
    let watchedEpisodeCount: Int
    let snapshotGeneration: Int64
    let snapshotRevision: Int64
}

enum BackupV4OperationalError: Error, Equatable, Sendable {
    case cancelled
    case invalidDestinationURL(String)
    case limitExceeded(String)
    case invalidData(String)
    case ioFailed(String)
    case wrongDatabase
    case planStale(String)
    case planConsumed
    case planCancelled
    case integrityCheckFailed(String)
    case restoreFailed(String)
}

// MARK: - Buffered File JSON Writer (Bounded Memory)

private final class BufferedFileWriter {
    private let fileHandle: FileHandle
    private let maxBytes: Int
    private var buffer: [UInt8]
    private(set) var totalBytesWritten: Int = 0
    private let flushThreshold = 65_536

    init(fileHandle: FileHandle, maxBytes: Int = BackupV4Limits.maxBackupBytes) {
        self.fileHandle = fileHandle
        self.maxBytes = maxBytes
        self.buffer = []
        self.buffer.reserveCapacity(flushThreshold)
    }

    func writeASCII(_ string: String) throws {
        try writeBytes(string.utf8)
    }

    func writeJSONString(_ string: String) throws {
        try writeByte(0x22) // "
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x22: try writeBytes(#"\""#.utf8)
            case 0x5C: try writeBytes(#"\\"#.utf8)
            case 0x08: try writeBytes(#"\b"#.utf8)
            case 0x0C: try writeBytes(#"\f"#.utf8)
            case 0x0A: try writeBytes(#"\n"#.utf8)
            case 0x0D: try writeBytes(#"\r"#.utf8)
            case 0x09: try writeBytes(#"\t"#.utf8)
            case 0x00..<0x20:
                let hex = String(format: "\\u%04x", scalar.value)
                try writeBytes(hex.utf8)
            default:
                var buf = [UInt8]()
                for b in String(scalar).utf8 { buf.append(b) }
                try writeBytes(buf)
            }
        }
        try writeByte(0x22) // "
    }

    func writeByte(_ byte: UInt8) throws {
        if totalBytesWritten + 1 > maxBytes {
            throw BackupV4OperationalError.limitExceeded("Backup exceeds \(maxBytes) bytes.")
        }
        buffer.append(byte)
        totalBytesWritten += 1
        if buffer.count >= flushThreshold {
            try flush()
        }
    }

    func writeBytes<S: Sequence>(_ bytes: S) throws where S.Element == UInt8 {
        for byte in bytes {
            if totalBytesWritten + 1 > maxBytes {
                throw BackupV4OperationalError.limitExceeded("Backup exceeds \(maxBytes) bytes.")
            }
            buffer.append(byte)
            totalBytesWritten += 1
            if buffer.count >= flushThreshold {
                try flush()
            }
        }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        do {
            try fileHandle.write(contentsOf: buffer)
        } catch {
            throw BackupV4OperationalError.ioFailed("Failed to write backup chunk: \(error.localizedDescription)")
        }
        buffer.removeAll(keepingCapacity: true)
    }
}

// MARK: - Streaming GRDB -> JSON v4 Exporter

struct BackupV4StreamingExporter: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> PortableInstant
    private let maxBytes: Int

    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        maxBytes: Int = BackupV4Limits.maxBackupBytes
    ) {
        self.database = database
        self.clock = clock
        self.maxBytes = min(maxBytes, BackupV4Limits.maxBackupBytes)
    }

    /// Streams canonical compact UTF-8 JSON v4 from a single coherent GRDB snapshot directly
    /// to a temporary file and atomically replaces `destinationURL` on success.
    func export(to destinationURL: URL) async throws -> BackupV4ExportSummary {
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
        let stats: (movieCount: Int, seriesCount: Int, aliasCount: Int, watchedEpisodeCount: Int, bytes: Int, gen: Int64, rev: Int64)
        do {
            stats = try await database.read { db in
                let writer = BufferedFileWriter(fileHandle: fileHandle, maxBytes: maxBytes)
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

                try writer.writeASCII("{\"formatId\":\"bingee-backup\",\"schemaVersion\":4,\"exportedAt\":")
                try writer.writeJSONString(Self.timestamp(exportedAt))
                try writer.writeASCII(",\"movies\":[")

                var movieCount = 0
                var seriesCount = 0
                var totalAliasCount = 0
                var totalWatchedEpisodes = 0

                // Stream movies joined with personal facts.
                let movieRows = try Row.fetchCursor(db, sql: """
                    SELECT
                        m.id,
                        ma.external_id AS tmdb_id,
                        CASE WHEN length(m.title) <= 32768 THEN m.title END AS title,
                        m.release_day,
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
                      AND (lm.media_id IS NOT NULL OR f.media_id IS NOT NULL OR mv.media_id IS NOT NULL OR r.media_id IS NOT NULL)
                    ORDER BY ma.external_id ASC
                    """)

                while let row = try movieRows.next() {
                    if Task.isCancelled { throw BackupV4OperationalError.cancelled }
                    let mediaId: Int64 = row["id"]
                    let tmdbId: Int64 = row["tmdb_id"]
                    guard tmdbId >= 1 && tmdbId <= BackupV4Limits.maxTMDBID else {
                        throw BackupV4OperationalError.limitExceeded("Movie TMDB ID out of range: \(tmdbId)")
                    }
                    guard let titleData: Data = row["title"],
                          let title = String(data: titleData, encoding: .utf8),
                          ExactText(title).isPortableLabel else {
                        throw BackupV4OperationalError.invalidData("Invalid movie title for TMDB ID \(tmdbId)")
                    }

                    movieCount += 1
                    if movieCount + seriesCount > BackupV4Limits.maxTitles {
                        throw BackupV4OperationalError.limitExceeded("Title count exceeds \(BackupV4Limits.maxTitles)")
                    }
                    if movieCount > 1 { try writer.writeByte(0x2C) } // ,

                    try writer.writeASCII("{\"tmdbId\":\(tmdbId),\"title\":")
                    try writer.writeJSONString(title)

                    try Self.writeAliases(db, mediaId, writer, total: &totalAliasCount)
                    if let releaseDay: Int64 = row["release_day"],
                       let year = Self.year(fromEpochDay: releaseDay),
                       (1...BackupV4Limits.maxYear).contains(year) {
                        try writer.writeASCII(",\"year\":\(year)")
                    }
                    if let addedS: Int64 = row["added_s"], let addedNS: Int64 = row["added_ns"] {
                        guard let inst = PortableInstant(epochSeconds: addedS, nanoseconds: Int32(addedNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid addedAt instant")
                        }
                        try writer.writeASCII(",\"addedAt\":")
                        try writer.writeJSONString(Self.timestamp(inst))
                    }
                    if row["is_fav"] as Int64? != nil {
                        try writer.writeASCII(",\"favorite\":true")
                        if let favS: Int64 = row["fav_s"], let favNS: Int64 = row["fav_ns"] {
                            guard let inst = PortableInstant(epochSeconds: favS, nanoseconds: Int32(favNS)) else {
                                throw BackupV4OperationalError.invalidData("Invalid favoriteAddedAt instant")
                            }
                            try writer.writeASCII(",\"favoriteAddedAt\":")
                            try writer.writeJSONString(Self.timestamp(inst))
                        }
                    }
                    if let wS: Int64 = row["watched_s"], let wNS: Int64 = row["watched_ns"] {
                        guard let inst = PortableInstant(epochSeconds: wS, nanoseconds: Int32(wNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid watchedAt instant")
                        }
                        try writer.writeASCII(",\"watchedAt\":")
                        try writer.writeJSONString(Self.timestamp(inst))
                        if let wDay: Int64 = row["watched_day"],
                           let date = CivilDate(epochDay: wDay) {
                            try writer.writeASCII(",\"watchedDate\":")
                            try writer.writeJSONString(Self.civilDate(date))
                        }
                    }
                    if let rVal: Int = row["rating_value"],
                       let rS: Int64 = row["rated_s"], let rNS: Int64 = row["rated_ns"],
                       let uS: Int64 = row["updated_s"], let uNS: Int64 = row["updated_ns"] {
                        guard let rInst = PortableInstant(epochSeconds: rS, nanoseconds: Int32(rNS)),
                              let uInst = PortableInstant(epochSeconds: uS, nanoseconds: Int32(uNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid rating instant")
                        }
                        try writer.writeASCII(",\"rating\":{\"value\":\(rVal),\"ratedAt\":")
                        try writer.writeJSONString(Self.timestamp(rInst))
                        if uInst != rInst {
                            try writer.writeASCII(",\"updatedAt\":")
                            try writer.writeJSONString(Self.timestamp(uInst))
                        }
                        try writer.writeByte(0x7D) // }
                    }
                    try writer.writeByte(0x7D) // }
                }

                try writer.writeASCII("],\"series\":[")

                // Stream series joined with personal facts.
                let seriesRows = try Row.fetchCursor(db, sql: """
                    SELECT
                        m.id,
                        ma.external_id AS tmdb_id,
                        CASE WHEN length(m.title) <= 32768 THEN m.title END AS title,
                        m.release_day,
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
                    if Task.isCancelled { throw BackupV4OperationalError.cancelled }
                    let mediaId: Int64 = row["id"]
                    let tmdbId: Int64 = row["tmdb_id"]
                    guard tmdbId >= 1 && tmdbId <= BackupV4Limits.maxTMDBID else {
                        throw BackupV4OperationalError.limitExceeded("Series TMDB ID out of range: \(tmdbId)")
                    }
                    guard let titleData: Data = row["title"],
                          let title = String(data: titleData, encoding: .utf8),
                          ExactText(title).isPortableLabel else {
                        throw BackupV4OperationalError.invalidData("Invalid series title for TMDB ID \(tmdbId)")
                    }

                    seriesCount += 1
                    if movieCount + seriesCount > BackupV4Limits.maxTitles {
                        throw BackupV4OperationalError.limitExceeded("Title count exceeds \(BackupV4Limits.maxTitles)")
                    }
                    if seriesCount > 1 { try writer.writeByte(0x2C) }

                    try writer.writeASCII("{\"tmdbId\":\(tmdbId),\"title\":")
                    try writer.writeJSONString(title)

                    try Self.writeAliases(db, mediaId, writer, total: &totalAliasCount)
                    if let releaseDay: Int64 = row["release_day"],
                       let year = Self.year(fromEpochDay: releaseDay),
                       (1...BackupV4Limits.maxYear).contains(year) {
                        try writer.writeASCII(",\"year\":\(year)")
                    }
                    if let addedS: Int64 = row["added_s"], let addedNS: Int64 = row["added_ns"] {
                        guard let inst = PortableInstant(epochSeconds: addedS, nanoseconds: Int32(addedNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid addedAt instant")
                        }
                        try writer.writeASCII(",\"addedAt\":")
                        try writer.writeJSONString(Self.timestamp(inst))
                    }
                    if row["is_fav"] as Int64? != nil {
                        try writer.writeASCII(",\"favorite\":true")
                        if let favS: Int64 = row["fav_s"], let favNS: Int64 = row["fav_ns"] {
                            guard let inst = PortableInstant(epochSeconds: favS, nanoseconds: Int32(favNS)) else {
                                throw BackupV4OperationalError.invalidData("Invalid favoriteAddedAt instant")
                            }
                            try writer.writeASCII(",\"favoriteAddedAt\":")
                            try writer.writeJSONString(Self.timestamp(inst))
                        }
                    }
                    if let cS: Int64 = row["completed_s"], let cNS: Int64 = row["completed_ns"] {
                        guard let inst = PortableInstant(epochSeconds: cS, nanoseconds: Int32(cNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid completedAt instant")
                        }
                        try writer.writeASCII(",\"completedAt\":")
                        try writer.writeJSONString(Self.timestamp(inst))
                        if let wDay: Int64 = row["watched_day"],
                           let date = CivilDate(epochDay: wDay) {
                            try writer.writeASCII(",\"watchedDate\":")
                            try writer.writeJSONString(Self.civilDate(date))
                        }
                    }
                    if row["is_abandoned"] as Int64? != nil {
                        try writer.writeASCII(",\"abandoned\":true")
                    }
                    if let rVal: Int = row["rating_value"],
                       let rS: Int64 = row["rated_s"], let rNS: Int64 = row["rated_ns"],
                       let uS: Int64 = row["updated_s"], let uNS: Int64 = row["updated_ns"] {
                        guard let rInst = PortableInstant(epochSeconds: rS, nanoseconds: Int32(rNS)),
                              let uInst = PortableInstant(epochSeconds: uS, nanoseconds: Int32(uNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid rating instant")
                        }
                        try writer.writeASCII(",\"rating\":{\"value\":\(rVal),\"ratedAt\":")
                        try writer.writeJSONString(Self.timestamp(rInst))
                        if uInst != rInst {
                            try writer.writeASCII(",\"updatedAt\":")
                            try writer.writeJSONString(Self.timestamp(uInst))
                        }
                        try writer.writeByte(0x7D)
                    }

                    // Stream watched episodes for this series.
                    let epRows = try Row.fetchCursor(db, sql: """
                        SELECT e.external_id, s.position AS season_num, e.position AS ep_num, ev.watched_s, ev.watched_ns
                        FROM seasons s
                        JOIN episodes e ON e.season_id = s.id
                        JOIN episode_viewing ev ON ev.episode_id = e.id
                        WHERE s.media_id = ?
                        ORDER BY s.position ASC, e.position ASC
                        """, arguments: [mediaId])
                    var epCountForSeries = 0
                    while let ep = try epRows.next() {
                        if Task.isCancelled { throw BackupV4OperationalError.cancelled }
                        if epCountForSeries == 0 {
                            try writer.writeASCII(",\"watchedEpisodes\":[")
                        } else {
                            try writer.writeByte(0x2C)
                        }
                        epCountForSeries += 1
                        totalWatchedEpisodes += 1
                        if totalWatchedEpisodes > BackupV4Limits.maxWatchedEpisodes {
                            throw BackupV4OperationalError.limitExceeded("Watched episodes exceed \(BackupV4Limits.maxWatchedEpisodes)")
                        }
                        let epId: Int64 = ep["external_id"]
                        let seasonNum: Int64 = ep["season_num"]
                        let epNum: Int64 = ep["ep_num"]
                        guard epId <= BackupV4Limits.maxTMDBID else { throw BackupV4OperationalError.invalidData("Episode ID") }
                        let wS: Int64 = ep["watched_s"]
                        let wNS: Int64 = ep["watched_ns"]
                        guard let inst = PortableInstant(epochSeconds: wS, nanoseconds: Int32(wNS)) else {
                            throw BackupV4OperationalError.invalidData("Invalid watchedAt instant")
                        }
                        try writer.writeASCII("{\"tmdbId\":\(epId),\"season\":\(seasonNum),\"episode\":\(epNum),\"watchedAt\":")
                        try writer.writeJSONString(Self.timestamp(inst))
                        try writer.writeByte(0x7D)
                    }
                    if epCountForSeries > 0 {
                        try writer.writeByte(0x5D)
                    }
                    try writer.writeByte(0x7D)
                }

                try writer.writeASCII("]}")
                try writer.flush()
                return (movieCount, seriesCount, totalAliasCount, totalWatchedEpisodes, writer.totalBytesWritten, gen, rev)
            }

            try fileHandle.synchronize()
            try fileHandle.close()
        } catch {
            try? fileHandle.close()
            throw error
        }

        try Task.checkCancellation()
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
        keepTemp = true

        return BackupV4ExportSummary(
            destinationURL: destinationURL,
            byteCount: stats.bytes,
            exportedAt: exportedAt,
            movieCount: stats.movieCount,
            seriesCount: stats.seriesCount,
            aliasCount: stats.aliasCount,
            watchedEpisodeCount: stats.watchedEpisodeCount,
            snapshotGeneration: stats.gen,
            snapshotRevision: stats.rev
        )
    }

    private static func writeAliases(_ db: Database, _ owner: Int64, _ writer: BufferedFileWriter,
                                     total: inout Int) throws {
        let cursor = try Int64.fetchCursor(db, sql: """
            SELECT external_id FROM media_aliases WHERE media_id=? AND is_alias=1 ORDER BY external_id
            """, arguments: [owner])
        let start = total
        while let alias = try cursor.next() {
            try Task.checkCancellation()
            guard total < BackupV4Limits.maxAliases, alias <= BackupV4Limits.maxTMDBID else {
                throw BackupV4OperationalError.limitExceeded("Alias count or identifier")
            }
            try writer.writeASCII(total == start ? ",\"tmdbAliases\":[" : ",")
            try writer.writeASCII(String(alias))
            total += 1
        }
        if total > start { try writer.writeByte(0x5D) }
    }

    private static func timestamp(_ value: PortableInstant) throws -> String {
        guard (-62_135_596_800...253_402_300_799).contains(value.epochSeconds) else {
            throw BackupV4OperationalError.invalidData("Timestamp outside years 0001–9999")
        }
        return BackupV4DateCodec.formatUTCInstant(value)
    }

    private static func civilDate(_ value: CivilDate) throws -> String {
        guard (1...9999).contains(value.year) else {
            throw BackupV4OperationalError.invalidData("Viewing date outside years 0001–9999")
        }
        return BackupV4DateCodec.formatCivilDate(value)
    }

    private static func year(fromEpochDay epochDay: Int64) -> Int? {
        guard let date = CivilDate(epochDay: epochDay) else { return nil }
        return Int(date.year)
    }
}
