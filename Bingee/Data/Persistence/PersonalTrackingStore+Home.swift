import Foundation
import GRDB

enum HomeReleaseEventKind: String, Hashable, Sendable {
    case movieRelease = "MOVIE_RELEASE"
    case seasonPremiere = "SEASON_PREMIERE"
    case episodeAiring = "EPISODE_AIRING"

    var priority: Int {
        switch self {
        case .episodeAiring: 0
        case .seasonPremiere: 1
        case .movieRelease: 2
        }
    }
}

struct HomeRelease: Identifiable, Hashable, Sendable {
    var id: MediaReference { media }
    let media: MediaReference
    let titleText: ExactText
    var title: String { titleText.string }
    let posterURL: ExactText?
    let eventKind: HomeReleaseEventKind
    let date: CivilDate
    let season: Int32?
    let episode: EpisodeReference?
    let number: Int32?
    let subjectTitle: String?
}

struct HomeSnapshot: Equatable, Sendable {
    static let summaryLimit = 3
    static let windowPastDays: Int64 = 7
    static let windowFutureDays: Int64 = 30

    var lastCalendarSuccess: PortableInstant? = nil
    let watching: ContinueWatchingSnapshot
    let upcoming: [HomeRelease]
    let available: [HomeRelease]
    let language: PortablePreferences.Language
    let hideEpisodeSpoilers: Bool

    var evaluatedOn: CivilDate { watching.evaluatedOn }
    var restoreGeneration: Int64 { watching.restoreGeneration }
    var mutationRevision: Int64 { watching.mutationRevision }
    var isEmpty: Bool { watching.entries.isEmpty && upcoming.isEmpty && available.isEmpty }

    func releases(upcoming future: Bool, all: Bool) -> ArraySlice<HomeRelease> {
        let group = future ? upcoming : available
        return group.prefix(all ? group.count : Self.summaryLimit)
    }

    func totalReleasesCount(upcoming future: Bool) -> Int {
        future ? upcoming.count : available.count
    }
}

extension PersonalTrackingStore {
    /// Reads a coherent offline Home snapshot inside a single SQLite read transaction.
    func homeSnapshot(asOf date: CivilDate? = nil) async throws -> HomeSnapshot {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchHomeSnapshot(db, today: today)
        }
    }

    /// Both sections and spoiler preferences share a single GRDB read, civil day, generation, and revision.
    func observeHome(asOf date: CivilDate? = nil) -> RefreshableObservation<HomeSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, last in
            guard let last else { return true }
            let a = value.watching, b = last.watching
            return (a.restoreGeneration, a.mutationRevision) >= (b.restoreGeneration, b.mutationRevision)
                && value != last
        }) { db in
            let today = try date ?? Self.resolveToday(now(), timeZone: zone())
            return try Self.fetchHomeSnapshot(db, today: today)
        }
    }

    private static func fetchHomeSnapshot(_ db: Database, today: CivilDate) throws -> HomeSnapshot {
        let watching = try Self.fetchContinueWatchingSnapshot(db, today: today)
        let preferences = try PortableStore.preferences(db)
        let day = today.epochDay
        let lowerBound = today.adding(days: -HomeSnapshot.windowPastDays)?.epochDay ?? CivilDate.min.epochDay
        let upperBound = today.adding(days: HomeSnapshot.windowFutureDays)?.epochDay ?? CivilDate.max.epochDay

        // Rank by local media owner across aliases (DOMAIN-CALENDAR-001 / R-11):
        // today first, then nearest future, then most recent past; same-day episode beats premiere.
        let rows = try Row.fetchAll(db, sql: """
            WITH ranked AS (
                SELECT r.media_id, r.event_type, r.event_day,
                       s.position AS season, s.name AS season_name,
                       e.position AS number, e.external_id AS episode, e.title AS episode_title,
                       ROW_NUMBER() OVER (PARTITION BY r.media_id ORDER BY
                           CASE WHEN r.event_day >= :day THEN 0 ELSE 1 END,
                           abs(r.event_day - :day),
                           CASE r.event_type
                               WHEN 'EPISODE_AIRING' THEN 0
                               WHEN 'SEASON_PREMIERE' THEN 1
                               ELSE 2
                           END,
                           s.position ASC,
                           e.position ASC) AS rank
                FROM release_events r
                JOIN library_membership l ON l.media_id = r.media_id
                LEFT JOIN seasons s ON s.id = r.season_id
                LEFT JOIN episodes e ON e.id = r.episode_id
                WHERE r.event_day BETWEEN :lower AND :upper
            )
            SELECT ranked.*, m.kind, m.title, m.poster_url,
                   (SELECT min(CAST(a.external_id AS TEXT)) FROM media_aliases a
                    WHERE a.media_id = m.id) AS primary_ext
            FROM ranked JOIN media m ON m.id = ranked.media_id
            WHERE rank = 1
            """, arguments: ["day": day, "lower": lowerBound, "upper": upperBound])

        var upcoming = [HomeRelease]()
        var available = [HomeRelease]()
        for row in rows {
            guard let date = row.civilDate("event_day"),
                  let eventTypeRaw: String = row["event_type"],
                  let eventKind = HomeReleaseEventKind(rawValue: eventTypeRaw)
            else {
                throw PersistenceError.invalidRecord
            }
            let episode: Int64? = row["episode"]
            let titleText = try row.requiredText("title")
            let posterURL = try row.exactText("poster_url")
            let subjectTitle: String?
            switch eventKind {
            case .episodeAiring:
                subjectTitle = try row.exactText("episode_title")?.string
            case .seasonPremiere:
                subjectTitle = try row.exactText("season_name")?.string
            case .movieRelease:
                subjectTitle = nil
            }
            let item = HomeRelease(
                media: try Self.decodePrimaryReference(row),
                titleText: titleText,
                posterURL: posterURL,
                eventKind: eventKind,
                date: date,
                season: row["season"],
                episode: try episode.map { EpisodeReference(identifier: try PortableStore.tmdbIdentifier($0)) },
                number: row["number"],
                subjectTitle: subjectTitle?.isEmpty == true ? nil : subjectTitle
            )
            if date > today {
                upcoming.append(item)
            } else {
                available.append(item)
            }
        }

        // Earliest future first for Upcoming; today then most recent past for Available.
        upcoming.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return compareHomeReleaseTies(lhs, rhs)
        }
        available.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return compareHomeReleaseTies(lhs, rhs)
        }

        return HomeSnapshot(
            lastCalendarSuccess: try String.fetchOne(db, sql: "SELECT succeeded FROM calendar_refresh")
                .flatMap(PortableInstant.init(iso8601:)),
            watching: watching,
            upcoming: upcoming,
            available: available,
            language: preferences.language,
            hideEpisodeSpoilers: preferences.hideEpisodeSpoilers
        )
    }

    private static func compareHomeReleaseTies(_ lhs: HomeRelease, _ rhs: HomeRelease) -> Bool {
        if lhs.eventKind.priority != rhs.eventKind.priority {
            return lhs.eventKind.priority < rhs.eventKind.priority
        }
        return CollectionProjectionPolicy.compareTitleAndIdentity(
            lhsTitle: lhs.titleText,
            lhsRef: lhs.media,
            rhsTitle: rhs.titleText,
            rhsRef: rhs.media
        )
    }
}
