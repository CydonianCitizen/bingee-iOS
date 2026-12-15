import Foundation
import GRDB

extension PersonalTrackingStore {
    // MARK: - M2.07: Coherent Collection Projections

    /// Reads a coherent offline snapshot of all five collections (Watching, Watch Later, Watched,
    /// Favorites, Abandoned) inside a single SQLite read transaction.
    func collectionsSnapshot(asOf date: CivilDate? = nil) async throws -> CollectionsSnapshot {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionsSnapshot(db, today: today)
        }
    }

    /// Observes coherent snapshots of all five collections across committed mutations and
    /// deterministic `refreshProjections()` civil-day/timezone invalidations.
    func observeCollections(asOf date: CivilDate? = nil) -> RefreshableObservation<CollectionsSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { candidate, previous in
                guard let previous else { return true }
                guard (candidate.restoreGeneration, candidate.mutationRevision)
                    >= (previous.restoreGeneration, previous.mutationRevision)
                else { return false }
                return candidate != previous
            }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionsSnapshot(db, today: today)
        }
    }

    /// Reads filtered and deterministically sorted items for one collection from a single snapshot.
    func collectionItems(
        in collection: CollectionKind,
        filter: CollectionFilter = CollectionFilter(),
        asOf date: CivilDate? = nil
    ) async throws -> [CollectionItem] {
        try await collectionsSnapshot(asOf: date).items(in: collection, filter: filter)
    }

    /// Observes filtered and sorted items for one collection across committed mutations and
    /// deterministic `refreshProjections()` invalidations.
    func observeCollectionItems(
        in collection: CollectionKind,
        filter: CollectionFilter = CollectionFilter(),
        asOf date: CivilDate? = nil
    ) -> RefreshableObservation<[CollectionItem]> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionsSnapshot(db, today: today).items(in: collection, filter: filter)
        }
    }

    /// Reads bounded dashboard previews (default limit: 7 items per collection) and coherent counts.
    func collectionsDashboardPreview(
        limit: Int = CollectionsDashboardPreview.defaultLimit,
        asOf date: CivilDate? = nil
    ) async throws -> CollectionsDashboardPreview {
        try await collectionsSnapshot(asOf: date).dashboardPreview(limit: limit)
    }

    /// Observes bounded dashboard previews and coherent counts across mutations and civil-day refreshes.
    func observeCollectionsDashboardPreview(
        limit: Int = CollectionsDashboardPreview.defaultLimit,
        asOf date: CivilDate? = nil
    ) -> RefreshableObservation<CollectionsDashboardPreview> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { candidate, previous in
                guard let previous else { return true }
                guard (candidate.restoreGeneration, candidate.mutationRevision)
                    >= (previous.restoreGeneration, previous.mutationRevision)
                else { return false }
                return candidate != previous
            }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchCollectionsSnapshot(db, today: today).dashboardPreview(limit: limit)
        }
    }

    // MARK: - M2.07: Persisted Portable Collection Display Modes (DOMAIN-PREF-001)

    func portablePreferences() async throws -> PortablePreferences {
        try await database.read(PortableStore.preferences)
    }

    func observePortablePreferences() -> AsyncValueObservation<PortablePreferences> {
        database.observeDistinct(PortableStore.preferences)
    }

    func collectionDisplayModes() async throws -> PortablePreferences.DisplayModes {
        try await database.read { db in
            try PortableStore.preferences(db).displayModes
        }
    }

    func observeCollectionDisplayModes() -> AsyncValueObservation<PortablePreferences.DisplayModes> {
        database.observeDistinct { db in
            try PortableStore.preferences(db).displayModes
        }
    }

    /// Updates one or more of the six portable collection display modes inside a single fenced transaction,
    /// preserving all unrelated preferences and avoiding a revision increment on no-op writes.
    @discardableResult
    func setCollectionDisplayModes(
        _ updates: [(PortablePreferences.CollectionDisplayPreference, PortablePreferences.DisplayMode)],
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences.DisplayModes {
        try await database.writeConditional(expecting: fence) { db in
            let current = try PortableStore.preferences(db)
            var updatedModes = current.displayModes
            for (preference, mode) in updates {
                updatedModes = updatedModes.updating(preference, to: mode)
            }
            if updatedModes == current.displayModes {
                return (current.displayModes, false)
            }
            let updatedPrefs = current.updating(displayModes: updatedModes)
            try PortableStore.setPreferences(db, updatedPrefs)
            return (updatedModes, true)
        }
    }

    /// Updates one of the six portable collection display modes inside a fenced transaction,
    /// preserving all unrelated preferences and avoiding a revision increment on no-op writes.
    @discardableResult
    func setCollectionDisplayMode(
        _ mode: PortablePreferences.DisplayMode,
        for preference: PortablePreferences.CollectionDisplayPreference,
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences.DisplayModes {
        try await setCollectionDisplayModes([(preference, mode)], expecting: fence)
    }

    // MARK: - M3.09: Portable Preferences Mutations (DOMAIN-PREF-001)

    /// Atomically updates portable preferences inside a fenced transaction,
    /// avoiding a revision increment on no-op writes.
    @discardableResult
    func updatePortablePreferences(
        expecting fence: WriteFence? = nil,
        _ transform: @escaping @Sendable (PortablePreferences) -> PortablePreferences
    ) async throws -> PortablePreferences {
        try await database.writeConditional(expecting: fence) { db in
            let current = try PortableStore.preferences(db)
            let updated = transform(current)
            if updated == current {
                return (current, false)
            }
            try PortableStore.setPreferences(db, updated)
            return (updated, true)
        }
    }

    @discardableResult
    func setTheme(
        _ theme: PortablePreferences.Theme,
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences {
        try await updatePortablePreferences(expecting: fence) { current in
            PortablePreferences(
                theme: theme,
                language: current.language,
                hideEpisodeSpoilers: current.hideEpisodeSpoilers,
                displayModes: current.displayModes,
                notificationLeadDays: current.notificationLeadDays,
                notifyMovieReleases: current.notifyMovieReleases,
                notifySeasonPremieres: current.notifySeasonPremieres,
                notifyEpisodeAirings: current.notifyEpisodeAirings
            )
        }
    }

    @discardableResult
    func setLanguage(
        _ language: PortablePreferences.Language,
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences {
        try await updatePortablePreferences(expecting: fence) { current in
            PortablePreferences(
                theme: current.theme,
                language: language,
                hideEpisodeSpoilers: current.hideEpisodeSpoilers,
                displayModes: current.displayModes,
                notificationLeadDays: current.notificationLeadDays,
                notifyMovieReleases: current.notifyMovieReleases,
                notifySeasonPremieres: current.notifySeasonPremieres,
                notifyEpisodeAirings: current.notifyEpisodeAirings
            )
        }
    }

    @discardableResult
    func setHideEpisodeSpoilers(
        _ hideSpoilers: Bool,
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences {
        try await updatePortablePreferences(expecting: fence) { current in
            PortablePreferences(
                theme: current.theme,
                language: current.language,
                hideEpisodeSpoilers: hideSpoilers,
                displayModes: current.displayModes,
                notificationLeadDays: current.notificationLeadDays,
                notifyMovieReleases: current.notifyMovieReleases,
                notifySeasonPremieres: current.notifySeasonPremieres,
                notifyEpisodeAirings: current.notifyEpisodeAirings
            )
        }
    }

    @discardableResult
    func setNotificationPreferences(
        movieReleases: Bool? = nil,
        seasonPremieres: Bool? = nil,
        episodeAirings: Bool? = nil,
        leadDays: PortablePreferences.NotificationLeadDays? = nil,
        expecting fence: WriteFence? = nil
    ) async throws -> PortablePreferences {
        try await updatePortablePreferences(expecting: fence) { current in
            PortablePreferences(
                theme: current.theme,
                language: current.language,
                hideEpisodeSpoilers: current.hideEpisodeSpoilers,
                displayModes: current.displayModes,
                notificationLeadDays: leadDays ?? current.notificationLeadDays,
                notifyMovieReleases: movieReleases ?? current.notifyMovieReleases,
                notifySeasonPremieres: seasonPremieres ?? current.notifySeasonPremieres,
                notifyEpisodeAirings: episodeAirings ?? current.notifyEpisodeAirings
            )
        }
    }

    // MARK: - M2.08: Continue Watching Projection & Atomic Mark-Next

    /// Reads a coherent Continue Watching projection snapshot inside one SQLite read transaction.
    func continueWatchingSnapshot(asOf date: CivilDate? = nil) async throws -> ContinueWatchingSnapshot {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchContinueWatchingSnapshot(db, today: today)
        }
    }

    /// Observes coherent Continue Watching snapshots across committed mutations and
    /// deterministic `refreshProjections()` civil-day/timezone invalidations.
    func observeContinueWatching(asOf date: CivilDate? = nil) -> RefreshableObservation<ContinueWatchingSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { candidate, previous in
                guard let previous else { return true }
                guard (candidate.restoreGeneration, candidate.mutationRevision)
                    >= (previous.restoreGeneration, previous.mutationRevision)
                else { return false }
                return candidate != previous
            }
        ) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchContinueWatchingSnapshot(db, today: today)
        }
    }

    /// Atomically validates the displayed Continue Watching target inside the write transaction,
    /// marks the exact intended next episode watched if still eligible and unwatched, reconciles
    /// series completion, and returns a reusable R-13 `EpisodeMarkUndoToken` only for a newly inserted viewing.
    /// Never silently marks a different episode when the projected target is stale.
    func markNextEpisodeWatched(
        for entry: ContinueWatchingEntry,
        requireExactRevision: Bool = false,
        expecting fence: WriteFence? = nil
    ) async throws -> ContinueWatchingMarkNextOutcome {
        let seriesExternalID = try Self.tmdbSeriesExternalID(entry.seriesReference)
        let targetEpisodeExternalID = try Self.tmdbExternalID(entry.nextEpisode.reference.identifier)
        let expectedEpisodeRef = entry.nextEpisode.reference
        let expectedGeneration = entry.snapshotGeneration
        let expectedRevision = entry.snapshotRevision
        let now = clock
        let zone = timeZone

        let committed = try await database.writeConditionalDetailed(expecting: fence) { db -> (ContinueWatchingMarkNextOutcome, Bool) in
            let state = try Self.fetchCoordinationCoordinates(db)
            if state.generation != expectedGeneration {
                return (
                    .rejected(.staleRestoreGeneration(expected: expectedGeneration, actual: state.generation)),
                    false
                )
            }
            if requireExactRevision && state.revision != expectedRevision {
                return (
                    .rejected(.staleMutationRevision(expected: expectedRevision, actual: state.revision)),
                    false
                )
            }

            guard let mediaID = try Self.resolveMediaID(db, kind: .tvSeries, externalID: seriesExternalID) else {
                return (.rejected(.seriesNotEligible), false)
            }
            guard try Self.fetchMembership(db, mediaID: mediaID) != nil,
                  try !Self.fetchIsAbandoned(db, mediaID: mediaID)
            else {
                return (.rejected(.seriesNotEligible), false)
            }

            let sampledNow = now()
            let today = try Self.resolveToday(sampledNow, timeZone: zone())
            let historicalCompletion = try Self.fetchSeriesCompletion(db, mediaID: mediaID)
            let seriesData = try Self.fetchSingleSeriesContinueWatchingData(db, mediaID: mediaID)

            let evaluation = SeriesProgressPolicy.evaluateSeries(
                seasons: seriesData.seasonInputs,
                isInLibrary: true,
                isAbandoned: false,
                historicalCompletion: historicalCompletion,
                today: today
            )

            guard let selected = ContinueWatchingPolicy.selectEpisodes(
                evaluation: evaluation,
                episodes: seriesData.episodeCandidates,
                today: today
            ) else {
                return (.rejected(.seriesNotEligible), false)
            }

            guard selected.nextEpisode.reference == expectedEpisodeRef else {
                return (
                    .rejected(.targetEpisodeMismatch(
                        expected: expectedEpisodeRef,
                        actual: selected.nextEpisode.reference
                    )),
                    false
                )
            }

            guard let targetEpisodeID = seriesData.episodeIDByExternalID[targetEpisodeExternalID] else {
                return (.rejected(.seriesNotEligible), false)
            }
            if try Self.fetchEpisodeViewing(db, episodeID: targetEpisodeID) != nil {
                return (.rejected(.seriesNotEligible), false)
            }

            try db.execute(
                sql: "INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)",
                arguments: [targetEpisodeID.value, sampledNow.epochSeconds, sampledNow.nanoseconds]
            )
            _ = try Self.reconcileSeriesCompletion(db, mediaID: mediaID, now: sampledNow, today: today)

            return (
                .marked(EpisodeMarkResult(
                    viewing: EpisodeViewing(watchedAt: sampledNow),
                    didInsert: true,
                    undoToken: nil
                )),
                true
            )
        }

        if committed.didMutate, case .marked(let markResult) = committed.value {
            let token = EpisodeMarkUndoToken(
                episode: expectedEpisodeRef,
                watchedAt: markResult.viewing.watchedAt,
                restoreGeneration: committed.generation,
                mutationRevision: committed.revision
            )
            return .marked(EpisodeMarkResult(
                viewing: markResult.viewing,
                didInsert: true,
                undoToken: token
            ))
        }
        return committed.value
    }

    // MARK: - Internal Set-Based Projection Queries

    enum ProjectionSQL {
        static let collectionCandidates = """
            WITH candidate_media(media_id) AS (
                SELECT media_id FROM library_membership
                UNION
                SELECT media_id FROM favorites
            )
            SELECT m.id,
                   m.kind,
                   m.title,
                   m.original_title,
                   m.poster_url,
                   m.release_day,
                   (SELECT min(CAST(a.external_id AS TEXT)) FROM media_aliases a WHERE a.media_id = m.id) AS primary_ext,
                   l.added_s AS member_s,
                   l.added_ns AS member_ns,
                   f.media_id IS NOT NULL AS is_favorite,
                   f.added_s AS favorite_s,
                   f.added_ns AS favorite_ns,
                   r.value AS rating_value,
                   r.rated_s,
                   r.rated_ns,
                   r.updated_s,
                   r.updated_ns,
                   mv.watched_s AS movie_watched_s,
                   mv.watched_ns AS movie_watched_ns,
                   mv.watched_day AS movie_watched_day,
                   sc.completed_s,
                   sc.completed_ns,
                   sc.watched_day AS completed_day,
                   ab.media_id IS NOT NULL AS is_abandoned
            FROM candidate_media cm
            JOIN media m ON m.id = cm.media_id
            LEFT JOIN library_membership l ON l.media_id = m.id
            LEFT JOIN favorites f ON f.media_id = m.id
            LEFT JOIN ratings r ON r.media_id = m.id
            LEFT JOIN movie_viewing mv ON mv.media_id = m.id
            LEFT JOIN series_completion sc ON sc.media_id = m.id
            LEFT JOIN abandoned_series ab ON ab.media_id = m.id
            """

        static let collectionSeriesSeasons = """
            WITH candidate_series(media_id) AS (
                SELECT l.media_id FROM library_membership l CROSS JOIN media m ON m.id = l.media_id WHERE m.kind = 'SERIES'
                UNION
                SELECT f.media_id FROM favorites f CROSS JOIN media m ON m.id = f.media_id WHERE m.kind = 'SERIES'
            )
            \(seasonSummaryRows)
            """

        static let seasonSummaryRows = """
            SELECT s.media_id,
                   s.position AS season_position,
                   s.declared_count,
                   s.is_known_empty,
                   COUNT(e.id) AS stored_count,
                   COALESCE(SUM(CASE WHEN e.id IS NOT NULL AND e.air_day IS NOT NULL AND e.air_day > ? THEN 1 ELSE 0 END), 0) AS future_count,
                   COALESCE(SUM(CASE WHEN e.id IS NOT NULL AND (e.air_day IS NULL OR e.air_day <= ?) THEN 1 ELSE 0 END), 0) AS trackable_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL THEN 1 ELSE 0 END), 0) AS watched_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL AND (e.air_day IS NULL OR e.air_day <= ?) THEN 1 ELSE 0 END), 0) AS watched_trackable_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL AND e.air_day IS NOT NULL AND e.air_day > ? THEN 1 ELSE 0 END), 0) AS watched_future_count
            FROM candidate_series cs
            CROSS JOIN seasons s ON s.media_id = cs.media_id
            LEFT JOIN episodes e ON e.season_id = s.id
            LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
            GROUP BY s.id
            ORDER BY s.media_id ASC, s.position ASC
            """

        static let continueWatchingSeriesHeaders = """
            SELECT m.id,
                   m.title,
                   m.original_title,
                   m.poster_url,
                   (SELECT min(CAST(a.external_id AS TEXT)) FROM media_aliases a WHERE a.media_id = m.id) AS primary_ext,
                   sc.completed_s,
                   sc.completed_ns,
                   sc.watched_day AS completed_day
            FROM library_membership l
            CROSS JOIN media m ON m.id = l.media_id
            LEFT JOIN abandoned_series ab ON ab.media_id = m.id
            LEFT JOIN series_completion sc ON sc.media_id = m.id
            WHERE m.kind = 'SERIES'
              AND ab.media_id IS NULL
            """

        static let continueWatchingSeriesSeasons = """
            SELECT s.media_id,
                   s.position AS season_position,
                   s.declared_count,
                   s.is_known_empty,
                   COUNT(e.id) AS stored_count,
                   COALESCE(SUM(CASE WHEN e.id IS NOT NULL AND e.air_day IS NOT NULL AND e.air_day > ? THEN 1 ELSE 0 END), 0) AS future_count,
                   COALESCE(SUM(CASE WHEN e.id IS NOT NULL AND (e.air_day IS NULL OR e.air_day <= ?) THEN 1 ELSE 0 END), 0) AS trackable_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL THEN 1 ELSE 0 END), 0) AS watched_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL AND (e.air_day IS NULL OR e.air_day <= ?) THEN 1 ELSE 0 END), 0) AS watched_trackable_count,
                   COALESCE(SUM(CASE WHEN ev.episode_id IS NOT NULL AND e.air_day IS NOT NULL AND e.air_day > ? THEN 1 ELSE 0 END), 0) AS watched_future_count
            FROM library_membership l
            CROSS JOIN media m ON m.id = l.media_id
            LEFT JOIN abandoned_series ab ON ab.media_id = m.id
            CROSS JOIN seasons s ON s.media_id = m.id
            LEFT JOIN episodes e ON e.season_id = s.id
            LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
            WHERE m.kind = 'SERIES'
              AND ab.media_id IS NULL
            GROUP BY s.id
            ORDER BY s.media_id ASC, s.position ASC
            """

        static let continueWatchingNextEpisodes = """
            WITH ranked_next AS (
                SELECT s.media_id,
                       s.external_id AS season_ext,
                       s.position AS season_position,
                       e.external_id AS episode_ext,
                       e.position AS episode_position,
                       e.title,
                       e.air_day,
                       e.still_url,
                       ROW_NUMBER() OVER (
                           PARTITION BY s.media_id
                           ORDER BY s.position ASC, e.position ASC
                       ) AS rn
                FROM library_membership l
                CROSS JOIN media m ON m.id = l.media_id
                LEFT JOIN abandoned_series ab ON ab.media_id = m.id
                CROSS JOIN seasons s ON s.media_id = m.id
                CROSS JOIN episodes e ON e.season_id = s.id
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE m.kind = 'SERIES'
                  AND ab.media_id IS NULL
                  AND s.position > 0
                  AND ev.episode_id IS NULL
                  AND (e.air_day IS NULL OR e.air_day <= ?)
            )
            SELECT media_id, season_ext, season_position, episode_ext, episode_position, title, air_day, still_url
            FROM ranked_next
            WHERE rn = 1
            """

        static let continueWatchingLastWatchedEpisodes = """
            WITH ranked_last AS (
                SELECT s.media_id,
                       s.external_id AS season_ext,
                       s.position AS season_position,
                       e.external_id AS episode_ext,
                       e.position AS episode_position,
                       e.title,
                       e.air_day,
                       e.still_url,
                       ev.watched_s,
                       ev.watched_ns,
                       ROW_NUMBER() OVER (
                           PARTITION BY s.media_id
                           ORDER BY ev.watched_s DESC, ev.watched_ns DESC, s.position DESC, e.position DESC
                       ) AS rn
                FROM library_membership l
                CROSS JOIN media m ON m.id = l.media_id
                LEFT JOIN abandoned_series ab ON ab.media_id = m.id
                CROSS JOIN seasons s ON s.media_id = m.id
                CROSS JOIN episodes e ON e.season_id = s.id
                CROSS JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE m.kind = 'SERIES'
                  AND ab.media_id IS NULL
                  AND s.position > 0
                  AND (e.air_day IS NULL OR e.air_day <= ?)
            )
            SELECT media_id, season_ext, season_position, episode_ext, episode_position,
                   title, air_day, still_url, watched_s, watched_ns
            FROM ranked_last
            WHERE rn = 1
            """
    }

    static func fetchCoordinationCoordinates(_ db: Database) throws -> (generation: Int64, revision: Int64) {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT generation, revision FROM restore_state WHERE singleton = 1"
        ) else {
            throw PersistenceError.invalidRecord
        }
        return (row["generation"], row["revision"])
    }

    private static func fetchSeasonSummariesByMedia(
        _ db: Database,
        sql: String,
        today: CivilDate
    ) throws -> [Int64: [SeasonProgressSummary]] {
        let day = today.epochDay
        let rows = try Row.fetchAll(db, sql: sql, arguments: [day, day, day, day])
        var result: [Int64: [SeasonProgressSummary]] = [:]
        for row in rows {
            let mediaID: Int64 = row["media_id"]
            let summary = try seasonSummary(row)
            result[mediaID, default: []].append(summary)
        }
        return result
    }

    static func seasonSummary(_ row: Row) throws -> SeasonProgressSummary {
        guard let seasonNumber = SeasonNumber(row["season_position"]) else {
            throw PersistenceError.invalidRecord
        }
        let declaredCoverage = try decodeSeasonCoverage(
            declaredRaw: row["declared_count"],
            isKnownEmpty: row["is_known_empty"]
        )
        return SeriesProgressPolicy.summarizeSeason(
            seasonNumber: seasonNumber,
            declaredCoverage: declaredCoverage,
            storedEpisodeCount: row["stored_count"],
            futureEpisodeCount: row["future_count"],
            trackableEpisodeCount: row["trackable_count"],
            watchedEpisodeCount: row["watched_count"],
            watchedTrackableEpisodeCount: row["watched_trackable_count"],
            watchedFutureEpisodeCount: row["watched_future_count"]
        )
    }

    static func fetchCollectionsSnapshot(
        _ db: Database,
        today: CivilDate
    ) throws -> CollectionsSnapshot {
        let coords = try fetchCoordinationCoordinates(db)
        let candidateRows = try Row.fetchAll(db, sql: ProjectionSQL.collectionCandidates)

        guard !candidateRows.isEmpty else {
            return CollectionsSnapshot(
                restoreGeneration: coords.generation,
                mutationRevision: coords.revision,
                evaluatedOn: today,
                watching: [],
                watchLater: [],
                watched: [],
                favorites: [],
                abandoned: []
            )
        }

        let hasAnySeries = candidateRows.contains { ($0["kind"] as String?) == MediaKind.tvSeries.portableName }
        let seasonSummariesByMedia: [Int64: [SeasonProgressSummary]]
        if hasAnySeries {
            seasonSummariesByMedia = try fetchSeasonSummariesByMedia(
                db,
                sql: ProjectionSQL.collectionSeriesSeasons,
                today: today
            )
        } else {
            seasonSummariesByMedia = [:]
        }

        var watching: [CollectionItem] = []
        var watchLater: [CollectionItem] = []
        var watched: [CollectionItem] = []
        var favorites: [CollectionItem] = []
        var abandoned: [CollectionItem] = []

        for row in candidateRows {
            let mediaID: Int64 = row["id"]
            let primaryRef = try decodePrimaryReference(row)
            let kind = primaryRef.kind
            let title = try row.requiredText("title")
            let originalTitle = try row.exactText("original_title")
            let posterURL = try row.exactText("poster_url")
            let releaseDate = row.civilDate("release_day")

            let membership = try row.optionalInstant(seconds: "member_s", nanos: "member_ns")
                .map(LibraryMembership.init(addedAt:))
            let isFavorite: Bool = row["is_favorite"]
            let favorite: Favorite? = isFavorite
                ? Favorite(addedAt: try row.optionalInstant(seconds: "favorite_s", nanos: "favorite_ns"))
                : nil

            let rating: PersonalRating?
            if let ratingValue: Int32 = row["rating_value"] {
                let ratedAt = try row.instant(seconds: "rated_s", nanos: "rated_ns")
                let updatedAt = try row.instant(seconds: "updated_s", nanos: "updated_ns")
                guard let parsed = PersonalRating(value: ratingValue, ratedAt: ratedAt, updatedAt: updatedAt) else {
                    throw PersistenceError.invalidRecord
                }
                rating = parsed
            } else {
                rating = nil
            }

            let movieViewing: MovieViewing?
            if let watchedAt = try row.optionalInstant(seconds: "movie_watched_s", nanos: "movie_watched_ns") {
                movieViewing = MovieViewing(watchedAt: watchedAt, watchedDate: row.civilDate("movie_watched_day"))
            } else {
                movieViewing = nil
            }

            let seriesProgress: SeriesProgressEvaluation?
            if kind == .tvSeries {
                let historicalCompletion: SeriesCompletion?
                if let completedAt = try row.optionalInstant(seconds: "completed_s", nanos: "completed_ns") {
                    historicalCompletion = SeriesCompletion(
                        completedAt: completedAt,
                        watchedDate: row.civilDate("completed_day")
                    )
                } else {
                    historicalCompletion = nil
                }
                let isAbandoned: Bool = row["is_abandoned"]
                seriesProgress = SeriesProgressPolicy.evaluateSeries(
                    seasonSummaries: seasonSummariesByMedia[mediaID] ?? [],
                    isInLibrary: membership != nil,
                    isAbandoned: isAbandoned,
                    historicalCompletion: historicalCompletion
                )
            } else {
                seriesProgress = nil
            }

            let trackingStatus = CollectionProjectionPolicy.trackingStatus(
                kind: kind,
                isInLibrary: membership != nil,
                movieViewing: movieViewing,
                seriesProgress: seriesProgress
            )
            let progressFraction = CollectionProjectionPolicy.progressFraction(
                kind: kind,
                movieViewing: movieViewing,
                seriesProgress: seriesProgress
            )

            let item = CollectionItem(
                primaryReference: primaryRef,
                title: title,
                originalTitle: originalTitle,
                posterURL: posterURL,
                releaseDate: releaseDate,
                membership: membership,
                favorite: favorite,
                rating: rating,
                movieViewing: movieViewing,
                seriesProgress: seriesProgress,
                trackingStatus: trackingStatus,
                progressFraction: progressFraction
            )

            if let trackingStatus {
                switch trackingStatus {
                case .watching: watching.append(item)
                case .watchLater: watchLater.append(item)
                case .watched: watched.append(item)
                case .abandoned: abandoned.append(item)
                }
            }
            if item.isFavorite {
                favorites.append(item)
            }
        }

        watching.sort { CollectionProjectionPolicy.isOrderedBefore($0, $1, in: .watching, sort: .recentlyAddedDescending) }
        watchLater.sort { CollectionProjectionPolicy.isOrderedBefore($0, $1, in: .watchLater, sort: .recentlyAddedDescending) }
        watched.sort { CollectionProjectionPolicy.isOrderedBefore($0, $1, in: .watched, sort: .recentlyAddedDescending) }
        favorites.sort { CollectionProjectionPolicy.isOrderedBefore($0, $1, in: .favorites, sort: .recentlyAddedDescending) }
        abandoned.sort { CollectionProjectionPolicy.isOrderedBefore($0, $1, in: .abandoned, sort: .recentlyAddedDescending) }

        return CollectionsSnapshot(
            restoreGeneration: coords.generation,
            mutationRevision: coords.revision,
            evaluatedOn: today,
            watching: watching,
            watchLater: watchLater,
            watched: watched,
            favorites: favorites,
            abandoned: abandoned
        )
    }

    private struct ActiveSeriesHeader {
        let mediaID: Int64
        let primaryReference: MediaReference
        let title: ExactText
        let originalTitle: ExactText?
        let posterURL: ExactText?
        let evaluation: SeriesProgressEvaluation
    }

    static func fetchContinueWatchingSnapshot(
        _ db: Database,
        today: CivilDate
    ) throws -> ContinueWatchingSnapshot {
        let coords = try fetchCoordinationCoordinates(db)
        let headerRows = try Row.fetchAll(db, sql: ProjectionSQL.continueWatchingSeriesHeaders)
        guard !headerRows.isEmpty else {
            return ContinueWatchingSnapshot(
                restoreGeneration: coords.generation,
                mutationRevision: coords.revision,
                evaluatedOn: today,
                entries: []
            )
        }

        let seasonSummariesByMedia = try fetchSeasonSummariesByMedia(
            db,
            sql: ProjectionSQL.continueWatchingSeriesSeasons,
            today: today
        )

        var qualifying: [ActiveSeriesHeader] = []
        qualifying.reserveCapacity(headerRows.count)

        for row in headerRows {
            let mediaID: Int64 = row["id"]
            guard let primaryExt: String = row["primary_ext"],
                  let identifier = ExternalIdentifier(provider: .tmdb, literal: primaryExt)
            else {
                throw PersistenceError.invalidRecord
            }
            let historicalCompletion: SeriesCompletion?
            if let completedAt = try row.optionalInstant(seconds: "completed_s", nanos: "completed_ns") {
                historicalCompletion = SeriesCompletion(
                    completedAt: completedAt,
                    watchedDate: row.civilDate("completed_day")
                )
            } else {
                historicalCompletion = nil
            }

            let evaluation = SeriesProgressPolicy.evaluateSeries(
                seasonSummaries: seasonSummariesByMedia[mediaID] ?? [],
                isInLibrary: true,
                isAbandoned: false,
                historicalCompletion: historicalCompletion
            )

            guard evaluation.trackingStatus == .watching,
                  evaluation.watchedTrackableRegularEpisodeCount >= 1,
                  evaluation.watchedTrackableRegularEpisodeCount < evaluation.trackableRegularEpisodeCount
            else {
                continue
            }

            qualifying.append(ActiveSeriesHeader(
                mediaID: mediaID,
                primaryReference: MediaReference(kind: .tvSeries, identifier: identifier),
                title: try row.requiredText("title"),
                originalTitle: try row.exactText("original_title"),
                posterURL: try row.exactText("poster_url"),
                evaluation: evaluation
            ))
        }

        guard !qualifying.isEmpty else {
            return ContinueWatchingSnapshot(
                restoreGeneration: coords.generation,
                mutationRevision: coords.revision,
                evaluatedOn: today,
                entries: []
            )
        }

        let day = today.epochDay
        let nextRows = try Row.fetchAll(db, sql: ProjectionSQL.continueWatchingNextEpisodes, arguments: [day])
        var nextByMedia: [Int64: ContinueWatchingEpisodeSummary] = [:]
        nextByMedia.reserveCapacity(nextRows.count)
        for row in nextRows {
            let mediaID: Int64 = row["media_id"]
            nextByMedia[mediaID] = try decodeContinueWatchingEpisode(row)
        }

        let lastRows = try Row.fetchAll(db, sql: ProjectionSQL.continueWatchingLastWatchedEpisodes, arguments: [day])
        var lastByMedia: [Int64: ContinueWatchingLastWatched] = [:]
        lastByMedia.reserveCapacity(lastRows.count)
        for row in lastRows {
            let mediaID: Int64 = row["media_id"]
            let episode = try decodeContinueWatchingEpisode(row)
            let watchedAt = try row.instant(seconds: "watched_s", nanos: "watched_ns")
            lastByMedia[mediaID] = ContinueWatchingLastWatched(episode: episode, watchedAt: watchedAt)
        }

        var entries: [ContinueWatchingEntry] = []
        entries.reserveCapacity(qualifying.count)

        for header in qualifying {
            guard let nextEpisode = nextByMedia[header.mediaID],
                  let lastWatched = lastByMedia[header.mediaID]
            else {
                continue
            }
            let progressFraction = CollectionProjectionPolicy.progressFraction(
                kind: .tvSeries,
                movieViewing: nil,
                seriesProgress: header.evaluation
            )
            entries.append(ContinueWatchingEntry(
                seriesReference: header.primaryReference,
                title: header.title,
                originalTitle: header.originalTitle,
                posterURL: header.posterURL,
                nextEpisode: nextEpisode,
                lastWatched: lastWatched,
                progress: header.evaluation,
                progressFraction: progressFraction,
                snapshotGeneration: coords.generation,
                snapshotRevision: coords.revision,
                evaluatedOn: today
            ))
        }

        entries.sort(by: ContinueWatchingPolicy.domainOrder)

        return ContinueWatchingSnapshot(
            restoreGeneration: coords.generation,
            mutationRevision: coords.revision,
            evaluatedOn: today,
            entries: entries
        )
    }

    private struct SingleSeriesContinueWatchingData {
        let seasonInputs: [SeasonProgressInput]
        let episodeCandidates: [ContinueWatchingEpisodeCandidate]
        let episodeIDByExternalID: [Int64: EpisodeLocalID]
    }

    private static func fetchSingleSeriesContinueWatchingData(
        _ db: Database,
        mediaID: MediaLocalID
    ) throws -> SingleSeriesContinueWatchingData {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT s.id AS season_id,
                       s.external_id AS season_ext,
                       s.position AS season_position,
                       s.declared_count,
                       s.is_known_empty,
                       e.id AS episode_id,
                       e.external_id AS episode_ext,
                       e.position AS episode_position,
                       e.title,
                       e.air_day,
                       e.still_url,
                       ev.watched_s,
                       ev.watched_ns
                FROM seasons s
                LEFT JOIN episodes e ON e.season_id = s.id
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE s.media_id = ?
                ORDER BY s.position ASC, e.position ASC
                """,
            arguments: [mediaID.value]
        )

        var seasonInputs: [SeasonProgressInput] = []
        var episodeCandidates: [ContinueWatchingEpisodeCandidate] = []
        var episodeIDByExternalID: [Int64: EpisodeLocalID] = [:]

        var currentSeasonID: Int64?
        var currentSeasonNumber: SeasonNumber?
        var currentSeasonRef: SeasonReference?
        var currentCoverage: SeasonCoverage?
        var currentEpisodes: [EpisodeProgressInput] = []

        func flushSeason() {
            guard let seasonNumber = currentSeasonNumber else { return }
            seasonInputs.append(SeasonProgressInput(
                seasonNumber: seasonNumber,
                declaredCoverage: currentCoverage,
                episodes: currentEpisodes
            ))
        }

        for row in rows {
            let seasonID: Int64 = row["season_id"]
            if seasonID != currentSeasonID {
                flushSeason()
                guard let seasonNumber = SeasonNumber(row["season_position"]) else {
                    throw PersistenceError.invalidRecord
                }
                let seasonExtID: Int64 = row["season_ext"]
                currentSeasonID = seasonID
                currentSeasonNumber = seasonNumber
                currentSeasonRef = SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID))
                currentCoverage = try decodeSeasonCoverage(
                    declaredRaw: row["declared_count"],
                    isKnownEmpty: row["is_known_empty"]
                )
                currentEpisodes = []
            }

            if let episodeRawID: Int64 = row["episode_id"],
               let seasonNumber = currentSeasonNumber,
               let seasonRef = currentSeasonRef
            {
                let episodeExtID: Int64 = row["episode_ext"]
                guard let episodeNumber = EpisodeNumber(row["episode_position"]) else {
                    throw PersistenceError.invalidRecord
                }
                let airDate = row.civilDate("air_day")
                let watchedAt = try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns")

                currentEpisodes.append(EpisodeProgressInput(airDate: airDate, isWatched: watchedAt != nil))
                episodeIDByExternalID[episodeExtID] = EpisodeLocalID(episodeRawID)

                let summary = ContinueWatchingEpisodeSummary(
                    reference: EpisodeReference(identifier: try PortableStore.tmdbIdentifier(episodeExtID)),
                    seasonReference: seasonRef,
                    seasonNumber: seasonNumber,
                    episodeNumber: episodeNumber,
                    title: try row.requiredText("title"),
                    airDate: airDate,
                    stillURL: try row.exactText("still_url")
                )
                episodeCandidates.append(ContinueWatchingEpisodeCandidate(summary: summary, watchedAt: watchedAt))
            }
        }
        flushSeason()

        return SingleSeriesContinueWatchingData(
            seasonInputs: seasonInputs,
            episodeCandidates: episodeCandidates,
            episodeIDByExternalID: episodeIDByExternalID
        )
    }

    private static func decodeContinueWatchingEpisode(_ row: Row) throws -> ContinueWatchingEpisodeSummary {
        let seasonExtID: Int64 = row["season_ext"]
        let episodeExtID: Int64 = row["episode_ext"]
        guard let seasonNumber = SeasonNumber(row["season_position"]),
              let episodeNumber = EpisodeNumber(row["episode_position"])
        else {
            throw PersistenceError.invalidRecord
        }
        return ContinueWatchingEpisodeSummary(
            reference: EpisodeReference(identifier: try PortableStore.tmdbIdentifier(episodeExtID)),
            seasonReference: SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID)),
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            title: try row.requiredText("title"),
            airDate: row.civilDate("air_day"),
            stillURL: try row.exactText("still_url")
        )
    }
}
