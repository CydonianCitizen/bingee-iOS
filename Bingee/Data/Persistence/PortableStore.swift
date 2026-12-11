import Foundation
import GRDB

/// Mappings operate on the caller's transaction. Composition and fencing belong to AppDatabase.
enum PortableStore {
    enum ImportVersion: Int, Comparable, Sendable {
        case v1 = 1, v2, v3

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum RetentionReason: String, CaseIterable, Comparable, Sendable {
        case metadataOnly = "METADATA_ONLY"
        case positiveSeriesRuntime = "POSITIVE_SERIES_RUNTIME"

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct ImportRetention: Hashable, Sendable {
        let sourceVersion: ImportVersion
        let reasons: Set<RetentionReason>

        init?(sourceVersion: ImportVersion, reasons: Set<RetentionReason>) {
            guard !reasons.isEmpty else { return nil }
            self.sourceVersion = sourceVersion
            self.reasons = reasons
        }
    }

    struct RetainedMedia: Equatable, Sendable {
        let id: MediaLocalID
        let version: ImportVersion
        let reason: RetentionReason
    }

    struct RetainedSeriesRuntime: Equatable, Sendable {
        let id: MediaLocalID
        let runtime: RuntimeMinutes
        let sourceVersion: ImportVersion?
    }

    struct PortableRecordCounts: Equatable, Sendable {
        let media: Int
        let seasons: Int
        let episodes: Int
        let library: Int
        let movieProgress: Int
        let seriesProgress: Int
        let abandonedSeries: Int
        let episodeProgress: Int
        let ratings: Int
    }

    struct ExportEligibilityInputs: Equatable, Sendable {
        let metadataOnlyMedia: [RetainedMedia]
        let positiveSeriesRuntimes: [RetainedSeriesRuntime]
        let recordCounts: PortableRecordCounts
    }

    struct MediaFacts: Equatable, Sendable {
        var membership: LibraryMembership?
        var favorite: Favorite?
        var rating: PersonalRating?
        var movieViewing: MovieViewing?
        var seriesCompletion: SeriesCompletion?
        var isAbandoned = false
    }

    struct SeasonRecord: Sendable {
        let id: SeasonLocalID
        let series: MediaLocalID
        let position: SeasonNumber
        let metadata: SeasonMetadata
    }

    struct SeasonMetadata: Equatable, Sendable {
        var name: ExactText?
        var overview: ExactText?
        var posterURL: ExactText?
        var airDate: CivilDate?
    }

    struct EpisodeRecord: Sendable {
        let id: EpisodeLocalID
        let season: SeasonLocalID
        let position: EpisodeNumber
        let metadata: EpisodeMetadata
    }

    struct EpisodeMetadata: Equatable, Sendable {
        let title: ExactText
        var overview: ExactText?
        var airDate: CivilDate?
        var runtime: RuntimeMinutes?
        var stillURL: ExactText?
    }

    struct Coverage: Equatable, Sendable {
        enum State: Equatable, Sendable { case unknown, partial, complete, knownEmpty }

        let declared: SeasonCoverage?
        let storedEpisodeCount: Int

        var state: State {
            if declared?.isKnownEmpty == true, storedEpisodeCount == 0 { return .knownEmpty }
            if declared?.hasCompleteCoverage(storedEpisodeCount: storedEpisodeCount) == true { return .complete }
            return storedEpisodeCount == 0 ? .unknown : .partial
        }
    }

    enum ReleaseEventTarget: Equatable, Sendable {
        case movieRelease(media: MediaLocalID)
        case seasonPremiere(media: MediaLocalID, season: SeasonLocalID)
        case episodeAiring(media: MediaLocalID, season: SeasonLocalID, episode: EpisodeLocalID)
    }

    struct ReleaseEventRecord: Equatable, Sendable {
        let target: ReleaseEventTarget
        let eventDate: CivilDate
    }

    static func insertMedia(
        _ db: Database,
        metadata: MediaItem.PortableMetadata,
        retention: ImportRetention? = nil
    ) throws -> MediaLocalID {
        let kind = metadata.aliases.primary.kind
        let aliases = try metadata.aliases.references.map { try tmdbID($0.identifier) }
        guard metadata.genres.allSatisfy({ $0.identity == nil || $0.identity?.provider == .tmdb }) else {
            throw PersistenceError.unsupportedProvider
        }
        if let retention, retention.reasons.contains(.positiveSeriesRuntime) {
            guard kind == .tvSeries, metadata.runtime != nil else { throw PersistenceError.invalidRecord }
        }
        try db.execute(sql: """
            INSERT INTO media (kind, title, original_title, overview, poster_url, release_day, runtime_minutes)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                kind.portableName, metadata.title.bytes, metadata.originalTitle?.bytes, metadata.overview?.bytes,
                metadata.posterURL?.bytes, metadata.releaseDate?.epochDay, metadata.runtime?.value
            ])
        let id = db.lastInsertedRowID
        for alias in aliases {
            try db.execute(
                sql: "INSERT INTO media_aliases VALUES ('TMDB', ?, ?, ?)",
                arguments: [kind.portableName, alias, id]
            )
        }
        for (position, genre) in metadata.genres.enumerated() {
            try db.execute(
                sql: "INSERT INTO media_genres VALUES (?, ?, ?, ?, ?)",
                arguments: [id, position, genre.name.bytes, genre.identity?.provider.rawValue, genre.identity?.id]
            )
        }
        if let retention {
            for reason in retention.reasons.sorted() {
                try db.execute(
                    sql: "INSERT INTO retained_media (media_id, source_version, reason) VALUES (?, ?, ?)",
                    arguments: [id, retention.sourceVersion.rawValue, reason.rawValue]
                )
            }
        }
        return MediaLocalID(id)
    }

    static func resolveMedia(_ db: Database, reference: MediaReference) throws -> MediaLocalID? {
        try Int64.fetchOne(db, sql: """
            SELECT media_id FROM media_aliases WHERE source = 'TMDB' AND kind = ? AND external_id = ?
            """, arguments: [reference.kind.portableName, try tmdbID(reference.identifier)]).map(MediaLocalID.init)
    }

    static func media(_ db: Database, id: MediaLocalID) throws -> MediaItem.PortableMetadata? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM media WHERE id = ?", arguments: [id.value])
        else { return nil }
        guard let kind = MediaKind(portableName: row["kind"]) else { throw PersistenceError.invalidRecord }
        let aliases = try Int64.fetchAll(db, sql: """
            SELECT external_id FROM media_aliases WHERE media_id = ?
            """, arguments: [id.value]).map { MediaReference(kind: kind, identifier: try tmdbIdentifier($0)) }
        let genres = try Row.fetchAll(db, sql: """
            SELECT name, source, genre_id FROM media_genres WHERE media_id = ? ORDER BY position
            """, arguments: [id.value]).map { row -> GenreLabel in
            let sourceRaw: String? = row["source"]
            let genreID: Int64? = row["genre_id"]
            let identity: GenreIdentity?
            if sourceRaw == nil && genreID == nil {
                identity = nil
            } else if let sourceRaw, let genreID,
                      let provider = ExternalProvider(rawValue: sourceRaw),
                      let parsed = GenreIdentity(provider: provider, id: genreID)
            {
                identity = parsed
            } else {
                throw PersistenceError.invalidRecord
            }
            guard let genre = try GenreLabel(name: row.requiredText("name"), identity: identity)
            else { throw PersistenceError.invalidRecord }
            return genre
        }
        guard let group = MediaAliases(aliases),
              let metadata = try MediaItem.PortableMetadata(
                aliases: group, title: row.requiredText("title"), originalTitle: row.exactText("original_title"),
                overview: row.exactText("overview"), posterURL: row.exactText("poster_url"),
                releaseDate: row.civilDate("release_day"), runtime: row.runtime(), genres: genres)
        else { throw PersistenceError.invalidRecord }
        return metadata
    }

    static func insertSeason(
        _ db: Database, identity: SeasonIdentity, metadata: SeasonMetadata, coverage: SeasonCoverage?
    ) throws -> SeasonLocalID {
        guard let series = try resolveMedia(db, reference: identity.series)
        else { throw PersistenceError.missingParent }
        try validateText(metadata.name, metadata.overview, artwork: metadata.posterURL)
        try db.execute(sql: """
            INSERT INTO seasons (media_id,source,external_id,position,name,overview,poster_url,air_day,declared_count,is_known_empty)
            VALUES (?, 'TMDB', ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                series.value, try tmdbID(identity.reference.identifier), identity.number.value,
                metadata.name?.bytes, metadata.overview?.bytes, metadata.posterURL?.bytes, metadata.airDate?.epochDay,
                coverage?.declaredEpisodeCount, coverage?.isKnownEmpty ?? false
            ])
        return SeasonLocalID(db.lastInsertedRowID)
    }

    static func season(_ db: Database, reference: SeasonReference) throws -> SeasonRecord? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT * FROM seasons WHERE source = 'TMDB' AND external_id = ?",
            arguments: [try tmdbID(reference.identifier)]
        ) else { return nil }
        guard let position = SeasonNumber(row["position"]) else { throw PersistenceError.invalidRecord }
        return try SeasonRecord(
            id: SeasonLocalID(row["id"]), series: MediaLocalID(row["media_id"]), position: position,
            metadata: SeasonMetadata(
                name: row.exactText("name"), overview: row.exactText("overview"),
                posterURL: row.exactText("poster_url"), airDate: row.civilDate("air_day"))
        )
    }

