import GRDB

extension PortableStore {
    /// Inserts facts from a prepared graph. A duplicate target aborts instead of replacing history.
    static func insertMediaFacts(_ db: Database, id: MediaLocalID, facts: MediaFacts) throws {
        if let membership = facts.membership {
            try db.execute(sql: "INSERT INTO library_membership VALUES (?, ?, ?)", arguments: [
                id.value, membership.addedAt.epochSeconds, membership.addedAt.nanoseconds
            ])
        }
        if let favorite = facts.favorite {
            try db.execute(sql: "INSERT INTO favorites VALUES (?, ?, ?)", arguments: [
                id.value, favorite.addedAt?.epochSeconds, favorite.addedAt?.nanoseconds
            ])
        }
        if let rating = facts.rating {
            try db.execute(sql: "INSERT INTO ratings VALUES (?, ?, ?, ?, ?, ?)", arguments: [
                id.value, rating.value, rating.ratedAt.epochSeconds, rating.ratedAt.nanoseconds,
                rating.updatedAt.epochSeconds, rating.updatedAt.nanoseconds
            ])
        }
        if let viewing = facts.movieViewing {
            try db.execute(sql: """
                INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, ?, ?)
                """, arguments: [id.value, viewing.watchedAt.epochSeconds, viewing.watchedAt.nanoseconds,
                                 viewing.watchedDate?.epochDay])
        }
        if let completion = facts.seriesCompletion {
            try db.execute(sql: """
                INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day) VALUES (?, ?, ?, ?)
                """, arguments: [id.value, completion.completedAt.epochSeconds, completion.completedAt.nanoseconds,
                                 completion.watchedDate?.epochDay])
        }
        if facts.isAbandoned {
            try db.execute(sql: "INSERT INTO abandoned_series (media_id) VALUES (?)", arguments: [id.value])
        }
    }

