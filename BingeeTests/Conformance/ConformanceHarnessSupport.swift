import CryptoKit
import Foundation
import GRDB
import Testing
@testable import Bingee

/// Shared deterministic clocks, database isolation, raw SQLite inspection, and artifact emission
/// utilities for M1.5a native iOS conformance verification and Android handoff generation.
enum ConformanceHarnessSupport {
    /// Fixed canonical export clock matching Android's `BootstrapReferenceTest.kt` (`2026-06-02T00:00:00Z`).
    static let exportClock = PortableInstant(iso8601: "2026-06-02T00:00:00Z")!

    /// Fixed restore validation clock matching `fixture-outcomes.json` and `CorpusProbe.java` (`2026-06-02T12:00:00Z`).
    static let restoreClock = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    /// Fixed restore local civil date (`2026-06-02` in UTC).
    static let restoreLocalDate = CivilDate(iso8601: "2026-06-02")!

    /// Deterministic UTC timezone injected into `BackupRestoreService` for reproducible validation.
    static let utcTimeZone = TimeZone(secondsFromGMT: 0)!

    static var restoreContext: RestoreValidationContext {
        RestoreValidationContext(restoreInstant: restoreClock, restoreLocalDate: restoreLocalDate)
    }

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

    static func outputDirectory(subdirectory: String) throws -> URL? {
        guard let base = ProcessInfo.processInfo.environment["BINGEE_CONFORMANCE_OUT_DIR"], !base.isEmpty else {
            return nil
        }
        let dir = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(subdirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func writeJSONObject<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    static func withIsolatedSQLiteDatabase<T>(
        label: String,
        _ body: (URL) async throws -> T
    ) async throws -> T {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-conf-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir.appendingPathComponent("bingee.sqlite"))
    }

    /// Queries the exact SQLite runtime version compiled into the active iOS simulator/device.
    static func sqliteRuntimeVersion(_ db: Database) throws -> String {
        try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown"
    }

    /// Independent raw SQLite summary across every portable, derived, retention, and technical table.
    /// Queries SQLite directly rather than going through `PortableStore.extractPortableGraph`.
    struct RawSQLiteInspection: Codable, Equatable, Sendable {
        let sqliteVersion: String
        let foreignKeyCheckEmpty: Bool
        let integrityCheckOK: Bool
        let restoreGeneration: Int64
        let restoreRevision: Int64
        let tableCounts: [String: Int]
        let mediaRows: [RawMediaRow]
        let aliasRows: [RawAliasRow]
        let genreRows: [RawGenreRow]
        let seasonRows: [RawSeasonRow]
        let episodeRows: [RawEpisodeRow]
        let libraryRows: [RawLibraryRow]
        let favoriteRows: [RawFavoriteRow]
        let ratingRows: [RawRatingRow]
        let movieViewingRows: [RawMovieViewingRow]
        let seriesCompletionRows: [RawSeriesCompletionRow]
        let abandonedSeriesExternalIDs: [String]
        let episodeViewingRowsChronological: [RawEpisodeViewingRow]
        let releaseEventRows: [RawReleaseEventRow]
        let retainedMediaCount: Int
        let seasonCacheStateCount: Int
        let foundationShellCount: Int
        let preferences: RawPreferencesRow
    }

    struct RawMediaRow: Codable, Equatable, Sendable {
        let localID: Int64
        let kind: String
        let titleUTF8Hex: String
        let titleText: String
        let originalTitleText: String?
        let overviewText: String?
        let posterURLText: String?
        let releaseDay: Int64?
        let runtimeMinutes: Int32?
    }

    struct RawAliasRow: Codable, Equatable, Sendable {
        let source: String
        let kind: String
        let externalID: Int64
        let mediaLocalID: Int64
    }

    struct RawGenreRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let position: Int
        let nameUTF8Hex: String
        let nameText: String
        let source: String?
        let genreID: Int64?
        let genreIDSQLiteType: String
    }