    static func insertEpisode(
        _ db: Database, identity: EpisodeIdentity, metadata: EpisodeMetadata
    ) throws -> EpisodeLocalID {
        guard let seasonID = try Int64.fetchOne(
            db,
            sql: "SELECT id FROM seasons WHERE source = 'TMDB' AND external_id = ?",
            arguments: [try tmdbID(identity.season.identifier)]
        ) else { throw PersistenceError.missingParent }
        try validateText(metadata.title, metadata.overview, artwork: metadata.stillURL)
        try db.execute(sql: """
            INSERT INTO episodes (season_id,source,external_id,position,title,overview,air_day,runtime_minutes,still_url)
            VALUES (?, 'TMDB', ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                seasonID, try tmdbID(identity.reference.identifier), identity.number.value, metadata.title.bytes,
                metadata.overview?.bytes, metadata.airDate?.epochDay, metadata.runtime?.value, metadata.stillURL?.bytes
            ])
        return EpisodeLocalID(db.lastInsertedRowID)
    }

    static func episode(_ db: Database, reference: EpisodeReference) throws -> EpisodeRecord? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT * FROM episodes WHERE source = 'TMDB' AND external_id = ?",
            arguments: [try tmdbID(reference.identifier)]
        ) else { return nil }
        guard let position = EpisodeNumber(row["position"]) else { throw PersistenceError.invalidRecord }
        return try EpisodeRecord(
            id: EpisodeLocalID(row["id"]), season: SeasonLocalID(row["season_id"]), position: position,
            metadata: EpisodeMetadata(
                title: row.requiredText("title"), overview: row.exactText("overview"),
                airDate: row.civilDate("air_day"), runtime: row.runtime(), stillURL: row.exactText("still_url"))
        )
    }

    static func coverage(_ db: Database, season: SeasonLocalID) throws -> Coverage? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT declared_count, is_known_empty,
                   (SELECT count(*) FROM episodes WHERE season_id = seasons.id) AS stored_count
            FROM seasons WHERE id = ?
            """, arguments: [season.value])
        else { return nil }
        let count: Int32? = row["declared_count"]
        return Coverage(
            declared: count.flatMap { SeasonCoverage(declaredEpisodeCount: $0, isKnownEmpty: row["is_known_empty"]) },
            storedEpisodeCount: row["stored_count"]
        )
    }

