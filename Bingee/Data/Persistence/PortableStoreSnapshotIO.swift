import Foundation
import GRDB

extension PortableStore {
    /// Indexed local-ID mapping produced while inserting restored media rows inside a transaction.
    struct RestoredMediaIndex: Sendable {
        let localIDs: [MediaLocalID]
        let idByPrimaryReference: [MediaReference: MediaLocalID]
    }

    /// Indexed local-ID mapping produced while inserting restored seasons and episodes inside a transaction.
    struct RestoredSeasonEpisodeIndex: Sendable {
        let seasonLocalIDs: [SeasonLocalID]
        let seasonMediaLocalIDs: [MediaLocalID]
        let episodeLocalIDs: [EpisodeLocalID]
        let episodeSeasonIndices: [Int]
    }

    // MARK: - Staged Prepared-Statement Restore Operations

    static func insertValidatedMediaRows(
        _ db: Database,
        media: [ValidatedMediaEntry],
        isCancelled: () -> Bool = { false }
    ) throws -> RestoredMediaIndex {
        let statement = try db.makeStatement(sql: """
            INSERT INTO media (kind, title, original_title, overview, poster_url, release_day, runtime_minutes)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """)

        var localIDs: [MediaLocalID] = []
        localIDs.reserveCapacity(media.count)
        var idByPrimaryReference: [MediaReference: MediaLocalID] = [:]
        idByPrimaryReference.reserveCapacity(media.count)

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            let meta = entry.metadata
            let primary = meta.aliases.primary
            try statement.execute(arguments: [
                primary.kind.portableName,
                meta.title.utf8Bytes,
                meta.originalTitle?.utf8Bytes,
                meta.overview?.utf8Bytes,
                meta.posterURL?.utf8Bytes,
                meta.releaseDate?.epochDay,
                meta.runtime?.value
            ])
            let localID = MediaLocalID(db.lastInsertedRowID)
            localIDs.append(localID)
            idByPrimaryReference[primary] = localID
        }

