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

extension PortableStore.ReleaseEventTarget {
    var subject: Int64 {
        switch self {
        case .movieRelease(let media): media.value
        case .seasonPremiere(_, let season): season.value
        case .episodeAiring(_, _, let episode): episode.value
        }
    }
}

struct HomeRelease: Identifiable, Hashable, Sendable {
    let id: PortableStore.ReleaseEventTarget
    let media: MediaReference
    let titleText: ExactText
    var title: String { titleText.string }
    let posterURL: ExactText?
    let eventKind: HomeReleaseEventKind
    let date: CivilDate
    let season: Int32?
    let seasonExternalID: Int64?
    let episode: EpisodeReference?
    let number: Int32?
    let watched: Bool
    let subjectTitle: String?
}

struct HomeSnapshot: Equatable, Sendable {
    static let summaryLimit = 3
    static let windowPastDays: Int64 = 7
    let zoneID: String
    let events: [HomeRelease]

    enum Period: CaseIterable { case today, upcoming, recent }

    func rows(_ period: Period, all: Bool) -> [HomeRelease] {
        let source = all ? events : upcoming + available
        return source.filter {
            switch period {
            case .today: $0.date == evaluatedOn
            case .upcoming: $0.date > evaluatedOn
            case .recent: $0.date < evaluatedOn
            }
        }
    }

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
        let group = all ? events.filter { ($0.date > evaluatedOn) == future } : (future ? upcoming : available)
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
            let current = zone()
            let today = try date ?? Self.resolveToday(now(), timeZone: current)
            let snapshot = try Self.fetchHomeSnapshot(db, today: today, zoneID: current.identifier)
            guard snapshot.restoreGeneration.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            return snapshot
        }
    }

    /// Calendar sections and spoiler preferences share a single GRDB read, civil day, generation, and revision.
    func observeHome(asOf date: CivilDate? = nil) -> RefreshableObservation<HomeSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, last in
            let current = zone()
            guard value.restoreGeneration.isMultiple(of: 2), value.zoneID == current.identifier,
                  value.evaluatedOn == (date ?? now().civilDate(in: current)) else { return false }
            guard let last else { return true }
            let a = value.watching, b = last.watching
            return (a.restoreGeneration, a.mutationRevision) >= (b.restoreGeneration, b.mutationRevision)
                && value != last
        }) { db in
            let current = zone()
            let today = try date ?? Self.resolveToday(now(), timeZone: current)
            return try Self.fetchHomeSnapshot(db, today: today, zoneID: current.identifier)
        }
    }

    private static func fetchHomeSnapshot(_ db: Database, today: CivilDate, zoneID: String) throws -> HomeSnapshot {
        let watching = try Self.fetchContinueWatchingSnapshot(db, today: today)
        let preferences = try PortableStore.preferences(db)
        let events = try calendarEvents(db, today: today, center: false)
        var seen = Set<MediaReference>()
        let summary = events.filter { seen.insert($0.media).inserted }
        return HomeSnapshot(
            zoneID: zoneID, events: events,
            lastCalendarSuccess: try String.fetchOne(db, sql: "SELECT succeeded FROM calendar_refresh")
                .flatMap(PortableInstant.init(iso8601:)),
            watching: watching,
            upcoming: summary.filter { $0.date > today },
            available: summary.filter { $0.date <= today },
            language: preferences.language,
            hideEpisodeSpoilers: preferences.hideEpisodeSpoilers
        )
    }

    private static let followed = "m.kind='SERIES' AND NOT EXISTS (SELECT 1 FROM abandoned_series a WHERE a.media_id=m.id)"

    private static func calendarEvents(_ db: Database, today: CivilDate, center: Bool) throws -> [HomeRelease] {
        let lower = today.adding(days: center ? -30 : -HomeSnapshot.windowPastDays) ?? .min
        let upper = center ? today.adding(days: 30) ?? .max : .max
        let rows = try Row.fetchAll(db, sql: """
            SELECT r.event_type, r.event_day, r.media_id, r.season_id, r.episode_id,
                   s.position AS season, s.external_id AS season_external_id, s.name AS season_name, e.position AS number,
                   EXISTS(SELECT 1 FROM episode_viewing v WHERE v.episode_id=e.id) AS watched,
                   e.external_id AS episode, e.title AS episode_title, m.kind, m.title, m.poster_url,
                   (SELECT min(CAST(a.external_id AS TEXT)) FROM media_aliases a
                    WHERE a.media_id=m.id) AS primary_ext
            FROM release_events r
            JOIN library_membership l ON l.media_id=r.media_id
            JOIN media m ON m.id=r.media_id
            LEFT JOIN seasons s ON s.id=r.season_id AND s.media_id=m.id
            LEFT JOIN episodes e ON e.id=r.episode_id AND e.season_id=s.id
            WHERE r.event_day BETWEEN ? AND ? AND \(center ? followed : "1")
            """, arguments: [lower.epochDay, upper.epochDay])
        var events = [HomeRelease]()
        var seen = Set<PortableStore.ReleaseEventTarget>()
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
            let id = try PortableStore.releaseTarget(row)
            guard seen.insert(id).inserted else { continue }
            let item = HomeRelease(
                id: id,
                media: try Self.decodePrimaryReference(row),
                titleText: titleText,
                posterURL: posterURL,
                eventKind: eventKind,
                date: date,
                season: row["season"],
                seasonExternalID: row["season_external_id"],
                episode: try episode.map { EpisodeReference(identifier: try PortableStore.tmdbIdentifier($0)) },
                number: row["number"],
                watched: row["watched"],
                subjectTitle: subjectTitle?.isEmpty == true ? nil : subjectTitle
            )
            events.append(item)
        }

        // Home order also selects the first eligible event per owner for Summary.
        func bucket(_ date: CivilDate) -> Int {
            if date == today { return center ? 1 : 0 }
            if date > today { return center ? 0 : 1 }
            return 2
        }
        return events.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                let a = bucket(lhs.date), b = bucket(rhs.date)
                if a != b { return a < b }
                return a == 2 ? lhs.date > rhs.date : lhs.date < rhs.date
            }
            if !center && lhs.eventKind != rhs.eventKind {
                return lhs.eventKind.priority < rhs.eventKind.priority
            }
            return compareHomeReleaseTies(lhs, rhs)
        }
    }

    private static func compareHomeReleaseTies(_ lhs: HomeRelease, _ rhs: HomeRelease) -> Bool {
        if lhs.media == rhs.media {
            return (lhs.season ?? -1, lhs.number ?? -1, lhs.id.subject)
                < (rhs.season ?? -1, rhs.number ?? -1, rhs.id.subject)
        }
        return CollectionProjectionPolicy.compareTitleAndIdentity(
            lhsTitle: lhs.titleText,
            lhsRef: lhs.media,
            rhsTitle: rhs.titleText,
            rhsRef: rhs.media
        )
    }

    func validRelease(_ item: HomeRelease, generation: Int64, center: Bool) async throws -> Bool {
        let now = clock, zone = timeZone
        return try await database.read { db in
            guard generation.isMultiple(of: 2), try Self.fetchCoordinationCoordinates(db).generation == generation,
                  let owner = try PortableStore.resolveMedia(db, reference: item.media) else { return false }
            let delta = item.date.epochDay - (try Self.resolveToday(now(), timeZone: zone())).epochDay
            guard center ? (-30...30).contains(delta) : delta >= -7 else { return false }
            return try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM release_events r
                    JOIN media m ON m.id=r.media_id JOIN library_membership l ON l.media_id=m.id
                    LEFT JOIN seasons s ON s.id=r.season_id AND s.media_id=m.id
                    LEFT JOIN episodes e ON e.id=r.episode_id AND e.season_id=s.id
                    WHERE m.id=? AND r.event_type=? AND r.event_day=?
                    AND COALESCE(r.episode_id,r.season_id,r.media_id)=?
                    AND s.position IS ? AND e.external_id IS ? AND e.position IS ?
                    AND \(center ? Self.followed : "1"))
                """, arguments: [owner.value, item.eventKind.rawValue, item.date.epochDay, item.id.subject,
                    item.season, try item.episode.map { try PortableStore.tmdbID($0.identifier) }, item.number]) == true
        }
    }

    func observeReleaseCenter() -> RefreshableObservation<ReleaseCenterSnapshot> {
        let now = clock, zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, last in
            let current = zone()
            guard value.generation.isMultiple(of: 2), value.zoneID == current.identifier,
                  value.today == now().civilDate(in: current) else { return false }
            guard let last else { return true }
            return (value.generation, value.revision) >= (last.generation, last.revision) && value != last
        }) { db in
            let current = zone()
            let today = try Self.resolveToday(now(), timeZone: current)
            let coords = try Self.fetchCoordinationCoordinates(db)
            let preferences = try PortableStore.preferences(db)
            let followed = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM library_membership l JOIN media m ON m.id=l.media_id
                              WHERE \(Self.followed))
                """) == true
            let events = try Self.calendarEvents(db, today: today, center: true)
            let grouped = Dictionary<ReleaseCenterSnapshot.Period, [HomeRelease]>(grouping: events) { event -> ReleaseCenterSnapshot.Period in
                switch event.date.epochDay - today.epochDay {
                case 1...: .upcoming
                case 0: .today
                case -7 ... -1: .week
                default: .earlier
                }
            }
            return ReleaseCenterSnapshot(generation: coords.generation, revision: coords.revision,
                today: today, zoneID: current.identifier, language: preferences.language,
                hideSpoilers: preferences.hideEpisodeSpoilers, followed: followed, grouped: grouped)
        }
    }
}

struct ReleaseCenterSnapshot: Equatable, Sendable {
    enum Period: CaseIterable, Sendable { case upcoming, today, week, earlier }
    let generation: Int64
    let revision: Int64
    let today: CivilDate
    let zoneID: String
    let language: PortablePreferences.Language
    let hideSpoilers: Bool
    let followed: Bool
    let grouped: [Period: [HomeRelease]]
    var sections: [Period] { Period.allCases.filter { grouped[$0] != nil } }
}