    static func setCoverage(_ db: Database, season: SeasonLocalID, coverage: SeasonCoverage?) throws {
        try db.execute(sql: """
            UPDATE seasons SET declared_count = ?, is_known_empty = ? WHERE id = ?
            """, arguments: [coverage?.declaredEpisodeCount, coverage?.isKnownEmpty ?? false, season.value])
        guard db.changesCount == 1 else { throw PersistenceError.missingParent }
    }

    static func insertReleaseEvent(_ db: Database, event: ReleaseEventRecord) throws {
        switch event.target {
        case .movieRelease(let media):
            try db.execute(sql: """
                INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                VALUES (?, NULL, NULL, 'MOVIE_RELEASE', ?)
                """, arguments: [media.value, event.eventDate.epochDay])
        case .seasonPremiere(let media, let season):
            try db.execute(sql: """
                INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                VALUES (?, ?, NULL, 'SEASON_PREMIERE', ?)
                """, arguments: [media.value, season.value, event.eventDate.epochDay])
        case .episodeAiring(let media, let season, let episode):
            try db.execute(sql: """
                INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                VALUES (?, ?, ?, 'EPISODE_AIRING', ?)
                """, arguments: [media.value, season.value, episode.value, event.eventDate.epochDay])
        }
    }

    static func releaseEvents(_ db: Database) throws -> [ReleaseEventRecord] {
        try Row.fetchAll(db, sql: """
            SELECT media_id, season_id, episode_id, event_type, event_day
            FROM release_events ORDER BY event_day, event_type, media_id, id
            """).map { row in
            guard let date = row.civilDate("event_day") else { throw PersistenceError.invalidRecord }
            let media = MediaLocalID(row["media_id"])
            let type: String = row["event_type"]
            let target: ReleaseEventTarget
            switch type {
            case "MOVIE_RELEASE":
                target = .movieRelease(media: media)
            case "SEASON_PREMIERE":
                guard let seasonID: Int64 = row["season_id"] else { throw PersistenceError.invalidRecord }
                target = .seasonPremiere(media: media, season: SeasonLocalID(seasonID))
            case "EPISODE_AIRING":
                guard let seasonID: Int64 = row["season_id"], let episodeID: Int64 = row["episode_id"]
                else { throw PersistenceError.invalidRecord }
                target = .episodeAiring(media: media, season: SeasonLocalID(seasonID), episode: EpisodeLocalID(episodeID))
            default:
                throw PersistenceError.invalidRecord
            }
            return ReleaseEventRecord(target: target, eventDate: date)
        }
    }

