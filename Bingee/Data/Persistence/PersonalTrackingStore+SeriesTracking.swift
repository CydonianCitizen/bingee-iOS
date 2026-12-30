import Foundation
import GRDB

extension PersonalTrackingStore {
    // MARK: - M2.04: Episode & Season Tracking

    /// Marks a single stored episode watched at the current instant (DOMAIN-PROGRESS-001).
    /// - Missing `airDate` or `airDate <= today` is trackable; future episodes cannot receive new watched rows.
    /// - Repeated marks preserve the existing `watchedAt` (including previously watched episodes whose `airDate` later moved to the future),
    ///   do not advance database revision, and issue `undoToken == nil`.
    /// - Reconciles `series_completion` atomically only when a new viewing row is inserted for a regular episode (`seasonNumber > 0`).
    func markEpisodeWatched(
        reference: EpisodeReference,
        expecting fence: WriteFence? = nil
    ) async throws -> EpisodeMarkResult {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        let zone = timeZone
        let committed = try await database.writeConditionalDetailed(expecting: fence) { db -> ((EpisodeMarkResult, SeriesCompletion?), Bool) in
            guard let episode = try Self.resolveEpisodeRow(db, externalID: externalID) else {
                throw PersonalTrackingError.episodeNotFound(reference)
            }
            if let existing = try Self.fetchEpisodeViewing(db, episodeID: episode.id) {
                return ((EpisodeMarkResult(viewing: existing, didInsert: false, undoToken: nil), nil), false)
            }

            let sampledNow = now()
            let today = try Self.resolveToday(sampledNow, timeZone: zone())
            if let airDate = episode.airDate, EpisodeTrackabilityPolicy.isFuture(airDate: airDate, today: today) {
                throw PersonalTrackingError.futureEpisodeNotTrackable(airDate: airDate, today: today)
            }

            let priorCompletion: SeriesCompletion? = episode.seasonPosition.value > 0
                ? try Self.fetchSeriesCompletion(db, mediaID: episode.mediaID)
                : nil

            try db.execute(
                sql: "INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)",
                arguments: [episode.id.value, sampledNow.epochSeconds, sampledNow.nanoseconds]
            )
            if episode.seasonPosition.value > 0 {
                _ = try Self.reconcileSeriesCompletion(
                    db,
                    mediaID: episode.mediaID,
                    now: sampledNow,
                    today: today,
                    allowRemoval: false
                )
            }
            return (
                (EpisodeMarkResult(viewing: EpisodeViewing(watchedAt: sampledNow), didInsert: true, undoToken: nil), priorCompletion),
                true
            )
        }

        let (result, priorCompletion) = committed.value
        if result.didInsert {
            let token = EpisodeMarkUndoToken(
                episode: reference,
                watchedAt: result.viewing.watchedAt,
                restoreGeneration: committed.generation,
                mutationRevision: committed.revision,
                priorSeriesCompletion: priorCompletion
            )
            return EpisodeMarkResult(
                viewing: result.viewing,
                didInsert: true,
                undoToken: token
            )
        }
        return result
    }

