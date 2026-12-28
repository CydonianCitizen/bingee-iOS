import Foundation
import GRDB

/// Offline-first coherent episode entry inside a season section or episode detail projection.
struct MediaDetailsEpisode: Identifiable, Hashable, Sendable {
    var id: EpisodeReference { reference }

    let localID: EpisodeLocalID
    let reference: EpisodeReference
    let seasonReference: SeasonReference
    let seasonNumber: SeasonNumber
    let episodeNumber: EpisodeNumber
    let title: ExactText
    let overview: ExactText?
    let airDate: CivilDate?
    let runtime: RuntimeMinutes?
    let stillURL: ExactText?
    let viewing: EpisodeViewing?
    let isTrackable: Bool
    let isFuture: Bool

    var isWatched: Bool { viewing != nil }
    var isSpecial: Bool { seasonNumber.value == 0 }
}

/// Offline-first coherent season projection combining portable metadata, coverage summary, and stored episodes.
struct MediaDetailsSeason: Identifiable, Hashable, Sendable {
    var id: SeasonReference { reference }

    let localID: SeasonLocalID
    let reference: SeasonReference
    let seasonNumber: SeasonNumber
    let name: ExactText?
    let overview: ExactText?
    let posterURL: ExactText?
    let airDate: CivilDate?
    let summary: SeasonProgressSummary
    let episodes: [MediaDetailsEpisode]

    var isSpecial: Bool { seasonNumber.value == 0 }
    var unwatchedTrackableCount: Int {
        max(0, summary.trackableEpisodeCount - summary.watchedTrackableEpisodeCount)
    }
}

/// Single-transaction offline Details projection for a movie or TV series (M2.09 / M3.06 / M3.07).
/// Reuses `PortableStore`, `SeriesProgressPolicy`, `CollectionProjectionPolicy`, and `EpisodeTrackabilityPolicy`.
struct MediaDetailsSnapshot: Equatable, Sendable {
    let restoreGeneration: Int64
    let mutationRevision: Int64
    let evaluatedOn: CivilDate
    let localID: MediaLocalID
    let metadata: MediaItem.PortableMetadata
    let facts: PortableStore.MediaFacts
    let trackingStatus: LibraryTrackingStatus?
    let progressFraction: ProgressFraction?
    let seriesProgress: SeriesProgressEvaluation?
    /// Regular seasons (`1...N`) ascending followed by optional Specials (`0`) at the end.
    let seasons: [MediaDetailsSeason]
    fileprivate let previousEligibleCounts: [EpisodeLocalID: Int]
    /// Earliest unwatched trackable regular episode (`seasonNumber > 0`), if any exists locally.
    let nextEligibleEpisode: MediaDetailsEpisode?
    let hideEpisodeSpoilers: Bool
    /// Optional rich cache fields (populated by M4; `nil` in offline portable M3.3).
    let backdropURL: ExactText?
    let productionStatus: String?
    var seasonCount: Int32?
    var episodeCount: Int32?

    var primaryReference: MediaReference { metadata.aliases.primary }
    var kind: MediaKind { primaryReference.kind }
    var isInLibrary: Bool { facts.membership != nil }
    var isFavorite: Bool { facts.favorite != nil }
    var isAbandoned: Bool { facts.isAbandoned && isInLibrary }
    var writeFence: WriteFence { WriteFence(generation: restoreGeneration, language: nil, revision: mutationRevision) }

    /// Count of earlier unwatched trackable regular episodes strictly before `target`.
    /// Always `0` for specials (`seasonNumber == 0`).
    func markPreviousEligibleCount(before target: MediaDetailsEpisode) -> Int {
        previousEligibleCounts[target.localID] ?? 0
    }
}

/// Single-transaction offline projection for an individual stored episode (M3.07).
struct EpisodeDetailsSnapshot: Equatable, Sendable {
    let restoreGeneration: Int64
    let mutationRevision: Int64
    let evaluatedOn: CivilDate
    let seriesReference: MediaReference
    let seriesTitle: ExactText
    let seriesPosterURL: ExactText?
    let seasonReference: SeasonReference
    let seasonName: ExactText?
    let episode: MediaDetailsEpisode
    let previousEligibleRegularCount: Int
    let hideEpisodeSpoilers: Bool

    var writeFence: WriteFence { WriteFence(generation: restoreGeneration, language: nil, revision: mutationRevision) }
}

/// Single-transaction coherent snapshot for Collection screens combining all five collections
/// and the six portable display preferences.
struct CollectionScreenSnapshot: Equatable, Sendable {
    let collections: CollectionsSnapshot
    let displayModes: PortablePreferences.DisplayModes