    static func retainedMedia(_ db: Database) throws -> [RetainedMedia] {
        try Row.fetchAll(
            db,
            sql: "SELECT media_id, source_version, reason FROM retained_media ORDER BY media_id, reason"
        ).map(Self.mapRetainedMedia)
    }

    /// Evaluates live committed persistence state for downstream D-02 Option A export eligibility.
    static func exportEligibilityInputs(_ db: Database) throws -> ExportEligibilityInputs {
        let metadataOnly = try Row.fetchAll(db, sql: """
            SELECT r.media_id, r.source_version, r.reason
            FROM retained_media r
            WHERE r.reason = 'METADATA_ONLY'
              AND NOT EXISTS (SELECT 1 FROM library_membership l WHERE l.media_id = r.media_id)
              AND NOT EXISTS (SELECT 1 FROM favorites f WHERE f.media_id = r.media_id)
              AND NOT EXISTS (SELECT 1 FROM ratings rt WHERE rt.media_id = r.media_id)
              AND NOT EXISTS (SELECT 1 FROM movie_viewing mv WHERE mv.media_id = r.media_id)
              AND NOT EXISTS (SELECT 1 FROM series_completion sc WHERE sc.media_id = r.media_id)
              AND NOT EXISTS (SELECT 1 FROM abandoned_series ab WHERE ab.media_id = r.media_id)
              AND NOT EXISTS (
                  SELECT 1 FROM seasons s
                  JOIN episodes e ON e.season_id = s.id
                  JOIN episode_viewing ev ON ev.episode_id = e.id
                  WHERE s.media_id = r.media_id
              )
            ORDER BY r.media_id
            """).map(Self.mapRetainedMedia)

        let seriesRuntimes = try Row.fetchAll(db, sql: """
            SELECT m.id, m.runtime_minutes, r.source_version
            FROM media m
            LEFT JOIN retained_media r
              ON r.media_id = m.id AND r.reason = 'POSITIVE_SERIES_RUNTIME'
            WHERE m.kind = 'SERIES' AND m.runtime_minutes IS NOT NULL
            ORDER BY m.id
            """).map { row -> RetainedSeriesRuntime in
            guard let runtime = row.runtime() else { throw PersistenceError.invalidRecord }
            let rawVersion: Int? = row["source_version"]
            let version: ImportVersion?
            if let rawVersion {
                guard let parsed = ImportVersion(rawValue: rawVersion) else { throw PersistenceError.invalidRecord }
                version = parsed
            } else {
                version = nil
            }
            return RetainedSeriesRuntime(id: MediaLocalID(row["id"]), runtime: runtime, sourceVersion: version)
        }

        let counts = try recordCounts(db)
        return ExportEligibilityInputs(
            metadataOnlyMedia: metadataOnly,
            positiveSeriesRuntimes: seriesRuntimes,
            recordCounts: counts
        )
    }

