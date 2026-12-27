import Foundation
import GRDB

extension BackupV4Document {
    var counts: PortableStore.PortableRecordCounts {
        let watched = series.reduce(0) { $0 + $1.watchedEpisodes.count }
        return .init(media: movies.count + series.count,
                     seasons: series.reduce(0) { $0 + Set($1.watchedEpisodes.lazy.map(\.season)).count },
                     episodes: watched,
                     library: movies.count { $0.addedAt != nil } + series.count { $0.addedAt != nil },
                     movieProgress: movies.count { $0.watchedAt != nil },
                     seriesProgress: series.count { $0.completedAt != nil },
                     abandonedSeries: series.count { $0.abandoned }, episodeProgress: watched,
                     ratings: movies.count { $0.rating != nil } + series.count { $0.rating != nil })
    }

    var favoriteCount: Int { movies.count { $0.favorite } + series.count { $0.favorite } }

    func replace(in db: Database, preview: BackupImportPreview, isCancelled: () -> Bool, injector: RestoreFaultInjector?) throws {
        let doc = self
        try PortableStore.clearPortableAndTechnicalTables(db)
        try injector?.trigger(.duringPortableCleanup, db: db)
        let insertMedia = try db.makeStatement(sql: """
            INSERT INTO media (kind, title, release_day, release_year)
            VALUES (?, ?, ?, ?)
            """)
        var mediaIDs = [BackupV4ListItem: Int64]()
        let insertAlias = try db.makeStatement(sql: """
            INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias)
            VALUES ('TMDB', ?, ?, ?, ?)
            """)
        let insertLib = try db.makeStatement(sql: """
            INSERT INTO library_membership (media_id, added_s, added_ns)
            VALUES (?, ?, ?)
            """)
        let insertFav = try db.makeStatement(sql: """
            INSERT INTO favorites (media_id, added_s, added_ns)
            VALUES (?, ?, ?)
            """)
        let insertRating = try db.makeStatement(sql: """
            INSERT INTO ratings (media_id, value, rated_s, rated_ns, updated_s, updated_ns)
            VALUES (?, ?, ?, ?, ?, ?)
            """)
        let insertMovieView = try db.makeStatement(sql: """
            INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day)
            VALUES (?, ?, ?, ?)
            """)
        let insertSeriesComp = try db.makeStatement(sql: """
            INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day)
            VALUES (?, ?, ?, ?)
            """)
        let insertAbandoned = try db.makeStatement(sql: """
            INSERT INTO abandoned_series (media_id)
            VALUES (?)
            """)
        let insertSeason = try db.makeStatement(sql: """
            INSERT INTO seasons (media_id, source, external_id, position, declared_count, is_known_empty)
            VALUES (?, 'TMDB', ?, ?, NULL, 0)
            """)
        let insertEpisode = try db.makeStatement(sql: """
            INSERT INTO episodes (season_id, source, external_id, position, title)
            VALUES (?, 'TMDB', ?, ?, X'')
            """)
        let insertEpView = try db.makeStatement(sql: """
            INSERT INTO episode_viewing (episode_id, watched_s, watched_ns)
            VALUES (?, ?, ?)
            """)

        var aliasCount = 0
        var watchedEpisodeCount = 0

        // Insert Movies
        for movie in doc.movies {
                if isCancelled() { throw CancellationError() }
            let titleData = Data(movie.title.utf8)
            try insertMedia.execute(arguments: ["MOVIE", titleData, movie.releaseDate?.epochDay, movie.year])
            let mediaId = db.lastInsertedRowID
            mediaIDs[.init(kind: .movie, tmdbId: movie.tmdbId)] = mediaId
            if let date = movie.releaseDate {
                try db.execute(sql: "INSERT INTO release_events(media_id,event_type,event_day) VALUES (?,'MOVIE_RELEASE',?)",
                               arguments: [mediaId, date.epochDay])
            }
            try injector?.trigger(.afterMediaInsertion, db: db)

            try insertAlias.execute(arguments: ["MOVIE", movie.tmdbId, mediaId, 0])
            for alias in movie.tmdbAliases {
                try insertAlias.execute(arguments: ["MOVIE", alias, mediaId, 1])
                aliasCount += 1
            }
            try injector?.trigger(.afterAliasInsertion, db: db)
            if let addedAt = movie.addedAt {
                try insertLib.execute(arguments: [mediaId, addedAt.epochSeconds, Int64(addedAt.nanoseconds)])
            }
            if movie.favorite {
                try insertFav.execute(arguments: [
                    mediaId,
                    movie.favoriteAddedAt?.epochSeconds,
                    movie.favoriteAddedAt.map { Int64($0.nanoseconds) }
                ])
            }
            if let rating = movie.rating {
                try insertRating.execute(arguments: [
                    mediaId, rating.value,
                    rating.ratedAt.epochSeconds, Int64(rating.ratedAt.nanoseconds),
                    rating.updatedAt.epochSeconds, Int64(rating.updatedAt.nanoseconds)
                ])
            }
            if let watchedAt = movie.watchedAt {
                try insertMovieView.execute(arguments: [
                    mediaId,
                    watchedAt.epochSeconds, Int64(watchedAt.nanoseconds),
                    movie.watchedDate?.epochDay
                ])
            }
        }

        // Insert Series
        var nextSyntheticSeasonExternalID: Int64 = 1_000_000_000_000
        for series in doc.series {
                if isCancelled() { throw CancellationError() }
            let titleData = Data(series.title.utf8)
            try insertMedia.execute(arguments: ["SERIES", titleData, series.releaseDate?.epochDay, series.year])
            let mediaId = db.lastInsertedRowID
            mediaIDs[.init(kind: .tvSeries, tmdbId: series.tmdbId)] = mediaId
            try injector?.trigger(.afterMediaInsertion, db: db)

            try insertAlias.execute(arguments: ["SERIES", series.tmdbId, mediaId, 0])
            for alias in series.tmdbAliases {
                try insertAlias.execute(arguments: ["SERIES", alias, mediaId, 1])
                aliasCount += 1
            }
            try injector?.trigger(.afterAliasInsertion, db: db)
            if let addedAt = series.addedAt {
                try insertLib.execute(arguments: [mediaId, addedAt.epochSeconds, Int64(addedAt.nanoseconds)])
            }
            if series.favorite {
                try insertFav.execute(arguments: [
                    mediaId,
                    series.favoriteAddedAt?.epochSeconds,
                    series.favoriteAddedAt.map { Int64($0.nanoseconds) }
                ])
            }
            if let rating = series.rating {
                try insertRating.execute(arguments: [
                    mediaId, rating.value,
                    rating.ratedAt.epochSeconds, Int64(rating.ratedAt.nanoseconds),
                    rating.updatedAt.epochSeconds, Int64(rating.updatedAt.nanoseconds)
                ])
            }
            if let completedAt = series.completedAt {
                try insertSeriesComp.execute(arguments: [
                    mediaId,
                    completedAt.epochSeconds, Int64(completedAt.nanoseconds),
                    series.watchedDate?.epochDay
                ])
            }
            if series.abandoned {
                try insertAbandoned.execute(arguments: [mediaId])
            }

            // Group watched episodes by season position and insert synthetically-keyed seasons.
            if !series.watchedEpisodes.isEmpty {
                var seasonIDs: [Int32: Int64] = [:]
                for ep in series.watchedEpisodes {
                if isCancelled() { throw CancellationError() }
                    let seasonId: Int64
                    if let existing = seasonIDs[ep.season] {
                        seasonId = existing
                    } else {
                        nextSyntheticSeasonExternalID += 1
                        try insertSeason.execute(arguments: [mediaId, nextSyntheticSeasonExternalID, Int64(ep.season)])
                        seasonId = db.lastInsertedRowID
                        seasonIDs[ep.season] = seasonId
                    }
                    try injector?.trigger(.duringSeasonAndEpisodeInsertion, db: db)
                    try insertEpisode.execute(arguments: [seasonId, ep.tmdbId, Int64(ep.episode)])
                    let episodeId = db.lastInsertedRowID
                    try insertEpView.execute(arguments: [episodeId, ep.watchedAt.epochSeconds, Int64(ep.watchedAt.nanoseconds)])
                    watchedEpisodeCount += 1
                }
            }
        }

        let insertList = try db.makeStatement(sql: "INSERT INTO custom_lists (id, name, position) VALUES (?, ?, ?)")
        let insertItem = try db.makeStatement(sql: "INSERT INTO custom_list_items VALUES (?, ?, ?)")
        for (position, list) in doc.lists.enumerated() {
            if isCancelled() { throw CancellationError() }
            try insertList.execute(arguments: [list.id, Data(list.name.utf8), position])
            for (itemPosition, item) in list.items.enumerated() {
                if isCancelled() { throw CancellationError() }
                guard let mediaID = mediaIDs[item] else { throw PersistenceError.invalidRecord }
                try insertItem.execute(arguments: [list.id, mediaID, itemPosition])
            }
        }
        try PortableSchema.validateLists(db)
        guard try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_lists") == doc.lists.count,
              try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_list_items") == doc.lists.reduce(0, { $0 + $1.items.count })
        else { throw PersistenceError.invalidRecord }
        try injector?.trigger(.duringPersonalFactInsertion, db: db)
        try PortableStore.verifyRestoredIntegrity(db, expectedCounts: preview.counts,
            expectedRetainedRowCount: 0, expectedReleaseEventCount: movies.count { $0.releaseDate != nil })
        guard try Int.fetchOne(db, sql: "SELECT count(*) FROM media_aliases") == preview.counts.media + aliasCount,
              try Int.fetchOne(db, sql: "SELECT count(*) FROM favorites") == preview.favoriteCount,
              try PortableStore.preferences(db) == preview.preferences,
              watchedEpisodeCount == preview.counts.episodeProgress else {
            throw BackupV4OperationalError.integrityCheckFailed("Personal record counts")
        }
    }
}