    var restoreGeneration: Int64 { collections.restoreGeneration }
    var mutationRevision: Int64 { collections.mutationRevision }
    var evaluatedOn: CivilDate { collections.evaluatedOn }
    var writeFence: WriteFence { WriteFence(generation: restoreGeneration, language: nil, revision: mutationRevision) }
}

extension PersonalTrackingStore {
    // MARK: - M3.06 / M3.07: Coherent Details & Episode Projections

    func mediaDetailsSnapshot(
        for reference: MediaReference,
        asOf date: CivilDate? = nil
    ) async throws -> MediaDetailsSnapshot? {
        try await mediaDetailsState(for: reference, asOf: date).value
    }

    func mediaDetailsState(
        for reference: MediaReference,
        asOf date: CivilDate? = nil
    ) async throws -> FencedValue<MediaDetailsSnapshot?> {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchMediaDetailsSnapshot(db, reference: reference, today: today)
        }
    }

    func observeMediaDetails(
        for reference: MediaReference,
        asOf date: CivilDate? = nil
    ) -> RefreshableObservation<FencedValue<MediaDetailsSnapshot?>> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { Self.shouldEmit($0, after: $1) { ($0.generation, $0.revision) } }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchMediaDetailsSnapshot(db, reference: reference, today: today)
        }
    }

    func episodeDetailsSnapshot(
        series: MediaReference,
        episode: EpisodeReference,
        asOf date: CivilDate? = nil
    ) async throws -> EpisodeDetailsSnapshot? {
        try await episodeDetailsState(series: series, episode: episode, asOf: date).value
    }

    func episodeDetailsState(
        series: MediaReference, episode: EpisodeReference,
        asOf date: CivilDate? = nil
    ) async throws -> FencedValue<EpisodeDetailsSnapshot?> {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchEpisodeDetailsSnapshot(db, series: series, episode: episode, today: today)
        }
    }

    func observeEpisodeDetails(
        series: MediaReference,
        episode: EpisodeReference,
        asOf date: CivilDate? = nil
    ) -> RefreshableObservation<FencedValue<EpisodeDetailsSnapshot?>> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { Self.shouldEmit($0, after: $1) { ($0.generation, $0.revision) } }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchEpisodeDetailsSnapshot(db, series: series, episode: episode, today: today)
        }
    }

    // MARK: - M3.08: Coherent Collection Screen Projection

    func collectionScreenSnapshot(asOf date: CivilDate? = nil) async throws -> CollectionScreenSnapshot {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionScreenSnapshot(db, today: today)
        }
    }

    func observeCollectionScreen(asOf date: CivilDate? = nil) -> RefreshableObservation<CollectionScreenSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { Self.shouldEmit($0, after: $1) { ($0.restoreGeneration, $0.mutationRevision) } }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionScreenSnapshot(db, today: today)
        }
    }

    // MARK: - Internal Single-Transaction Fetchers

    private static func fetchCollectionScreenSnapshot(
        _ db: Database,
        today: CivilDate
    ) throws -> CollectionScreenSnapshot {
        let collections = try Self.fetchCollectionsSnapshot(db, today: today)
        let preferences = try PortableStore.preferences(db)
        return CollectionScreenSnapshot(
            collections: collections,
            displayModes: preferences.displayModes
        )
    }

    private static func fetchMediaDetailsSnapshot(
        _ db: Database,
        reference: MediaReference,
        today: CivilDate
    ) throws -> FencedValue<MediaDetailsSnapshot?> {
        let coords = try Self.fetchCoordinationCoordinates(db)
        guard let mediaID = try PortableStore.resolveMedia(db, reference: reference),
              let metadata = try PortableStore.media(db, id: mediaID),
              let facts = try PortableStore.mediaFacts(db, id: mediaID)
        else {
            return FencedValue(value: nil, generation: coords.generation, revision: coords.revision)
        }
        let preferences = try PortableStore.preferences(db)

        let kind = metadata.aliases.primary.kind
        let seasons: [MediaDetailsSeason]
        let seriesProgress: SeriesProgressEvaluation?
        let nextEligibleEpisode: MediaDetailsEpisode?

        var previousCounts: [EpisodeLocalID: Int] = [:]
        if kind == .tvSeries {
            let loadedSeasons = try Self.fetchDetailsSeasons(
                db, mediaID: mediaID, today: today, previousCounts: &previousCounts
            )
            let regular = loadedSeasons.filter { !$0.isSpecial }
            let specials = loadedSeasons.filter(\.isSpecial)
            seasons = regular + specials
            let summaries = loadedSeasons.map(\.summary)
            seriesProgress = SeriesProgressPolicy.evaluateSeries(
                seasonSummaries: summaries,
                isInLibrary: facts.membership != nil,
                isAbandoned: facts.isAbandoned,
                historicalCompletion: facts.seriesCompletion
            )
            nextEligibleEpisode = regular
                .lazy
                .flatMap(\.episodes)
                .first { $0.isTrackable && !$0.isWatched }
        } else {
            seasons = []
            seriesProgress = nil
            nextEligibleEpisode = nil
        }

        let trackingStatus = CollectionProjectionPolicy.trackingStatus(
            kind: kind,
            isInLibrary: facts.membership != nil,
            movieViewing: facts.movieViewing,
            seriesProgress: seriesProgress
        )
        let progressFraction = CollectionProjectionPolicy.progressFraction(
            kind: kind,
            movieViewing: facts.movieViewing,
            seriesProgress: seriesProgress
        )

        let rich = try Row.fetchOne(db, sql: "SELECT * FROM media_details WHERE media_id=?", arguments: [mediaID.value])
        let backdrop: String? = rich?["backdrop"]
        let snapshot = MediaDetailsSnapshot(
            restoreGeneration: coords.generation,
            mutationRevision: coords.revision,
            evaluatedOn: today,
            localID: mediaID,
            metadata: metadata,
            facts: facts,
            trackingStatus: trackingStatus,
            progressFraction: progressFraction,
            seriesProgress: seriesProgress,
            seasons: seasons,
            previousEligibleCounts: previousCounts,
            nextEligibleEpisode: nextEligibleEpisode,
            hideEpisodeSpoilers: preferences.hideEpisodeSpoilers,
            backdropURL: backdrop.map { ExactText($0) },
            productionStatus: rich?["status"],
            seasonCount: rich?["season_count"],
            episodeCount: rich?["episode_count"]
        )
        return FencedValue(value: snapshot, generation: coords.generation, revision: coords.revision)
    }

    private static func fetchDetailsSeasons(
        _ db: Database,
        mediaID: MediaLocalID,
        today: CivilDate,
        previousCounts: inout [EpisodeLocalID: Int]
    ) throws -> [MediaDetailsSeason] {
        let seasonRows = try Row.fetchAll(
            db,
            sql: """
                SELECT id, external_id, position, name, overview, poster_url, air_day, declared_count, is_known_empty
                FROM seasons
                WHERE media_id = ?
                ORDER BY position ASC
                """,
            arguments: [mediaID.value]
        )
        guard !seasonRows.isEmpty else { return [] }

        let episodeRows = try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, e.season_id, s.external_id AS season_ext, s.position AS season_position,
                       e.external_id, e.position, e.title, e.overview, e.air_day, e.runtime_minutes, e.still_url,
                       ev.watched_s, ev.watched_ns
                FROM episodes e
                JOIN seasons s ON s.id = e.season_id
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE s.media_id = ? AND e.is_withdrawn = 0
                ORDER BY s.position ASC, e.position ASC
                """,
            arguments: [mediaID.value]
        )

        var episodesBySeason: [Int64: [MediaDetailsEpisode]] = [:]
        // The query orders regular episodes by season and episode position.
        var eligible = 0
        for row in episodeRows {
            try Task.checkCancellation()
            let seasonID: Int64 = row["season_id"]
            let seasonExtID: Int64 = row["season_ext"]
            let episodeExtID: Int64 = row["external_id"]
            guard let seasonNumber = SeasonNumber(row["season_position"]),
                  let episodeNumber = EpisodeNumber(row["position"])
            else {
                throw PersistenceError.invalidRecord
            }
            let airDate = row.civilDate("air_day")
            let watchedAt = try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns")
            let viewing = watchedAt.map(EpisodeViewing.init(watchedAt:))
            let isFuture = EpisodeTrackabilityPolicy.isFuture(airDate: airDate, today: today)
            let episode = MediaDetailsEpisode(
                localID: EpisodeLocalID(row["id"]),
                reference: EpisodeReference(identifier: try PortableStore.tmdbIdentifier(episodeExtID)),
                seasonReference: SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID)),
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                title: try row.requiredText("title"),
                overview: try row.exactText("overview"),
                airDate: airDate,
                runtime: row.runtime(),
                stillURL: try row.exactText("still_url"),
                viewing: viewing,
                isTrackable: !isFuture,
                isFuture: isFuture
            )
            if !episode.isSpecial {
                previousCounts[episode.localID] = eligible
                if episode.isTrackable && !episode.isWatched { eligible += 1 }
            }
            episodesBySeason[seasonID, default: []].append(episode)
        }

        var result: [MediaDetailsSeason] = []
        result.reserveCapacity(seasonRows.count)

        for row in seasonRows {
            let seasonID: Int64 = row["id"]
            let seasonExtID: Int64 = row["external_id"]
            guard let seasonNumber = SeasonNumber(row["position"]) else {
                throw PersistenceError.invalidRecord
            }
            let declaredCoverage = try decodeSeasonCoverage(
                declaredRaw: row["declared_count"],
                isKnownEmpty: row["is_known_empty"]
            )
            let episodes = episodesBySeason[seasonID] ?? []
            let summary = SeriesProgressPolicy.evaluateSeason(
                SeasonProgressInput(
                    seasonNumber: seasonNumber,
                    declaredCoverage: declaredCoverage,
                    episodes: episodes.map { EpisodeProgressInput(airDate: $0.airDate, isWatched: $0.isWatched) }
                ),
                today: today
            )
            result.append(MediaDetailsSeason(
                localID: SeasonLocalID(seasonID),
                reference: SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID)),
                seasonNumber: seasonNumber,
                name: try row.exactText("name"),
                overview: try row.exactText("overview"),
                posterURL: try row.exactText("poster_url"),
                airDate: row.civilDate("air_day"),
                summary: summary,
                episodes: episodes
            ))
        }
        return result
    }

    private static func fetchEpisodeDetailsSnapshot(
        _ db: Database,
        series: MediaReference,
        episode: EpisodeReference,
        today: CivilDate
    ) throws -> FencedValue<EpisodeDetailsSnapshot?> {
        let coords = try Self.fetchCoordinationCoordinates(db)
        guard series.kind == .tvSeries,
              let mediaID = try PortableStore.resolveMedia(db, reference: series),
              let metadata = try PortableStore.media(db, id: mediaID)
        else {
            return FencedValue(value: nil, generation: coords.generation, revision: coords.revision)
        }

        let episodeExternalID = try Self.tmdbExternalID(episode.identifier)
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT e.id, e.external_id, e.position, e.title, e.overview, e.air_day, e.runtime_minutes, e.still_url,
                       e.is_withdrawn, s.external_id AS season_ext, s.position AS season_position, s.name AS season_name,
                       ev.watched_s, ev.watched_ns
                FROM episodes e
                JOIN seasons s ON s.id = e.season_id
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE e.source = 'TMDB' AND e.external_id = ? AND s.media_id = ?
                """,
            arguments: [episodeExternalID, mediaID.value]
        ) else {
            return FencedValue(value: nil, generation: coords.generation, revision: coords.revision)
        }

        guard let seasonNumber = SeasonNumber(row["season_position"]),
              let episodeNumber = EpisodeNumber(row["position"])
        else {
            throw PersistenceError.invalidRecord
        }
        let seasonExtID: Int64 = row["season_ext"]
        let seasonReference = SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID))
        let airDate = row.civilDate("air_day")
        let watchedAt = try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns")
        let viewing = watchedAt.map(EpisodeViewing.init(watchedAt:))
        let isFuture = EpisodeTrackabilityPolicy.isFuture(airDate: airDate, today: today)
        let episodeEntry = MediaDetailsEpisode(
            localID: EpisodeLocalID(row["id"]),
            reference: EpisodeReference(identifier: try PortableStore.tmdbIdentifier(row["external_id"])),
            seasonReference: seasonReference,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            title: try row.requiredText("title"),
            overview: try row.exactText("overview"),
            airDate: airDate,
            runtime: row.runtime(),
            stillURL: try row.exactText("still_url"),
            viewing: viewing,
            isTrackable: !isFuture,
            isFuture: isFuture
        )

        let previousEligibleCount: Int
        let isWithdrawn: Bool = row["is_withdrawn"]
        if seasonNumber.value > 0, !isWithdrawn {
            previousEligibleCount = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*)
                    FROM episodes e
                    JOIN seasons s ON s.id = e.season_id
                    LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                    WHERE s.media_id = ? AND e.is_withdrawn = 0
                      AND s.position > 0
                      AND (s.position < ? OR (s.position = ? AND e.position < ?))
                      AND ev.episode_id IS NULL
                      AND (e.air_day IS NULL OR e.air_day <= ?)
                    """,
                arguments: [
                    mediaID.value,
                    seasonNumber.value,
                    seasonNumber.value,
                    episodeNumber.value,
                    today.epochDay
                ]
            ) ?? 0
        } else {
            previousEligibleCount = 0
        }

        let preferences = try PortableStore.preferences(db)
        let snapshot = EpisodeDetailsSnapshot(
            restoreGeneration: coords.generation,
            mutationRevision: coords.revision,
            evaluatedOn: today,
            seriesReference: metadata.aliases.primary,
            seriesTitle: metadata.title,
            seriesPosterURL: metadata.posterURL,
            seasonReference: seasonReference,
            seasonName: try row.exactText("season_name"),
            episode: episodeEntry,
            previousEligibleRegularCount: previousEligibleCount,
            hideEpisodeSpoilers: preferences.hideEpisodeSpoilers
        )
        return FencedValue(value: snapshot, generation: coords.generation, revision: coords.revision)
    }
}