        return RestoredMediaIndex(localIDs: localIDs, idByPrimaryReference: idByPrimaryReference)
    }

    static func insertValidatedMediaAliases(
        _ db: Database,
        media: [ValidatedMediaEntry],
        localIDs: [MediaLocalID],
        isCancelled: () -> Bool = { false }
    ) throws {
        guard media.count == localIDs.count else { throw PersistenceError.invalidRecord }
        let statement = try db.makeStatement(sql: """
            INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias)
            VALUES ('TMDB', ?, ?, ?, ?)
            """)

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            let localID = localIDs[index].value
            for alias in entry.metadata.aliases.references {
                try statement.execute(arguments: [
                    alias.kind.portableName,
                    try tmdbID(alias.identifier),
                    localID,
                    alias == entry.metadata.aliases.primary ? 0 : 1
                ])
            }
        }
    }

    static func insertValidatedMediaGenres(
        _ db: Database,
        media: [ValidatedMediaEntry],
        localIDs: [MediaLocalID],
        isCancelled: () -> Bool = { false }
    ) throws {
        guard media.count == localIDs.count else { throw PersistenceError.invalidRecord }
        let statement = try db.makeStatement(sql: """
            INSERT INTO media_genres (media_id, position, name, source, genre_id)
            VALUES (?, ?, ?, ?, ?)
            """)

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            let localID = localIDs[index].value
            for (position, genre) in entry.metadata.genres.enumerated() {
                if let identity = genre.identity, identity.provider != .tmdb {
                    throw PersistenceError.unsupportedProvider
                }
                try statement.execute(arguments: [
                    localID,
                    position,
                    genre.name.utf8Bytes,
                    genre.identity?.provider.rawValue,
                    genre.identity?.id
                ])
            }
        }
    }

    static func insertValidatedSeasonsAndEpisodes(
        _ db: Database,
        seasons: [ValidatedSeasonEntry],
        episodes: [ValidatedEpisodeEntry],
        mediaIDByPrimaryReference: [MediaReference: MediaLocalID],
        isCancelled: () -> Bool = { false }
    ) throws -> RestoredSeasonEpisodeIndex {
        let seasonStatement = try db.makeStatement(sql: """
            INSERT INTO seasons (media_id, source, external_id, position, name, overview, poster_url, air_day, declared_count, is_known_empty)
            VALUES (?, 'TMDB', ?, ?, ?, ?, ?, ?, ?, ?)
            """)

        var seasonLocalIDs: [SeasonLocalID] = []
        seasonLocalIDs.reserveCapacity(seasons.count)
        var seasonMediaLocalIDs: [MediaLocalID] = []
        seasonMediaLocalIDs.reserveCapacity(seasons.count)
        var seasonIndexByRef: [SeasonReference: Int] = [:]
        seasonIndexByRef.reserveCapacity(seasons.count)

        for (index, season) in seasons.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            guard let seriesLocalID = mediaIDByPrimaryReference[season.identity.series] else {
                throw PersistenceError.missingParent
            }
            try seasonStatement.execute(arguments: [
                seriesLocalID.value,
                try tmdbID(season.identity.reference.identifier),
                season.identity.number.value,
                season.metadata.name?.utf8Bytes,
                season.metadata.overview?.utf8Bytes,
                season.metadata.posterURL?.utf8Bytes,
                season.metadata.airDate?.epochDay,
                season.coverage.declaredEpisodeCount,
                season.coverage.isKnownEmpty
            ])
            seasonLocalIDs.append(SeasonLocalID(db.lastInsertedRowID))
            seasonMediaLocalIDs.append(seriesLocalID)
            seasonIndexByRef[season.identity.reference] = index
        }

        let episodeStatement = try db.makeStatement(sql: """
            INSERT INTO episodes (season_id, source, external_id, position, title, overview, air_day, runtime_minutes, still_url)
            VALUES (?, 'TMDB', ?, ?, ?, ?, ?, ?, ?)
            """)

        var episodeLocalIDs: [EpisodeLocalID] = []
        episodeLocalIDs.reserveCapacity(episodes.count)
        var episodeSeasonIndices: [Int] = []
        episodeSeasonIndices.reserveCapacity(episodes.count)

        for (index, episode) in episodes.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            guard let seasonIndex = seasonIndexByRef[episode.identity.season] else {
                throw PersistenceError.missingParent
            }
            try episodeStatement.execute(arguments: [
                seasonLocalIDs[seasonIndex].value,
                try tmdbID(episode.identity.reference.identifier),
                episode.identity.number.value,
                episode.metadata.title.utf8Bytes,
                episode.metadata.overview?.utf8Bytes,
                episode.metadata.airDate?.epochDay,
                episode.metadata.runtime?.value,
                episode.metadata.stillURL?.utf8Bytes
            ])
            episodeLocalIDs.append(EpisodeLocalID(db.lastInsertedRowID))
            episodeSeasonIndices.append(seasonIndex)
        }

        return RestoredSeasonEpisodeIndex(
            seasonLocalIDs: seasonLocalIDs,
            seasonMediaLocalIDs: seasonMediaLocalIDs,
            episodeLocalIDs: episodeLocalIDs,
            episodeSeasonIndices: episodeSeasonIndices
        )
    }

    static func insertValidatedPersonalFacts(
        _ db: Database,
        media: [ValidatedMediaEntry],
        mediaLocalIDs: [MediaLocalID],
        episodes: [ValidatedEpisodeEntry],
        episodeLocalIDs: [EpisodeLocalID],
        isCancelled: () -> Bool = { false }
    ) throws {
        guard media.count == mediaLocalIDs.count, episodes.count == episodeLocalIDs.count else {
            throw PersistenceError.invalidRecord
        }

        let libraryStmt = try db.makeStatement(sql: "INSERT INTO library_membership VALUES (?, ?, ?)")
        let favoriteStmt = try db.makeStatement(sql: "INSERT INTO favorites VALUES (?, ?, ?)")
        let ratingStmt = try db.makeStatement(sql: "INSERT INTO ratings VALUES (?, ?, ?, ?, ?, ?)")
        let movieStmt = try db.makeStatement(sql: """
            INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, ?, ?)
            """)
        let seriesStmt = try db.makeStatement(sql: """
            INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day) VALUES (?, ?, ?, ?)
            """)
        let abandonedStmt = try db.makeStatement(sql: "INSERT INTO abandoned_series (media_id) VALUES (?)")
        let episodeStmt = try db.makeStatement(sql: "INSERT INTO episode_viewing VALUES (?, ?, ?)")

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            let id = mediaLocalIDs[index].value
            let facts = entry.facts

            if let membership = facts.membership {
                try libraryStmt.execute(arguments: [
                    id, membership.addedAt.epochSeconds, membership.addedAt.nanoseconds
                ])
            }
            if let favorite = facts.favorite {
                try favoriteStmt.execute(arguments: [
                    id, favorite.addedAt?.epochSeconds, favorite.addedAt?.nanoseconds
                ])
            }
            if let rating = facts.rating {
                try ratingStmt.execute(arguments: [
                    id, rating.value,
                    rating.ratedAt.epochSeconds, rating.ratedAt.nanoseconds,
                    rating.updatedAt.epochSeconds, rating.updatedAt.nanoseconds
                ])
            }
            if let viewing = facts.movieViewing {
                try movieStmt.execute(arguments: [
                    id, viewing.watchedAt.epochSeconds, viewing.watchedAt.nanoseconds,
                    viewing.watchedDate?.epochDay
                ])
            }
            if let completion = facts.seriesCompletion {
                try seriesStmt.execute(arguments: [
                    id, completion.completedAt.epochSeconds, completion.completedAt.nanoseconds,
                    completion.watchedDate?.epochDay
                ])
            }
            if facts.isAbandoned {
                try abandonedStmt.execute(arguments: [id])
            }
        }

        for (index, episode) in episodes.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            if let viewing = episode.viewing {
                try episodeStmt.execute(arguments: [
                    episodeLocalIDs[index].value,
                    viewing.watchedAt.epochSeconds,
                    viewing.watchedAt.nanoseconds
                ])
            }
        }
    }

    @discardableResult
    static func insertValidatedRetention(
        _ db: Database,
        media: [ValidatedMediaEntry],
        mediaLocalIDs: [MediaLocalID],
        isCancelled: () -> Bool = { false }
    ) throws -> Int {
        guard media.count == mediaLocalIDs.count else { throw PersistenceError.invalidRecord }
        let statement = try db.makeStatement(sql: """
            INSERT INTO retained_media (media_id, source_version, reason) VALUES (?, ?, ?)
            """)
        var insertedCount = 0

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            guard let retention = entry.retention else { continue }
            let localID = mediaLocalIDs[index].value
            for reason in retention.reasons.sorted() {
                try statement.execute(arguments: [
                    localID,
                    retention.sourceVersion.rawValue,
                    reason.rawValue
                ])
                insertedCount += 1
            }
        }

        return insertedCount
    }

    /// Reconstructs locally derivable release events from restored metadata alone (BACKUP-004, R-11).
    /// Iterates once per local entity rather than per alias so multiple aliases never duplicate events.
    @discardableResult
    static func reconstructReleaseEvents(
        _ db: Database,
        media: [ValidatedMediaEntry],
        mediaLocalIDs: [MediaLocalID],
        seasons: [ValidatedSeasonEntry],
        seasonLocalIDs: [SeasonLocalID],
        seasonMediaLocalIDs: [MediaLocalID],
        episodes: [ValidatedEpisodeEntry],
        episodeLocalIDs: [EpisodeLocalID],
        episodeSeasonIndices: [Int],
        isCancelled: () -> Bool = { false }
    ) throws -> Int {
        guard media.count == mediaLocalIDs.count,
              seasons.count == seasonLocalIDs.count,
              seasons.count == seasonMediaLocalIDs.count,
              episodes.count == episodeLocalIDs.count,
              episodes.count == episodeSeasonIndices.count
        else { throw PersistenceError.invalidRecord }

        let movieStmt = try db.makeStatement(sql: """
            INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES (?, NULL, NULL, 'MOVIE_RELEASE', ?)
            """)
        let seasonStmt = try db.makeStatement(sql: """
            INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES (?, ?, NULL, 'SEASON_PREMIERE', ?)
            """)
        let episodeStmt = try db.makeStatement(sql: """
            INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES (?, ?, ?, 'EPISODE_AIRING', ?)
            """)

        var insertedCount = 0

        for (index, entry) in media.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            if entry.metadata.aliases.primary.kind == .movie, let releaseDate = entry.metadata.releaseDate {
                try movieStmt.execute(arguments: [mediaLocalIDs[index].value, releaseDate.epochDay])
                insertedCount += 1
            }
        }

        for (index, season) in seasons.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            if let airDate = season.metadata.airDate {
                try seasonStmt.execute(arguments: [
                    seasonMediaLocalIDs[index].value,
                    seasonLocalIDs[index].value,
                    airDate.epochDay
                ])
                insertedCount += 1
            }
        }

        for (index, episode) in episodes.enumerated() {
            if (index & 0xFF) == 0 && isCancelled() {
                throw CancellationError()
            }
            if let airDate = episode.metadata.airDate {
                let seasonIdx = episodeSeasonIndices[index]
                try episodeStmt.execute(arguments: [
                    seasonMediaLocalIDs[seasonIdx].value,
                    seasonLocalIDs[seasonIdx].value,
                    episodeLocalIDs[index].value,
                    airDate.epochDay
                ])
                insertedCount += 1
            }
        }

        return insertedCount
    }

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
                 + (SELECT count(*) FROM background_refresh_schedule)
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

    // MARK: - Single-Transaction Bulk Snapshot Extraction (Operational Live Export)

    /// Reads the complete portable graph (including retention tags and preferences, excluding technical
    /// cache freshness and local IDs) from a single open GRDB read snapshot using streaming cursors.
    static func extractPortableGraph(
        _ db: Database,
        isCancelled: () -> Bool = { false }
    ) throws -> PortableBackupGraph {
        if isCancelled() { throw CancellationError() }

        // 1. Aliases grouped by media_id.
        var aliasesByMediaID: [Int64: [MediaReference]] = [:]
        let aliasCursor = try Row.fetchCursor(
            db,
            sql: "SELECT media_id, kind, external_id, is_alias FROM media_aliases ORDER BY media_id, is_alias, external_id"
        )
        var step = 0
        while let row = try aliasCursor.next() {
            if (step & 0xFF) == 0 && isCancelled() { throw CancellationError() }
            step += 1
            let mediaID: Int64 = row[0]
            let kindRaw: String = row[1]
            let externalID: Int64 = row[2]
            guard let kind = MediaKind(portableName: kindRaw) else { throw PersistenceError.invalidRecord }
            let ref = MediaReference(kind: kind, identifier: try tmdbIdentifier(externalID))
            let isAlias: Bool = row[3]
            guard isAlias == (aliasesByMediaID[mediaID] != nil) else { throw PersistenceError.invalidRecord }
            aliasesByMediaID[mediaID, default: []].append(ref)
        }

        // 2. Ordered genres grouped by media_id.
        var genresByMediaID: [Int64: [GenreLabel]] = [:]
        let genreCursor = try Row.fetchCursor(
            db,
            sql: "SELECT media_id, name, source, genre_id FROM media_genres ORDER BY media_id, position"
        )
        step = 0
        while let row = try genreCursor.next() {
            if (step & 0xFF) == 0 && isCancelled() { throw CancellationError() }
            step += 1
            let mediaID: Int64 = row[0]
            let genre = try decodeGenre(
                name: row.requiredText(atIndex: 1),
                sourceRaw: row[2],
                genreID: row[3]
            )
            genresByMediaID[mediaID, default: []].append(genre)
        }

        // 3. Durable D-02 Option A retention tags grouped by media_id.
        var retentionStateByMediaID: [Int64: (version: ImportVersion, reasons: Set<RetentionReason>)] = [:]
        let retentionCursor = try Row.fetchCursor(
            db,
            sql: "SELECT media_id, source_version, reason FROM retained_media ORDER BY media_id, reason"
        )
        while let row = try retentionCursor.next() {
            let mediaID: Int64 = row[0]
            let rawVersion: Int = row[1]
            let rawReason: String = row[2]
            guard let version = ImportVersion(rawValue: rawVersion),
                  let reason = RetentionReason(rawValue: rawReason)
            else { throw PersistenceError.invalidRecord }
            if var existing = retentionStateByMediaID[mediaID] {
                existing.reasons.insert(reason)
                if version < existing.version {
                    existing.version = version
                }
                retentionStateByMediaID[mediaID] = existing
            } else {
                retentionStateByMediaID[mediaID] = (version: version, reasons: [reason])
            }
        }

        // 4. Media rows LEFT JOINed with all 6 media-scoped personal fact tables.
        var mediaInputs: [PortableBackupGraph.MediaInput] = []
        var mediaPrimaryByID: [Int64: MediaReference] = [:]
        let mediaCursor = try Row.fetchCursor(db, sql: """
            SELECT m.id, m.kind, m.title, m.original_title, m.overview, m.poster_url, m.release_day, m.runtime_minutes,
                   l.added_s, l.added_ns,
                   f.media_id IS NOT NULL, f.added_s, f.added_ns,
                   r.value, r.rated_s, r.rated_ns, r.updated_s, r.updated_ns,
                   mv.watched_s, mv.watched_ns, mv.watched_day,
                   sc.completed_s, sc.completed_ns, sc.watched_day,
                   ab.media_id IS NOT NULL
            FROM media m
            LEFT JOIN library_membership l ON l.media_id = m.id
            LEFT JOIN favorites f ON f.media_id = m.id
            LEFT JOIN ratings r ON r.media_id = m.id
            LEFT JOIN movie_viewing mv ON mv.media_id = m.id
            LEFT JOIN series_completion sc ON sc.media_id = m.id
            LEFT JOIN abandoned_series ab ON ab.media_id = m.id
            ORDER BY m.id
            """)
        step = 0
        while let row = try mediaCursor.next() {
            if (step & 0xFF) == 0 && isCancelled() { throw CancellationError() }
            step += 1
            let mediaID: Int64 = row[0]
            let kindRaw: String = row[1]
            guard let kind = MediaKind(portableName: kindRaw),
                  let rawAliases = aliasesByMediaID.removeValue(forKey: mediaID),
                  let primary = rawAliases.first,
                  let aliasGroup = MediaAliases(rawAliases, primary: primary),
                  aliasGroup.primary.kind == kind
            else { throw PersistenceError.invalidRecord }

            let genres = genresByMediaID.removeValue(forKey: mediaID) ?? []
            guard let metadata = MediaItem.PortableMetadata(
                aliases: aliasGroup,
                title: try row.requiredText(atIndex: 2),
                originalTitle: try row.exactText(atIndex: 3),
                overview: try row.exactText(atIndex: 4),
                posterURL: try row.exactText(atIndex: 5),
                releaseDate: row.civilDate(atIndex: 6),
                runtime: row.runtime(atIndex: 7),
                genres: genres
            ) else { throw PersistenceError.invalidRecord }

            var facts = MediaFacts()
            if let memberS: Int64 = row[8], let memberNS: Int32 = row[9] {
                guard let addedAt = PortableInstant(epochSeconds: memberS, nanoseconds: memberNS) else {
                    throw PersistenceError.invalidRecord
                }
                facts.membership = LibraryMembership(addedAt: addedAt)
            }
            if row[10] as Bool {
                let favS: Int64? = row[11]
                let favNS: Int32? = row[12]
                if favS == nil && favNS == nil {
                    facts.favorite = Favorite(addedAt: nil)
                } else if let favS, let favNS,
                          let favAt = PortableInstant(epochSeconds: favS, nanoseconds: favNS)
                {
                    facts.favorite = Favorite(addedAt: favAt)
                } else {
                    throw PersistenceError.invalidRecord
                }
            }
            if let ratingValue: Int32 = row[13] {
                guard let ratedS: Int64 = row[14], let ratedNS: Int32 = row[15],
                      let updatedS: Int64 = row[16], let updatedNS: Int32 = row[17],
                      let ratedAt = PortableInstant(epochSeconds: ratedS, nanoseconds: ratedNS),
                      let updatedAt = PortableInstant(epochSeconds: updatedS, nanoseconds: updatedNS),
                      let rating = PersonalRating(value: ratingValue, ratedAt: ratedAt, updatedAt: updatedAt)
                else { throw PersistenceError.invalidRecord }
                facts.rating = rating
            }
            if let mvS: Int64 = row[18], let mvNS: Int32 = row[19] {
                guard let watchedAt = PortableInstant(epochSeconds: mvS, nanoseconds: mvNS) else {
                    throw PersistenceError.invalidRecord
                }
                facts.movieViewing = MovieViewing(watchedAt: watchedAt, watchedDate: row.civilDate(atIndex: 20))
            }
            if let scS: Int64 = row[21], let scNS: Int32 = row[22] {
                guard let completedAt = PortableInstant(epochSeconds: scS, nanoseconds: scNS) else {
                    throw PersistenceError.invalidRecord
                }
                facts.seriesCompletion = SeriesCompletion(completedAt: completedAt, watchedDate: row.civilDate(atIndex: 23))
            }
            facts.isAbandoned = row[24]

            let retention: ImportRetention?
            if let rawRet = retentionStateByMediaID.removeValue(forKey: mediaID) {
                retention = ImportRetention(sourceVersion: rawRet.version, reasons: rawRet.reasons)
            } else {
                retention = nil
            }

            mediaPrimaryByID[mediaID] = aliasGroup.primary
            mediaInputs.append(PortableBackupGraph.MediaInput(
                metadata: metadata,
                facts: facts,
                retention: retention
            ))
        }

        // 5. Seasons.
        var seasonInputs: [PortableBackupGraph.SeasonInput] = []
        var seasonRefByID: [Int64: SeasonReference] = [:]
        let seasonCursor = try Row.fetchCursor(db, sql: """
            SELECT id, media_id, external_id, position, name, overview, poster_url, air_day, declared_count, is_known_empty
            FROM seasons
            ORDER BY id
            """)
        step = 0
        while let row = try seasonCursor.next() {
            if (step & 0xFF) == 0 && isCancelled() { throw CancellationError() }
            step += 1
            let seasonID: Int64 = row[0]
            let mediaID: Int64 = row[1]
            let externalID: Int64 = row[2]
            let positionRaw: Int32 = row[3]
            guard let parentRef = mediaPrimaryByID[mediaID],
                  let position = SeasonNumber(positionRaw)
            else { throw PersistenceError.invalidRecord }
            let seasonRef = SeasonReference(identifier: try tmdbIdentifier(externalID))
            guard let identity = SeasonIdentity(reference: seasonRef, series: parentRef, number: position) else {
                throw PersistenceError.invalidRecord
            }
            let declaredRaw: Int32? = row[8]
            let isKnownEmpty: Bool = row[9]
            // Unknown declared_count maps to declaredEpisodeCount = 0, isKnownEmpty = false (never fabricates complete/known-empty).
            guard let coverage = SeasonCoverage(
                declaredEpisodeCount: declaredRaw ?? 0,
                isKnownEmpty: isKnownEmpty
            ) else { throw PersistenceError.invalidRecord }

            seasonRefByID[seasonID] = seasonRef
            seasonInputs.append(PortableBackupGraph.SeasonInput(
                identity: identity,
                metadata: SeasonMetadata(
                    name: try row.exactText(atIndex: 4),
                    overview: try row.exactText(atIndex: 5),
                    posterURL: try row.exactText(atIndex: 6),
                    airDate: row.civilDate(atIndex: 7)
                ),
                coverage: coverage
            ))
        }
        mediaPrimaryByID.removeAll(keepingCapacity: false)

        // 6. Episodes LEFT JOINed with episode_viewing in one streaming cursor pass.
        var episodeInputs: [PortableBackupGraph.EpisodeInput] = []
        let episodeCursor = try Row.fetchCursor(db, sql: """
            SELECT e.season_id, e.external_id, e.position, e.title, e.overview, e.air_day, e.runtime_minutes, e.still_url,
                   ev.watched_s, ev.watched_ns
            FROM episodes e
            LEFT JOIN episode_viewing ev ON ev.episode_id = e.id
            ORDER BY e.id
            """)
        step = 0
        while let row = try episodeCursor.next() {
            if (step & 0xFF) == 0 && isCancelled() { throw CancellationError() }
            step += 1
            let seasonID: Int64 = row[0]
            let externalID: Int64 = row[1]
            let positionRaw: Int32 = row[2]
            guard let seasonRef = seasonRefByID[seasonID],
                  let position = EpisodeNumber(positionRaw)
            else { throw PersistenceError.invalidRecord }
            let episodeRef = EpisodeReference(identifier: try tmdbIdentifier(externalID))
            let viewing: EpisodeViewing?
            if let watchedS: Int64 = row[8], let watchedNS: Int32 = row[9] {
                guard let watchedAt = PortableInstant(epochSeconds: watchedS, nanoseconds: watchedNS) else {
                    throw PersistenceError.invalidRecord
                }
                viewing = EpisodeViewing(watchedAt: watchedAt)
            } else {
                viewing = nil
            }
            episodeInputs.append(PortableBackupGraph.EpisodeInput(
                identity: EpisodeIdentity(reference: episodeRef, season: seasonRef, number: position),
                metadata: EpisodeMetadata(
                    title: try row.requiredText(atIndex: 3),
                    overview: try row.exactText(atIndex: 4),
                    airDate: row.civilDate(atIndex: 5),
                    runtime: row.runtime(atIndex: 6),
                    stillURL: try row.exactText(atIndex: 7)
                ),
                viewing: viewing
            ))
        }
        seasonRefByID.removeAll(keepingCapacity: false)

        // 7. Complete portable preferences from the same snapshot.
        let prefs = try preferences(db)

        return PortableBackupGraph(
            media: mediaInputs,
            seasons: seasonInputs,
            episodes: episodeInputs,
            preferences: prefs
        )
    }
}