    static func recordCounts(_ db: Database) throws -> PortableRecordCounts {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT
                (SELECT count(*) FROM media) AS media,
                (SELECT count(*) FROM seasons) AS seasons,
                (SELECT count(*) FROM episodes) AS episodes,
                (SELECT count(*) FROM library_membership) AS library,
                (SELECT count(*) FROM movie_viewing) AS movie_progress,
                (SELECT count(*) FROM series_completion) AS series_progress,
                (SELECT count(*) FROM abandoned_series) AS abandoned_series,
                (SELECT count(*) FROM episode_viewing) AS episode_progress,
                (SELECT count(*) FROM ratings) AS ratings
            """) else { throw PersistenceError.invalidRecord }
        return PortableRecordCounts(
            media: row["media"],
            seasons: row["seasons"],
            episodes: row["episodes"],
            library: row["library"],
            movieProgress: row["movie_progress"],
            seriesProgress: row["series_progress"],
            abandonedSeries: row["abandoned_series"],
            episodeProgress: row["episode_progress"],
            ratings: row["ratings"]
        )
    }

    /// Removes disposable cache media that have neither personal facts nor imported retention.
    @discardableResult
    static func pruneDisposableCacheMedia(_ db: Database) throws -> Int {
        try db.execute(sql: """
            DELETE FROM media
            WHERE NOT EXISTS (SELECT 1 FROM retained_media r WHERE r.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM library_membership l WHERE l.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM favorites f WHERE f.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM ratings rt WHERE rt.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM movie_viewing mv WHERE mv.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM series_completion sc WHERE sc.media_id = media.id)
              AND NOT EXISTS (SELECT 1 FROM abandoned_series ab WHERE ab.media_id = media.id)
              AND NOT EXISTS (
                  SELECT 1 FROM seasons s
                  JOIN episodes e ON e.season_id = s.id
                  JOIN episode_viewing ev ON ev.episode_id = e.id
                  WHERE s.media_id = media.id
              )
            """)
        return db.changesCount
    }

    /// Clears all portable, derived, retention, and disposable technical rows inside a replace transaction.
    /// `portable_preferences` is updated in place and `restore_state` survives replacement.
    /// Deferred cleanup obligations for future migrations: when M4 adds `media_details`, M6 adds
    /// `calendar_refresh_state`, `background_refresh_attempts`, and `notification_deliveries`, or M7 adds
    /// `import_provenance_refs` / TV Time staging tables, each new table must be added here and to sentinel tests.
    static func clearPortableAndTechnicalTables(_ db: Database) throws {
        try db.execute(sql: """
            DELETE FROM release_events;
            DELETE FROM season_cache_state;
            DELETE FROM media;
            DELETE FROM foundation_media_items;
            """)
    }

    private static func mapRetainedMedia(_ row: Row) throws -> RetainedMedia {
        guard let version = ImportVersion(rawValue: row["source_version"]),
              let reason = RetentionReason(rawValue: row["reason"])
        else { throw PersistenceError.invalidRecord }
        return RetainedMedia(id: MediaLocalID(row["media_id"]), version: version, reason: reason)
    }

    static func tmdbID(_ identifier: ExternalIdentifier) throws -> Int64 {
        guard identifier.provider == .tmdb else { throw PersistenceError.unsupportedProvider }
        guard let id = Int64(identifier.canonical.string), id > 0 else { throw PersistenceError.invalidRecord }
        return id
    }

    static func tmdbIdentifier(_ id: Int64) throws -> ExternalIdentifier {
        guard let identifier = ExternalIdentifier(provider: .tmdb, literal: String(id))
        else { throw PersistenceError.invalidRecord }
        return identifier
    }

    private static func validateText(_ first: ExactText?, _ second: ExactText?, artwork: ExactText?) throws {
        guard (first?.utf16Count ?? 0) <= 8192, (second?.utf16Count ?? 0) <= 8192,
              (artwork?.utf16Count ?? 0) <= 2048
        else { throw PersistenceError.invalidRecord }
    }
}

extension ExactText {
    var utf8Bytes: Data { Data(string.utf8) }
}

private extension ExactText {
    var bytes: Data { utf8Bytes }
}

extension Row {
    func exactText(_ column: String) throws -> ExactText? {
        guard let data: Data = self[column] else { return nil }
        guard let string = String(data: data, encoding: .utf8) else { throw PersistenceError.invalidRecord }
        return ExactText(string)
    }

    func requiredText(_ column: String) throws -> ExactText {
        guard let text = try exactText(column) else { throw PersistenceError.invalidRecord }
        return text
    }

    func exactText(atIndex index: Int) throws -> ExactText? {
        guard let data: Data = self[index] else { return nil }
        guard let string = String(data: data, encoding: .utf8) else { throw PersistenceError.invalidRecord }
        return ExactText(string)
    }

    func requiredText(atIndex index: Int) throws -> ExactText {
        guard let text = try exactText(atIndex: index) else { throw PersistenceError.invalidRecord }
        return text
    }

    func civilDate(_ column: String) -> CivilDate? {
        (self[column] as Int64?).flatMap(CivilDate.init(epochDay:))
    }

    func civilDate(atIndex index: Int) -> CivilDate? {
        (self[index] as Int64?).flatMap(CivilDate.init(epochDay:))
    }

    func runtime() -> RuntimeMinutes? {
        (self["runtime_minutes"] as Int32?).flatMap(RuntimeMinutes.init)
    }

    func runtime(atIndex index: Int) -> RuntimeMinutes? {
        (self[index] as Int32?).flatMap(RuntimeMinutes.init)
    }

    func instant(seconds: String, nanos: String) throws -> PortableInstant {
        guard let value = try optionalInstant(seconds: seconds, nanos: nanos)
        else { throw PersistenceError.invalidRecord }
        return value
    }

    func optionalInstant(seconds: String, nanos: String) throws -> PortableInstant? {
        let second: Int64? = self[seconds]
        let nanosecond: Int32? = self[nanos]
        if second == nil && nanosecond == nil { return nil }
        guard let second, let nanosecond,
              let instant = PortableInstant(epochSeconds: second, nanoseconds: nanosecond)
        else { throw PersistenceError.invalidRecord }
        return instant
    }
}
