import GRDB

struct HomeRelease: Identifiable, Equatable, Sendable {
    var id: MediaReference { media }
    let media: MediaReference
    let title: String
    let date: CivilDate
    let season: Int32?
    let episode: EpisodeReference?
    let number: Int32?
}

struct HomeSnapshot: Equatable, Sendable {
    let watching: ContinueWatchingSnapshot
    let upcoming: [HomeRelease]
    let available: [HomeRelease]

    func releases(upcoming future: Bool, all: Bool) -> ArraySlice<HomeRelease> {
        let group = future ? upcoming : available
        return group.prefix(all ? group.count : 3)
    }
}

extension PersonalTrackingStore {
    /// Both sections share a GRDB read, civil day and restore generation.
    func observeHome() -> RefreshableObservation<HomeSnapshot> {
        database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, last in
            guard let last else { return true }
            let a = value.watching, b = last.watching
            return (a.restoreGeneration, a.mutationRevision) >= (b.restoreGeneration, b.mutationRevision)
                && value != last
        }) { db in
            let today = try Self.resolveToday(clock(), timeZone: timeZone())
            let watching = try Self.fetchContinueWatchingSnapshot(db, today: today)
            let day = today.epochDay
            // Rank by the local owner before resolving its qualified primary alias.
            let rows = try Row.fetchAll(db, sql: """
                WITH ranked AS (
                    SELECT r.media_id, r.event_day, s.position AS season,
                           e.position AS number, e.external_id AS episode,
                           ROW_NUMBER() OVER (PARTITION BY r.media_id ORDER BY
                               CASE WHEN r.event_day >= :day THEN 0 ELSE 1 END,
                               abs(r.event_day - :day), e.id IS NULL, s.position, e.position) AS rank
                    FROM release_events r
                    JOIN library_membership l ON l.media_id = r.media_id
                    LEFT JOIN seasons s ON s.id = r.season_id
                    LEFT JOIN episodes e ON e.id = r.episode_id
                    WHERE r.event_day BETWEEN :day - 7 AND :day + 30
                )
                SELECT ranked.*, m.kind, m.title,
                       (SELECT min(CAST(a.external_id AS TEXT)) FROM media_aliases a
                        WHERE a.media_id = m.id) AS primary_ext
                FROM ranked JOIN media m ON m.id = ranked.media_id
                WHERE rank = 1
                ORDER BY abs(event_day - :day), m.title, m.kind, primary_ext
                """, arguments: ["day": day])
            var upcoming = [HomeRelease](), available = [HomeRelease]()
            for row in rows {
                guard let date = row.civilDate("event_day") else { throw PersistenceError.invalidRecord }
                let episode: Int64? = row["episode"]
                let item = HomeRelease(
                    media: try Self.decodePrimaryReference(row), title: try row.requiredText("title").string,
                    date: date, season: row["season"],
                    episode: try episode.map { EpisodeReference(identifier: try PortableStore.tmdbIdentifier($0)) },
                    number: row["number"]
                )
                if date > today { upcoming.append(item) } else { available.append(item) }
            }
            return HomeSnapshot(watching: watching, upcoming: upcoming, available: available)
        }
    }
}