    struct RawSeasonRow: Codable, Equatable, Sendable {
        let localID: Int64
        let mediaLocalID: Int64
        let source: String
        let externalID: Int64
        let position: Int32
        let nameText: String?
        let overviewText: String?
        let posterURLText: String?
        let airDay: Int64?
        let declaredCount: Int32?
        let isKnownEmpty: Bool
        let storedEpisodeCount: Int
    }

    struct RawEpisodeRow: Codable, Equatable, Sendable {
        let localID: Int64
        let seasonLocalID: Int64
        let source: String
        let externalID: Int64
        let position: Int32
        let titleUTF8Hex: String
        let titleText: String
        let overviewText: String?
        let airDay: Int64?
        let runtimeMinutes: Int32?
        let stillURLText: String?
    }

    struct RawLibraryRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let addedS: Int64
        let addedNS: Int32
    }

    struct RawFavoriteRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let addedS: Int64?
        let addedNS: Int32?
    }

    struct RawRatingRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let value: Int32
        let ratedS: Int64
        let ratedNS: Int32
        let updatedS: Int64
        let updatedNS: Int32
    }

    struct RawMovieViewingRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let watchedS: Int64
        let watchedNS: Int32
        let watchedDay: Int64?
    }

    struct RawSeriesCompletionRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let completedS: Int64
        let completedNS: Int32
        let watchedDay: Int64?
    }

    struct RawEpisodeViewingRow: Codable, Equatable, Sendable {
        let episodeLocalID: Int64
        let episodeExternalID: Int64
        let watchedS: Int64
        let watchedNS: Int32
    }

    struct RawReleaseEventRow: Codable, Equatable, Sendable {
        let mediaLocalID: Int64
        let seasonLocalID: Int64?
        let episodeLocalID: Int64?
        let eventType: String
        let eventDay: Int64
    }

    struct RawPreferencesRow: Codable, Equatable, Sendable {
        let theme: String
        let language: String
        let hideSpoilers: Bool
        let watchedMovies: String
        let watchedSeries: String
        let watchLaterMovies: String
        let watchLaterSeries: String
        let favoriteMovies: String
        let favoriteSeries: String
        let leadDays: Int
        let notifyMovies: Bool
        let notifySeasons: Bool
        let notifyEpisodes: Bool
    }

    static func inspectRawSQLite(_ db: Database) throws -> RawSQLiteInspection {
        let sqliteVersion = try sqliteRuntimeVersion(db)
        let fkEmpty = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty
        let integrityOK = (try String.fetchOne(db, sql: "PRAGMA integrity_check")) == "ok"
        let stateRow = try Row.fetchOne(db, sql: "SELECT generation, revision FROM restore_state WHERE singleton = 1")
        let generation: Int64 = stateRow?["generation"] ?? -1
        let revision: Int64 = stateRow?["revision"] ?? -1

        let trackedTables = [
            "media", "media_aliases", "media_genres", "library_membership", "abandoned_series",
            "favorites", "ratings", "movie_viewing", "series_completion", "seasons", "episodes",
            "episode_viewing", "retained_media", "release_events", "season_cache_state",
            "foundation_media_items", "portable_preferences", "restore_state"
        ]
        var counts: [String: Int] = [:]
        for table in trackedTables {
            counts[table] = try Int.fetchOne(db, sql: "SELECT count(*) FROM \"\(table)\"") ?? -1
        }

        let mediaRows = try Row.fetchAll(db, sql: """
            SELECT id, kind, title, original_title, overview, poster_url, release_day, runtime_minutes
            FROM media ORDER BY id
            """).map { row -> RawMediaRow in
            let titleData: Data = row["title"]
            return RawMediaRow(
                localID: row["id"],
                kind: row["kind"],
                titleUTF8Hex: hex(titleData),
                titleText: String(decoding: titleData, as: UTF8.self),
                originalTitleText: (row["original_title"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                overviewText: (row["overview"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                posterURLText: (row["poster_url"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                releaseDay: row["release_day"],
                runtimeMinutes: row["runtime_minutes"]
            )
        }

        let aliasRows = try Row.fetchAll(db, sql: """
            SELECT source, kind, external_id, media_id
            FROM media_aliases ORDER BY media_id, kind, external_id
            """).map { row in
            RawAliasRow(
                source: row["source"],
                kind: row["kind"],
                externalID: row["external_id"],
                mediaLocalID: row["media_id"]
            )
        }

        let genreRows = try Row.fetchAll(db, sql: """
            SELECT media_id, position, name, source, genre_id, typeof(genre_id) AS gid_type
            FROM media_genres ORDER BY media_id, position
            """).map { row -> RawGenreRow in
            let nameData: Data = row["name"]
            return RawGenreRow(
                mediaLocalID: row["media_id"],
                position: row["position"],
                nameUTF8Hex: hex(nameData),
                nameText: String(decoding: nameData, as: UTF8.self),
                source: row["source"],
                genreID: row["genre_id"],
                genreIDSQLiteType: row["gid_type"]
            )
        }

        let seasonRows = try Row.fetchAll(db, sql: """
            SELECT s.id, s.media_id, s.source, s.external_id, s.position, s.name, s.overview, s.poster_url,
                   s.air_day, s.declared_count, s.is_known_empty,
                   (SELECT count(*) FROM episodes e WHERE e.season_id = s.id) AS stored_count
            FROM seasons s ORDER BY s.id
            """).map { row in
            RawSeasonRow(
                localID: row["id"],
                mediaLocalID: row["media_id"],
                source: row["source"],
                externalID: row["external_id"],
                position: row["position"],
                nameText: (row["name"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                overviewText: (row["overview"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                posterURLText: (row["poster_url"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                airDay: row["air_day"],
                declaredCount: row["declared_count"],
                isKnownEmpty: row["is_known_empty"],
                storedEpisodeCount: row["stored_count"]
            )
        }

        let episodeRows = try Row.fetchAll(db, sql: """
            SELECT id, season_id, source, external_id, position, title, overview, air_day, runtime_minutes, still_url
            FROM episodes ORDER BY id
            """).map { row -> RawEpisodeRow in
            let titleData: Data = row["title"]
            return RawEpisodeRow(
                localID: row["id"],
                seasonLocalID: row["season_id"],
                source: row["source"],
                externalID: row["external_id"],
                position: row["position"],
                titleUTF8Hex: hex(titleData),
                titleText: String(decoding: titleData, as: UTF8.self),
                overviewText: (row["overview"] as Data?).map { String(decoding: $0, as: UTF8.self) },
                airDay: row["air_day"],
                runtimeMinutes: row["runtime_minutes"],
                stillURLText: (row["still_url"] as Data?).map { String(decoding: $0, as: UTF8.self) }
            )
        }

        let libraryRows = try Row.fetchAll(db, sql: """
            SELECT media_id, added_s, added_ns FROM library_membership ORDER BY media_id
            """).map { RawLibraryRow(mediaLocalID: $0["media_id"], addedS: $0["added_s"], addedNS: $0["added_ns"]) }

        let favoriteRows = try Row.fetchAll(db, sql: """
            SELECT media_id, added_s, added_ns FROM favorites ORDER BY media_id
            """).map { RawFavoriteRow(mediaLocalID: $0["media_id"], addedS: $0["added_s"], addedNS: $0["added_ns"]) }

        let ratingRows = try Row.fetchAll(db, sql: """
            SELECT media_id, value, rated_s, rated_ns, updated_s, updated_ns FROM ratings ORDER BY media_id
            """).map {
            RawRatingRow(
                mediaLocalID: $0["media_id"],
                value: $0["value"],
                ratedS: $0["rated_s"],
                ratedNS: $0["rated_ns"],
                updatedS: $0["updated_s"],
                updatedNS: $0["updated_ns"]
            )
        }

        let movieViewingRows = try Row.fetchAll(db, sql: """
            SELECT media_id, watched_s, watched_ns, watched_day FROM movie_viewing ORDER BY media_id
            """).map {
            RawMovieViewingRow(
                mediaLocalID: $0["media_id"],
                watchedS: $0["watched_s"],
                watchedNS: $0["watched_ns"],
                watchedDay: $0["watched_day"]
            )
        }

        let seriesCompletionRows = try Row.fetchAll(db, sql: """
            SELECT media_id, completed_s, completed_ns, watched_day FROM series_completion ORDER BY media_id
            """).map {
            RawSeriesCompletionRow(
                mediaLocalID: $0["media_id"],
                completedS: $0["completed_s"],
                completedNS: $0["completed_ns"],
                watchedDay: $0["watched_day"]
            )
        }

        let abandonedExternalIDs = try String.fetchAll(db, sql: """
            SELECT CAST(ma.external_id AS TEXT)
            FROM abandoned_series ab
            JOIN media_aliases ma ON ma.media_id = ab.media_id
            ORDER BY CAST(ma.external_id AS TEXT)
            """)

        let episodeViewingChrono = try Row.fetchAll(db, sql: """
            SELECT ev.episode_id, e.external_id, ev.watched_s, ev.watched_ns
            FROM episode_viewing ev
            JOIN episodes e ON e.id = ev.episode_id
            ORDER BY ev.watched_s ASC, ev.watched_ns ASC, e.external_id ASC
            """).map {
            RawEpisodeViewingRow(
                episodeLocalID: $0["episode_id"],
                episodeExternalID: $0["external_id"],
                watchedS: $0["watched_s"],
                watchedNS: $0["watched_ns"]
            )
        }

        let releaseEvents = try Row.fetchAll(db, sql: """
            SELECT media_id, season_id, episode_id, event_type, event_day
            FROM release_events ORDER BY event_day ASC, event_type ASC, media_id ASC, id ASC
            """).map {
            RawReleaseEventRow(
                mediaLocalID: $0["media_id"],
                seasonLocalID: $0["season_id"],
                episodeLocalID: $0["episode_id"],
                eventType: $0["event_type"],
                eventDay: $0["event_day"]
            )
        }

        guard let pRow = try Row.fetchOne(db, sql: "SELECT * FROM portable_preferences WHERE singleton = 1") else {
            throw PersistenceError.invalidRecord
        }
        let prefs = RawPreferencesRow(
            theme: pRow["theme"],
            language: pRow["language"],
            hideSpoilers: pRow["hide_spoilers"],
            watchedMovies: pRow["watched_movies"],
            watchedSeries: pRow["watched_series"],
            watchLaterMovies: pRow["watch_later_movies"],
            watchLaterSeries: pRow["watch_later_series"],
            favoriteMovies: pRow["favorite_movies"],
            favoriteSeries: pRow["favorite_series"],
            leadDays: pRow["lead_days"],
            notifyMovies: pRow["notify_movies"],
            notifySeasons: pRow["notify_seasons"],
            notifyEpisodes: pRow["notify_episodes"]
        )

        return RawSQLiteInspection(
            sqliteVersion: sqliteVersion,
            foreignKeyCheckEmpty: fkEmpty,
            integrityCheckOK: integrityOK,
            restoreGeneration: generation,
            restoreRevision: revision,
            tableCounts: counts,
            mediaRows: mediaRows,
            aliasRows: aliasRows,
            genreRows: genreRows,
            seasonRows: seasonRows,
            episodeRows: episodeRows,
            libraryRows: libraryRows,
            favoriteRows: favoriteRows,
            ratingRows: ratingRows,
            movieViewingRows: movieViewingRows,
            seriesCompletionRows: seriesCompletionRows,
            abandonedSeriesExternalIDs: abandonedExternalIDs,
            episodeViewingRowsChronological: episodeViewingChrono,
            releaseEventRows: releaseEvents,
            retainedMediaCount: counts["retained_media"] ?? -1,
            seasonCacheStateCount: counts["season_cache_state"] ?? -1,
            foundationShellCount: counts["foundation_media_items"] ?? -1,
            preferences: prefs
        )
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

enum ConformanceHarnessError: Error {
    case repositoryRootNotFound(String)
}