    static func mediaFacts(_ db: Database, id: MediaLocalID) throws -> MediaFacts? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT l.added_s AS member_s, l.added_ns AS member_ns,
                   f.media_id IS NOT NULL AS is_favorite, f.added_s AS favorite_s, f.added_ns AS favorite_ns,
                   r.value, r.rated_s, r.rated_ns, r.updated_s, r.updated_ns,
                   m.watched_s, m.watched_ns, m.watched_day,
                   s.completed_s, s.completed_ns, s.watched_day AS completed_day,
                   a.media_id IS NOT NULL AS is_abandoned
            FROM media
            LEFT JOIN library_membership l ON l.media_id = media.id
            LEFT JOIN favorites f ON f.media_id = media.id
            LEFT JOIN ratings r ON r.media_id = media.id
            LEFT JOIN movie_viewing m ON m.media_id = media.id
            LEFT JOIN series_completion s ON s.media_id = media.id
            LEFT JOIN abandoned_series a ON a.media_id = media.id
            WHERE media.id = ?
            """, arguments: [id.value])
        else { return nil }
        var facts = MediaFacts()
        if let addedAt = try row.optionalInstant(seconds: "member_s", nanos: "member_ns") {
            facts.membership = LibraryMembership(addedAt: addedAt)
        }
        if row["is_favorite"] as Bool {
            facts.favorite = try Favorite(addedAt: row.optionalInstant(seconds: "favorite_s", nanos: "favorite_ns"))
        }
        if let value: Int32 = row["value"] {
            let ratedAt = try row.instant(seconds: "rated_s", nanos: "rated_ns")
            let updatedAt = try row.instant(seconds: "updated_s", nanos: "updated_ns")
            guard let rating = PersonalRating(value: value, ratedAt: ratedAt, updatedAt: updatedAt)
            else { throw PersistenceError.invalidRecord }
            facts.rating = rating
        }
        if let watchedAt = try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns") {
            facts.movieViewing = MovieViewing(watchedAt: watchedAt, watchedDate: row.civilDate("watched_day"))
        }
        if let completedAt = try row.optionalInstant(seconds: "completed_s", nanos: "completed_ns") {
            facts.seriesCompletion = SeriesCompletion(completedAt: completedAt, watchedDate: row.civilDate("completed_day"))
        }
        facts.isAbandoned = row["is_abandoned"]
        return facts
    }

    static func insertEpisodeViewing(_ db: Database, id: EpisodeLocalID, viewing: EpisodeViewing) throws {
        try db.execute(sql: "INSERT INTO episode_viewing VALUES (?, ?, ?)", arguments: [
            id.value, viewing.watchedAt.epochSeconds, viewing.watchedAt.nanoseconds
        ])
    }

    static func episodeViewing(_ db: Database, id: EpisodeLocalID) throws -> EpisodeViewing? {
        guard let row = try Row.fetchOne(db, sql: "SELECT watched_s, watched_ns FROM episode_viewing WHERE episode_id = ?",
                                         arguments: [id.value])
        else { return nil }
        return try EpisodeViewing(watchedAt: row.instant(seconds: "watched_s", nanos: "watched_ns"))
    }

    static func preferences(_ db: Database) throws -> PortablePreferences {
        typealias Prefs = PortablePreferences
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM portable_preferences WHERE singleton = 1"),
              let theme = Prefs.Theme(rawValue: row["theme"]),
              let language = Prefs.Language(rawValue: row["language"]),
              let watchedMovies = Prefs.DisplayMode(rawValue: row["watched_movies"]),
              let watchedSeries = Prefs.DisplayMode(rawValue: row["watched_series"]),
              let watchLaterMovies = Prefs.DisplayMode(rawValue: row["watch_later_movies"]),
              let watchLaterSeries = Prefs.DisplayMode(rawValue: row["watch_later_series"]),
              let favoriteMovies = Prefs.DisplayMode(rawValue: row["favorite_movies"]),
              let favoriteSeries = Prefs.DisplayMode(rawValue: row["favorite_series"]),
              let leadDays = Prefs.NotificationLeadDays(rawValue: row["lead_days"])
        else { throw PersistenceError.invalidRecord }
        return Prefs(
            theme: theme, language: language, hideEpisodeSpoilers: row["hide_spoilers"],
            displayModes: Prefs.DisplayModes(
                watchedMovies: watchedMovies, watchedTvSeries: watchedSeries,
                watchLaterMovies: watchLaterMovies, watchLaterTvSeries: watchLaterSeries,
                favoritesMovies: favoriteMovies, favoritesTvSeries: favoriteSeries),
            notificationLeadDays: leadDays, notifyMovieReleases: row["notify_movies"],
            notifySeasonPremieres: row["notify_seasons"], notifyEpisodeAirings: row["notify_episodes"]
        )
    }

    static func setPreferences(_ db: Database, _ value: PortablePreferences) throws {
        let modes = value.displayModes
        try db.execute(sql: """
            UPDATE portable_preferences SET
                theme = ?, language = ?, hide_spoilers = ?, watched_movies = ?, watched_series = ?,
                watch_later_movies = ?, watch_later_series = ?, favorite_movies = ?, favorite_series = ?,
                lead_days = ?, notify_movies = ?, notify_seasons = ?, notify_episodes = ?
            WHERE singleton = 1
            """, arguments: [
                value.theme.rawValue, value.language.rawValue, value.hideEpisodeSpoilers,
                modes.watchedMovies.rawValue, modes.watchedTvSeries.rawValue,
                modes.watchLaterMovies.rawValue, modes.watchLaterTvSeries.rawValue,
                modes.favoritesMovies.rawValue, modes.favoritesTvSeries.rawValue,
                value.notificationLeadDays.rawValue, value.notifyMovieReleases,
                value.notifySeasonPremieres, value.notifyEpisodeAirings
            ])
        guard db.changesCount == 1 else { throw PersistenceError.invalidRecord }
    }
}