    /// Removes the watched record for a single episode (DOMAIN-PROGRESS-001).
    /// Reconciles `series_completion` atomically when an existing regular episode viewing row is removed.
    /// Does not touch `series_completion` for specials (`seasonNumber == 0`) or no-op calls.
    @discardableResult
    func markEpisodeUnwatched(
        reference: EpisodeReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let episode = try Self.resolveEpisodeRow(db, externalID: externalID) else {
                return (false, false)
            }
            let removesEvidence = try Self.viewingSupportsCompletion(
                db, episodes: "SELECT ?", argument: episode.id.value
            )
            try db.execute(sql: "DELETE FROM episode_viewing WHERE episode_id = ?", arguments: [episode.id.value])
            let removed = db.changesCount > 0
            guard removed else {
                return (false, false)
            }
            if episode.seasonPosition.value > 0 {
                let sampledNow = now()
                let today = try Self.resolveToday(sampledNow, timeZone: zone())
                _ = try Self.reconcileSeriesCompletion(
                    db,
                    mediaID: episode.mediaID,
                    now: sampledNow,
                    today: today,
                    allowRemoval: removesEvidence
                )
            }
            return (true, true)
        }
    }

    /// Marks all eligible (`airDate == nil || airDate <= today`), currently unwatched stored episodes in `season`
    /// using one sampled timestamp (DOMAIN-PROGRESS-001).
    /// Preserves existing `watchedAt` on already-watched episodes, skips future episodes, never invents missing episodes,
    /// and reconciles `series_completion` only when marking regular-season episodes (`seasonNumber > 0`).
    func markSeasonWatched(
        reference: SeasonReference,
        expecting fence: WriteFence? = nil
    ) async throws -> BulkEpisodeMarkResult {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let season = try Self.resolveSeasonRow(db, externalID: externalID) else {
                throw PersonalTrackingError.seasonNotFound(reference)
            }
            let sampledNow = now()
            let today = try Self.resolveToday(sampledNow, timeZone: zone())

            let eligibleRows = try Row.fetchAll(
                db,
                sql: """
                    SELECT e.id, e.external_id
                    FROM episodes e
                    LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                    WHERE e.season_id = ? AND e.is_withdrawn = 0
                      AND ev.episode_id IS NULL
                      AND (e.air_day IS NULL OR e.air_day <= ?)
                    ORDER BY e.position ASC
                    """,
                arguments: [season.id.value, today.epochDay]
            )

            var markedReferences: [EpisodeReference] = []
            markedReferences.reserveCapacity(eligibleRows.count)
            if !eligibleRows.isEmpty {
                let statement = try db.makeStatement(
                    sql: "INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)"
                )
                for row in eligibleRows {
                    let episodeID: Int64 = row["id"]
                    let episodeExtID: Int64 = row["external_id"]
                    try statement.execute(arguments: [episodeID, sampledNow.epochSeconds, sampledNow.nanoseconds])
                    markedReferences.append(EpisodeReference(identifier: try PortableStore.tmdbIdentifier(episodeExtID)))
                }
            }

            let didMutate = !markedReferences.isEmpty
            let completion: SeriesCompletion?
            if didMutate && season.position.value > 0 {
                completion = try Self.reconcileSeriesCompletion(
                    db,
                    mediaID: season.mediaID,
                    now: sampledNow,
                    today: today,
                    allowRemoval: false
                ).completion
            } else {
                completion = try Self.fetchSeriesCompletion(db, mediaID: season.mediaID)
            }

            return (
                BulkEpisodeMarkResult(
                    markedCount: markedReferences.count,
                    sampledAt: sampledNow,
                    markedEpisodes: markedReferences,
                    seriesCompletion: completion
                ),
                didMutate
            )
        }
    }

    /// Clears every watched record belonging to `season`, including previously watched future-dated episodes (DOMAIN-PROGRESS-001).
    /// Reconciles `series_completion` only when removing regular-season viewing rows (`seasonNumber > 0`).
    @discardableResult
    func markSeasonUnwatched(
        reference: SeasonReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Int {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let season = try Self.resolveSeasonRow(db, externalID: externalID) else {
                return (0, false)
            }
            let removesEvidence = try Self.viewingSupportsCompletion(
                db, episodes: "SELECT id FROM episodes WHERE season_id = ?", argument: season.id.value
            )
            try db.execute(
                sql: "DELETE FROM episode_viewing WHERE episode_id IN (SELECT id FROM episodes WHERE season_id = ?)",
                arguments: [season.id.value]
            )
            let removedCount = db.changesCount
            guard removedCount > 0 else {
                return (0, false)
            }
            if season.position.value > 0 {
                let sampledNow = now()
                let today = try Self.resolveToday(sampledNow, timeZone: zone())
                _ = try Self.reconcileSeriesCompletion(
                    db,
                    mediaID: season.mediaID,
                    now: sampledNow,
                    today: today,
                    allowRemoval: removesEvidence
                )
            }
            return (removedCount, true)
        }
    }

    /// Marks all eligible (`airDate == nil || airDate <= today`), currently unwatched stored regular episodes
    /// in strictly earlier `(seasonNumber, episodeNumber)` positions before `target` using one sampled timestamp (DOMAIN-PROGRESS-001).
    /// A withdrawn `target` has no previous episodes: its stored number no longer belongs to the season's numbering.
    /// Excludes `target`, excludes specials (`seasonNumber == 0`), preserves existing `watchedAt`, and never invents missing episodes.
    func markPreviousEpisodesWatched(
        before target: EpisodeReference,
        expecting fence: WriteFence? = nil
    ) async throws -> BulkEpisodeMarkResult {
        let externalID = try Self.tmdbExternalID(target.identifier)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let episode = try Self.resolveEpisodeRow(db, externalID: externalID) else {
                throw PersonalTrackingError.episodeNotFound(target)
            }
            let sampledNow = now()
            let today = try Self.resolveToday(sampledNow, timeZone: zone())

            guard episode.seasonPosition.value > 0, !episode.isWithdrawn else {
                let completion = try Self.fetchSeriesCompletion(db, mediaID: episode.mediaID)
                return (
                    BulkEpisodeMarkResult(
                        markedCount: 0,
                        sampledAt: sampledNow,
                        markedEpisodes: [],
                        seriesCompletion: completion
                    ),
                    false
                )
            }

            let eligibleRows = try Row.fetchAll(
                db,
                sql: """
                    SELECT e.id, e.external_id
                    FROM episodes e
                    JOIN seasons s ON s.id = e.season_id
                    LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                    WHERE s.media_id = ? AND e.is_withdrawn = 0
                      AND s.position > 0
                      AND (s.position < ? OR (s.position = ? AND e.position < ?))
                      AND ev.episode_id IS NULL
                      AND (e.air_day IS NULL OR e.air_day <= ?)
                    ORDER BY s.position ASC, e.position ASC
                    """,
                arguments: [
                    episode.mediaID.value,
                    episode.seasonPosition.value,
                    episode.seasonPosition.value,
                    episode.episodePosition.value,
                    today.epochDay
                ]
            )

            var markedReferences: [EpisodeReference] = []
            markedReferences.reserveCapacity(eligibleRows.count)
            if !eligibleRows.isEmpty {
                let statement = try db.makeStatement(
                    sql: "INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)"
                )
                for row in eligibleRows {
                    let episodeID: Int64 = row["id"]
                    let episodeExtID: Int64 = row["external_id"]
                    try statement.execute(arguments: [episodeID, sampledNow.epochSeconds, sampledNow.nanoseconds])
                    markedReferences.append(EpisodeReference(identifier: try PortableStore.tmdbIdentifier(episodeExtID)))
                }
            }

            let didMutate = !markedReferences.isEmpty
            let completion: SeriesCompletion?
            if didMutate {
                completion = try Self.reconcileSeriesCompletion(
                    db,
                    mediaID: episode.mediaID,
                    now: sampledNow,
                    today: today,
                    allowRemoval: false
                ).completion
            } else {
                completion = try Self.fetchSeriesCompletion(db, mediaID: episode.mediaID)
            }

            return (
                BulkEpisodeMarkResult(
                    markedCount: markedReferences.count,
                    sampledAt: sampledNow,
                    markedEpisodes: markedReferences,
                    seriesCompletion: completion
                ),
                didMutate
            )
        }
    }

    func episodeViewing(for reference: EpisodeReference) async throws -> EpisodeViewing? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        return try await database.read { db in
            try Self.fetchEpisodeViewing(db, externalID: externalID)
        }
    }

    func observeEpisodeViewing(for reference: EpisodeReference) -> AsyncValueObservation<EpisodeViewing?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbExternalID(reference.identifier)
            return try Self.fetchEpisodeViewing(db, externalID: externalID)
        }
    }

    func seasonProgress(
        for reference: SeasonReference,
        asOf date: CivilDate? = nil
    ) async throws -> SeasonProgressSnapshot? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let today = try date ?? Self.resolveToday(clock(), timeZone: timeZone())
        return try await database.read { db in
            try Self.fetchSeasonProgress(db, externalID: externalID, today: today)
        }
    }

    func observeSeasonProgress(
        for reference: SeasonReference,
        asOf date: CivilDate? = nil
    ) -> AsyncValueObservation<SeasonProgressSnapshot?> {
        let now = clock
        let zone = timeZone
        return database.observeDistinct { db in
            let externalID = try Self.tmdbExternalID(reference.identifier)
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchSeasonProgress(db, externalID: externalID, today: today)
        }
    }

    // MARK: - M2.05: Coverage, Series Completion, Tracking Status, Abandonment & Resume

    func seriesProgress(
        for reference: MediaReference,
        asOf date: CivilDate? = nil
    ) async throws -> SeriesProgressSnapshot? {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        let today = try date ?? Self.resolveToday(clock(), timeZone: timeZone())
        return try await database.read { db in
            try Self.fetchSeriesProgress(db, externalID: externalID, today: today)
        }
    }

    func observeSeriesProgress(
        for reference: MediaReference,
        asOf date: CivilDate? = nil
    ) -> AsyncValueObservation<SeriesProgressSnapshot?> {
        let now = clock
        let zone = timeZone
        return database.observeDistinct { db in
            let externalID = try Self.tmdbSeriesExternalID(reference)
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchSeriesProgress(db, externalID: externalID, today: today)
        }
    }

    func seriesCompletion(for reference: MediaReference) async throws -> SeriesCompletion? {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.read { db in
            try Self.fetchSeriesCompletion(db, externalID: externalID)
        }
    }

    func observeSeriesCompletion(for reference: MediaReference) -> AsyncValueObservation<SeriesCompletion?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbSeriesExternalID(reference)
            return try Self.fetchSeriesCompletion(db, externalID: externalID)
        }
    }

    /// Sets an explicit manual completion civil date on an existing `series_completion` record (DOMAIN-PROGRESS-003/004).
    /// Requires an existing completion record (never invents one), validates against known `releaseDate` and `today`,
    /// and preserves `completedAt`.
    func setSeriesCompletionDate(
        _ selection: SeriesCompletionDateSelection,
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> SeriesCompletion {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let series = try Self.resolveSeriesRow(db, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            guard let existing = try Self.fetchSeriesCompletion(db, mediaID: series.id) else {
                throw PersonalTrackingError.seriesCompletionNotFound(reference)
            }
            let today = try Self.resolveToday(now(), timeZone: zone())
            let resolvedDate = try selection.resolve(releaseDate: series.releaseDate, today: today)
            if existing.watchedDate == resolvedDate {
                return (existing, false)
            }
            try db.execute(
                sql: "UPDATE series_completion SET watched_day = ? WHERE media_id = ?",
                arguments: [resolvedDate.epochDay, series.id.value]
            )
            return (SeriesCompletion(completedAt: existing.completedAt, watchedDate: resolvedDate), true)
        }
    }

    /// Clears only the manual completion civil date while preserving `completedAt`.
    /// Returns `nil` without mutating when no `series_completion` record exists.
    @discardableResult
    func clearSeriesCompletionDate(
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> SeriesCompletion? {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .tvSeries, externalID: externalID),
                  let existing = try Self.fetchSeriesCompletion(db, mediaID: mediaID)
            else {
                return (nil, false)
            }
            guard existing.watchedDate != nil else {
                return (existing, false)
            }
            try db.execute(
                sql: "UPDATE series_completion SET watched_day = NULL WHERE media_id = ?",
                arguments: [mediaID.value]
            )
            return (SeriesCompletion(completedAt: existing.completedAt, watchedDate: nil), true)
        }
    }

    /// Removes the whole completion record, manual date included, on an explicit user command (D-10).
    /// Watched episodes stay. Returns `false` without mutating when no `series_completion` record exists.
    @discardableResult
    func removeSeriesCompletion(
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .tvSeries, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM series_completion WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    /// Applies the abandonment override on a library-member TV series (DOMAIN-LIB-003).
    /// Preserves watched facts, ratings, favorites, metadata, and historical completion records.
    /// Returns `true` if abandonment was newly recorded, `false` if already abandoned (no-op).
    @discardableResult
    func abandonSeries(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .tvSeries, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            guard try Self.fetchMembership(db, mediaID: mediaID) != nil else {
                throw PersonalTrackingError.libraryMembershipRequired(reference)
            }
            if try Self.fetchIsAbandoned(db, mediaID: mediaID) {
                return (false, false)
            }
            try db.execute(
                sql: "INSERT INTO abandoned_series (media_id) VALUES (?)",
                arguments: [mediaID.value]
            )
            return (true, true)
        }
    }

    /// Removes only the abandonment override (DOMAIN-LIB-003), letting tracking status derive again.
    /// Preserves watched facts, ratings, favorites, metadata, and historical completion records.
    @discardableResult
    func resumeSeries(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .tvSeries, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM abandoned_series WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    func isSeriesAbandoned(for reference: MediaReference) async throws -> Bool {
        let externalID = try Self.tmdbSeriesExternalID(reference)
        return try await database.read { db in
            try Self.fetchIsAbandoned(db, externalID: externalID)
        }
    }

    func observeIsSeriesAbandoned(for reference: MediaReference) -> AsyncValueObservation<Bool> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbSeriesExternalID(reference)
            return try Self.fetchIsAbandoned(db, externalID: externalID)
        }
    }

    // MARK: - M2.06: Exact Episode Watched-Date Editing (Compare-and-Update)

    /// Moves an existing episode watched instant onto `targetDate` in the current injected timezone
    /// using an in-transaction compare-and-update against `expectedWatchedAt` (DOMAIN-PROGRESS-004 / R-12).
    /// - Preserves local hour, minute, second, exact nanoseconds, and DST overlap/gap semantics.
    /// - Never modifies `series_completion`.
    func editEpisodeWatchedDate(
        for reference: EpisodeReference,
        expectedWatchedAt: PortableInstant,
        to targetDate: CivilDate,
        expecting fence: WriteFence? = nil
    ) async throws -> EpisodeViewing {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let episode = try Self.resolveEpisodeRow(db, externalID: externalID) else {
                throw PersonalTrackingError.episodeNotFound(reference)
            }
            guard let existing = try Self.fetchEpisodeViewing(db, episodeID: episode.id) else {
                throw PersonalTrackingError.episodeNotWatched(reference)
            }
            guard existing.watchedAt == expectedWatchedAt else {
                throw PersonalTrackingError.staleEpisodeWatchedInstant(
                    expected: expectedWatchedAt,
                    actual: existing.watchedAt
                )
            }

            let sampledNow = now()
            let currentZone = zone()
            let today = try Self.resolveToday(sampledNow, timeZone: currentZone)
            try EpisodeWatchedDatePolicy.validate(targetDate: targetDate, airDate: episode.airDate, today: today)

            let rebased = try EpisodeWatchedDatePolicy.rebase(
                existingWatchedAt: expectedWatchedAt,
                to: targetDate,
                in: currentZone
            )
            if rebased == expectedWatchedAt {
                return (existing, false)
            }

            try db.execute(
                sql: """
                    UPDATE episode_viewing
                    SET watched_s = ?, watched_ns = ?
                    WHERE episode_id = ? AND watched_s = ? AND watched_ns = ?
                    """,
                arguments: [
                    rebased.epochSeconds,
                    rebased.nanoseconds,
                    episode.id.value,
                    expectedWatchedAt.epochSeconds,
                    expectedWatchedAt.nanoseconds
                ]
            )
            guard db.changesCount == 1 else {
                let latest = try Self.fetchEpisodeViewing(db, episodeID: episode.id)
                if let latest {
                    throw PersonalTrackingError.staleEpisodeWatchedInstant(
                        expected: expectedWatchedAt,
                        actual: latest.watchedAt
                    )
                }
                throw PersonalTrackingError.episodeNotWatched(reference)
            }
            return (EpisodeViewing(watchedAt: rebased), true)
        }
    }

    // MARK: - Conditional Undo Boundary (R-13 / DOMAIN-CONTINUE-001)

    /// Atomically validates and reverses the exact episode mark authorized by `token`.
    /// Rejects without mutating database rows or advancing revision if restore generation, mutation revision,
    /// episode existence, or exact persisted `watchedAt` no longer match.
    /// Reconciles `series_completion` consistently when undoing a regular episode mark.
    func undoEpisodeMark(_ token: EpisodeMarkUndoToken) async throws -> EpisodeUndoOutcome {
        let externalID = try Self.tmdbExternalID(token.episode.identifier)
        return try await database.writeConditional(expecting: nil) { db in
            guard let stateRow = try Row.fetchOne(
                db,
                sql: "SELECT generation, revision FROM restore_state WHERE singleton = 1"
            ) else {
                throw PersistenceError.invalidRecord
            }
            let currentGeneration: Int64 = stateRow["generation"]
            let currentRevision: Int64 = stateRow["revision"]

            if currentGeneration != token.restoreGeneration {
                return (
                    .rejected(.staleRestoreGeneration(expected: token.restoreGeneration, actual: currentGeneration)),
                    false
                )
            }
            if currentRevision != token.mutationRevision {
                return (
                    .rejected(.staleMutationRevision(expected: token.mutationRevision, actual: currentRevision)),
                    false
                )
            }

            guard let episode = try Self.resolveEpisodeRow(db, externalID: externalID) else {
                return (.rejected(.episodeNotFound), false)
            }
            guard let existing = try Self.fetchEpisodeViewing(db, episodeID: episode.id) else {
                return (.rejected(.viewingMissing), false)
            }
            guard existing.watchedAt == token.watchedAt else {
                return (
                    .rejected(.watchedInstantMismatch(expected: token.watchedAt, actual: existing.watchedAt)),
                    false
                )
            }

            try db.execute(
                sql: """
                    DELETE FROM episode_viewing
                    WHERE episode_id = ? AND watched_s = ? AND watched_ns = ?
                    """,
                arguments: [
                    episode.id.value,
                    token.watchedAt.epochSeconds,
                    token.watchedAt.nanoseconds
                ]
            )
            guard db.changesCount == 1 else {
                return (.rejected(.viewingMissing), false)
            }

            if episode.seasonPosition.value > 0 {
                let currentCompletion = try Self.fetchSeriesCompletion(db, mediaID: episode.mediaID)
                if let prior = token.priorSeriesCompletion {
                    if currentCompletion != prior {
                        try db.execute(
                            sql: """
                                INSERT OR REPLACE INTO series_completion (media_id, completed_s, completed_ns, watched_day)
                                VALUES (?, ?, ?, ?)
                                """,
                            arguments: [
                                episode.mediaID.value,
                                prior.completedAt.epochSeconds,
                                prior.completedAt.nanoseconds,
                                prior.watchedDate?.epochDay
                            ]
                        )
                    }
                } else if currentCompletion != nil {
                    try db.execute(sql: "DELETE FROM series_completion WHERE media_id = ?", arguments: [episode.mediaID.value])
                }
            }
            return (.undone(episode: token.episode, removedWatchedAt: token.watchedAt), true)
        }
    }

    // MARK: - Internal Series / Episode Query & Reconciliation Helpers

    private struct ResolvedSeasonRow {
        let id: SeasonLocalID
        let mediaID: MediaLocalID
        let position: SeasonNumber
    }

    private struct ResolvedEpisodeRow {
        let id: EpisodeLocalID
        let seasonID: SeasonLocalID
        let mediaID: MediaLocalID
        let seasonPosition: SeasonNumber
        let episodePosition: EpisodeNumber
        let airDate: CivilDate?
        let isWithdrawn: Bool
    }

    static func tmdbSeriesExternalID(_ reference: MediaReference) throws -> Int64 {
        guard reference.kind == .tvSeries else {
            throw PersonalTrackingError.invalidMediaKind(expected: .tvSeries, actual: reference.kind)
        }
        return try tmdbExternalID(reference.identifier)
    }

    private static func resolveSeriesRow(
        _ db: Database,
        externalID: Int64
    ) throws -> (id: MediaLocalID, releaseDate: CivilDate?)? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT m.id, m.release_day
                FROM media_aliases a
                JOIN media m ON m.id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = 'SERIES' AND a.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        return (MediaLocalID(row["id"]), row.civilDate("release_day"))
    }

    private static func resolveSeasonRow(_ db: Database, externalID: Int64) throws -> ResolvedSeasonRow? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT id, media_id, position FROM seasons WHERE source = 'TMDB' AND external_id = ?",
            arguments: [externalID]
        ) else {
            return nil
        }
        guard let position = SeasonNumber(row["position"]) else {
            throw PersistenceError.invalidRecord
        }
        return ResolvedSeasonRow(
            id: SeasonLocalID(row["id"]),
            mediaID: MediaLocalID(row["media_id"]),
            position: position
        )
    }

    private static func resolveEpisodeRow(_ db: Database, externalID: Int64) throws -> ResolvedEpisodeRow? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT e.id, e.season_id, s.media_id, s.position AS season_position,
                       e.position AS episode_position, e.air_day, e.is_withdrawn
                FROM episodes e
                JOIN seasons s ON s.id = e.season_id
                WHERE e.source = 'TMDB' AND e.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        guard let seasonPosition = SeasonNumber(row["season_position"]),
              let episodePosition = EpisodeNumber(row["episode_position"])
        else {
            throw PersistenceError.invalidRecord
        }
        return ResolvedEpisodeRow(
            id: EpisodeLocalID(row["id"]),
            seasonID: SeasonLocalID(row["season_id"]),
            mediaID: MediaLocalID(row["media_id"]),
            seasonPosition: seasonPosition,
            episodePosition: episodePosition,
            airDate: row.civilDate("air_day"),
            isWithdrawn: row["is_withdrawn"]
        )
    }

    static func fetchEpisodeViewing(_ db: Database, episodeID: EpisodeLocalID) throws -> EpisodeViewing? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT watched_s, watched_ns FROM episode_viewing WHERE episode_id = ?",
            arguments: [episodeID.value]
        ) else {
            return nil
        }
        return try EpisodeViewing(watchedAt: row.instant(seconds: "watched_s", nanos: "watched_ns"))
    }

    private static func fetchEpisodeViewing(_ db: Database, externalID: Int64) throws -> EpisodeViewing? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT ev.watched_s, ev.watched_ns
                FROM episodes e
                JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE e.source = 'TMDB' AND e.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        return try EpisodeViewing(watchedAt: row.instant(seconds: "watched_s", nanos: "watched_ns"))
    }

    static func fetchSeriesCompletion(_ db: Database, mediaID: MediaLocalID) throws -> SeriesCompletion? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT completed_s, completed_ns, watched_day FROM series_completion WHERE media_id = ?",
            arguments: [mediaID.value]
        ) else {
            return nil
        }
        return try SeriesCompletion(
            completedAt: row.instant(seconds: "completed_s", nanos: "completed_ns"),
            watchedDate: row.civilDate("watched_day")
        )
    }

    private static func fetchSeriesCompletion(_ db: Database, externalID: Int64) throws -> SeriesCompletion? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT sc.completed_s, sc.completed_ns, sc.watched_day
                FROM media_aliases a
                JOIN series_completion sc ON sc.media_id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = 'SERIES' AND a.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        return try SeriesCompletion(
            completedAt: row.instant(seconds: "completed_s", nanos: "completed_ns"),
            watchedDate: row.civilDate("watched_day")
        )
    }

    static func fetchIsAbandoned(_ db: Database, mediaID: MediaLocalID) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS (SELECT 1 FROM abandoned_series WHERE media_id = ?)",
            arguments: [mediaID.value]
        ) ?? false
    }

    private static func fetchIsAbandoned(_ db: Database, externalID: Int64) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: """
                SELECT EXISTS (
                    SELECT 1
                    FROM media_aliases a
                    JOIN abandoned_series ab ON ab.media_id = a.media_id
                    WHERE a.source = 'TMDB' AND a.kind = 'SERIES' AND a.external_id = ?
                )
                """,
            arguments: [externalID]
        ) ?? false
    }

    static func decodeSeasonCoverage(declaredRaw: Int32?, isKnownEmpty: Bool) throws -> SeasonCoverage? {
        guard let declaredRaw else {
            guard !isKnownEmpty else { throw PersistenceError.invalidRecord }
            return nil
        }
        guard let coverage = SeasonCoverage(declaredEpisodeCount: declaredRaw, isKnownEmpty: isKnownEmpty) else {
            throw PersistenceError.invalidRecord
        }
        return coverage
    }

    private static func fetchSeasonProgressInputs(
        _ db: Database,
        mediaID: MediaLocalID
    ) throws -> [SeasonProgressInput] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT s.id AS season_id,
                       s.position AS season_position,
                       s.declared_count,
                       s.is_known_empty,
                       e.id AS episode_id,
                       e.air_day,
                       ev.episode_id IS NOT NULL AS is_watched
                FROM seasons s
                LEFT JOIN episodes e ON e.season_id = s.id AND e.is_withdrawn = 0
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE s.media_id = ?
                ORDER BY s.position ASC, e.position ASC
                """,
            arguments: [mediaID.value]
        )

        var inputs: [SeasonProgressInput] = []
        var currentSeasonID: Int64?
        var currentSeasonNumber: SeasonNumber?
        var currentCoverage: SeasonCoverage?
        var currentEpisodes: [EpisodeProgressInput] = []

        func flushCurrent() {
            guard let seasonNumber = currentSeasonNumber else { return }
            inputs.append(SeasonProgressInput(
                seasonNumber: seasonNumber,
                declaredCoverage: currentCoverage,
                episodes: currentEpisodes
            ))
        }

        for row in rows {
            let seasonID: Int64 = row["season_id"]
            if seasonID != currentSeasonID {
                flushCurrent()
                guard let position = SeasonNumber(row["season_position"]) else {
                    throw PersistenceError.invalidRecord
                }
                let declaredRaw: Int32? = row["declared_count"]
                let isKnownEmpty: Bool = row["is_known_empty"]
                currentSeasonID = seasonID
                currentSeasonNumber = position
                currentCoverage = try decodeSeasonCoverage(declaredRaw: declaredRaw, isKnownEmpty: isKnownEmpty)
                currentEpisodes = []
            }
            if (row["episode_id"] as Int64?) != nil {
                currentEpisodes.append(EpisodeProgressInput(
                    airDate: row.civilDate("air_day"),
                    isWatched: row["is_watched"]
                ))
            }
        }
        flushCurrent()
        return inputs
    }

    /// Whether any of the selected viewings is one of those that completed the series (D-07, D-10).
    /// Viewing dates are editable, so they never decide it: later viewings and completions of
    /// unknown origin leave the historical completion and its manual date untouched.
    private static func viewingSupportsCompletion(_ db: Database, episodes: String, argument: Int64) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS(SELECT 1 FROM series_completion_viewings WHERE episode_id IN (\(episodes)))",
            arguments: [argument]
        ) == true
    }

    /// Reconciles persisted `series_completion` inside an explicit regular-episode progress transaction (DOMAIN-PROGRESS-002).
    /// A new completion records the viewings that produced it; an existing one never gains any.
    /// Forward marks and unmarking of post-completion viewings pass `allowRemoval: false`, so pre-existing historical completion (and any manual date) is never erased.
    static func reconcileSeriesCompletion(
        _ db: Database,
        mediaID: MediaLocalID,
        now: PortableInstant,
        today: CivilDate,
        allowRemoval: Bool
    ) throws -> (completion: SeriesCompletion?, didMutate: Bool) {
        let seasonInputs = try fetchSeasonProgressInputs(db, mediaID: mediaID)
        let existing = try fetchSeriesCompletion(db, mediaID: mediaID)
        let evaluation = SeriesProgressPolicy.evaluateSeries(
            seasons: seasonInputs,
            isInLibrary: false,
            isAbandoned: false,
            historicalCompletion: existing,
            today: today
        )

        if evaluation.isDerivedComplete {
            if let existing {
                return (existing, false)
            }
            try db.execute(
                sql: """
                    INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day)
                    VALUES (?, ?, ?, NULL)
                    """,
                arguments: [mediaID.value, now.epochSeconds, now.nanoseconds]
            )
            // Exactly the viewings the evaluation counted: trackable regular episodes.
            try db.execute(
                sql: """
                    INSERT INTO series_completion_viewings (episode_id, media_id)
                    SELECT e.id, s.media_id FROM seasons s
                    JOIN episodes e ON e.season_id = s.id AND e.is_withdrawn = 0
                    JOIN episode_viewing ev ON ev.episode_id = e.id
                    WHERE s.media_id = ? AND s.position > 0 AND (e.air_day IS NULL OR e.air_day <= ?)
                    """,
                arguments: [mediaID.value, today.epochDay]
            )
            return (SeriesCompletion(completedAt: now, watchedDate: nil), true)
        } else if allowRemoval, existing != nil {
            try db.execute(sql: "DELETE FROM series_completion WHERE media_id = ?", arguments: [mediaID.value])
            return (nil, db.changesCount > 0)
        } else {
            return (existing, false)
        }
    }

    private static func fetchSeasonProgress(
        _ db: Database,
        externalID: Int64,
        today: CivilDate
    ) throws -> SeasonProgressSnapshot? {
        guard let header = try Row.fetchOne(
            db,
            sql: """
                SELECT s.id AS season_id,
                       s.media_id,
                       s.external_id AS season_ext,
                       s.position AS season_position,
                       s.declared_count,
                       s.is_known_empty,
                       (SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id = s.media_id AND a.is_alias = 0) AS primary_ext
                FROM seasons s
                WHERE s.source = 'TMDB' AND s.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }

        let seasonID = SeasonLocalID(header["season_id"])
        let mediaID = MediaLocalID(header["media_id"])
        let seasonExtID: Int64 = header["season_ext"]
        guard let seasonNumber = SeasonNumber(header["season_position"]),
              let primaryExt: String = header["primary_ext"],
              let seriesIdentifier = ExternalIdentifier(provider: .tmdb, literal: primaryExt)
        else {
            throw PersistenceError.invalidRecord
        }
        let seasonReference = SeasonReference(identifier: try PortableStore.tmdbIdentifier(seasonExtID))
        let seriesReference = MediaReference(kind: .tvSeries, identifier: seriesIdentifier)
        let declaredCoverage = try decodeSeasonCoverage(
            declaredRaw: header["declared_count"],
            isKnownEmpty: header["is_known_empty"]
        )

        let episodeRows = try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, e.external_id, e.position, e.title, e.air_day, ev.watched_s, ev.watched_ns
                FROM episodes e
                LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
                WHERE e.season_id = ? AND e.is_withdrawn = 0
                ORDER BY e.position ASC
                """,
            arguments: [seasonID.value]
        )

        var entries: [EpisodeProgressEntry] = []
        entries.reserveCapacity(episodeRows.count)
        var episodeInputs: [EpisodeProgressInput] = []
        episodeInputs.reserveCapacity(episodeRows.count)

        for row in episodeRows {
            let epID = EpisodeLocalID(row["id"])
            let epExtID: Int64 = row["external_id"]
            guard let epNumber = EpisodeNumber(row["position"]) else {
                throw PersistenceError.invalidRecord
            }
            let airDate = row.civilDate("air_day")
            let watchedAt = try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns")
            let viewing = watchedAt.map(EpisodeViewing.init(watchedAt:))
            let isFuture = EpisodeTrackabilityPolicy.isFuture(airDate: airDate, today: today)
            let isTrackable = !isFuture

            entries.append(EpisodeProgressEntry(
                localID: epID,
                reference: EpisodeReference(identifier: try PortableStore.tmdbIdentifier(epExtID)),
                seasonReference: seasonReference,
                seasonNumber: seasonNumber,
                episodeNumber: epNumber,
                title: try row.requiredText("title"),
                airDate: airDate,
                viewing: viewing,
                isTrackable: isTrackable,
                isFuture: isFuture
            ))
            episodeInputs.append(EpisodeProgressInput(airDate: airDate, isWatched: viewing != nil))
        }

        let summary = SeriesProgressPolicy.evaluateSeason(
            SeasonProgressInput(
                seasonNumber: seasonNumber,
                declaredCoverage: declaredCoverage,
                episodes: episodeInputs
            ),
            today: today
        )

        return SeasonProgressSnapshot(
            localID: seasonID,
            reference: seasonReference,
            seriesLocalID: mediaID,
            seriesReference: seriesReference,
            summary: summary,
            episodes: entries,
            evaluatedOn: today
        )
    }

    private static func fetchSeriesProgress(
        _ db: Database,
        externalID: Int64,
        today: CivilDate
    ) throws -> SeriesProgressSnapshot? {
        guard let header = try Row.fetchOne(
            db,
            sql: """
                SELECT m.id,
                       (SELECT CAST(a2.external_id AS TEXT) FROM media_aliases a2 WHERE a2.media_id = m.id AND a2.is_alias = 0) AS primary_ext,
                       l.media_id IS NOT NULL AS is_in_library,
                       ab.media_id IS NOT NULL AS is_abandoned,
                       sc.completed_s,
                       sc.completed_ns,
                       sc.watched_day AS completed_day
                FROM media_aliases a
                JOIN media m ON m.id = a.media_id
                LEFT JOIN library_membership l ON l.media_id = m.id
                LEFT JOIN abandoned_series ab ON ab.media_id = m.id
                LEFT JOIN series_completion sc ON sc.media_id = m.id
                WHERE a.source = 'TMDB' AND a.kind = 'SERIES' AND a.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }

        let mediaID = MediaLocalID(header["id"])
        guard let primaryExt: String = header["primary_ext"],
              let seriesIdentifier = ExternalIdentifier(provider: .tmdb, literal: primaryExt)
        else {
            throw PersistenceError.invalidRecord
        }
        let primaryReference = MediaReference(kind: .tvSeries, identifier: seriesIdentifier)
        let isInLibrary: Bool = header["is_in_library"]
        let isAbandoned: Bool = header["is_abandoned"]
        let historicalCompletion: SeriesCompletion?
        if let completedAt = try header.optionalInstant(seconds: "completed_s", nanos: "completed_ns") {
            historicalCompletion = SeriesCompletion(
                completedAt: completedAt,
                watchedDate: header.civilDate("completed_day")
            )
        } else {
            historicalCompletion = nil
        }

        let seasonInputs = try fetchSeasonProgressInputs(db, mediaID: mediaID)
        let evaluation = SeriesProgressPolicy.evaluateSeries(
            seasons: seasonInputs,
            isInLibrary: isInLibrary,
            isAbandoned: isAbandoned,
            historicalCompletion: historicalCompletion,
            today: today
        )

        return SeriesProgressSnapshot(
            localID: mediaID,
            primaryReference: primaryReference,
            evaluation: evaluation,
            evaluatedOn: today
        )
    }
}
