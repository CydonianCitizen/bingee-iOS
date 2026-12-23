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

    enum Period: Int, CaseIterable, Sendable { case today, upcoming, recent }
    enum Request: Equatable, Sendable {
        case complete
        case page([Period: Int])
        case widget
    }
    static let pageSize = 20
    var counts: [Period: Int] = [:]
    var pages: [Period: Int] = [:]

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
    func homeSnapshot(asOf date: CivilDate? = nil, request: HomeSnapshot.Request = .complete) async throws -> HomeSnapshot {
        let now = clock
        let zone = timeZone
        return try await database.read { db in
            let current = zone()
            let today = try date ?? Self.resolveToday(now(), timeZone: current)
            let snapshot = try Self.fetchHomeSnapshot(db, today: today, zoneID: current.identifier, request: request)
            guard snapshot.restoreGeneration.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            return snapshot
        }
    }

    /// Calendar sections and spoiler preferences share a single GRDB read, civil day, generation, and revision.
    func observeHome(asOf date: CivilDate? = nil, request: HomeSnapshot.Request = .complete) -> RefreshableObservation<HomeSnapshot> {
        let now = clock
        let zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, last in
            let current = zone()
            guard value.restoreGeneration.isMultiple(of: 2), value.zoneID == current.identifier,
                  value.evaluatedOn == (date ?? now().civilDate(in: current)) else { return false }
            return Self.shouldEmit(value, after: last) { ($0.watching.restoreGeneration, $0.watching.mutationRevision) }
        }) { db in
            let current = zone()
            let today = try date ?? Self.resolveToday(now(), timeZone: current)
            return try Self.fetchHomeSnapshot(db, today: today, zoneID: current.identifier, request: request)
        }
    }

    private static func fetchHomeSnapshot(_ db: Database, today: CivilDate, zoneID: String, request: HomeSnapshot.Request) throws -> HomeSnapshot {
        let watching = try Self.fetchContinueWatchingSnapshot(db, today: today)
        let preferences = try PortableStore.preferences(db)
        let calendar = try calendarEvents(db, today: today, request: request)
        let summary = calendar.summary
        return HomeSnapshot(
            zoneID: zoneID, events: calendar.events, counts: calendar.counts, pages: calendar.pages,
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

    private struct CalendarRows {
        var events = [HomeRelease]()
        var summary = [HomeRelease]()
        var counts = [HomeSnapshot.Period: Int]()
        var pages = [HomeSnapshot.Period: Int]()
    }

    private static func calendarEvents(
        _ db: Database, today: CivilDate, request: HomeSnapshot.Request? = nil
    ) throws -> CalendarRows {
        let center = request == nil
        let lower = today.adding(days: center ? -30 : -HomeSnapshot.windowPastDays) ?? .min
        let upper = center ? today.adding(days: 30) ?? .max : .max
        let day = today.epochDay
        let priority = "CASE r.event_type WHEN 'EPISODE_AIRING' THEN 0 WHEN 'SEASON_PREMIERE' THEN 1 ELSE 2 END"
        let primary = "(SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id=m.id AND a.is_alias = 0)"
        let ties = """
            release_title_fold(m.title) COLLATE swiftCompare, m.title, \(primary), m.kind,
            s.position, e.position, COALESCE(r.episode_id,r.season_id,r.media_id)
            """
        let joins = """
            FROM release_events r
            JOIN library_membership l ON l.media_id=r.media_id
            JOIN media m ON m.id=r.media_id
            LEFT JOIN seasons s ON s.id=r.season_id AND s.media_id=m.id
            LEFT JOIN episodes e ON e.id=r.episode_id AND e.season_id=s.id
            """
        let bucket = "CASE WHEN r.event_day=\(day) THEN 0 WHEN r.event_day>\(day) THEN 1 ELSE 2 END"
        let order = "CASE WHEN r.event_day<\(day) THEN -r.event_day ELSE r.event_day END, \(priority), \(ties)"
        var result = CalendarRows()
        let selection: String
        switch request {
        case .widget:
            selection = """
                SELECT r.id, 1 AS visible, 0 AS summary, 0 AS period, 0 AS position
                \(joins) WHERE r.event_day >= \(day)
                ORDER BY r.event_day, \(priority), widget_title(m.title) COLLATE swiftCompare,
                         COALESCE(CAST(e.external_id AS TEXT),CAST(s.external_id AS TEXT),\(primary)), \(ties)
                LIMIT 2
                """
        case .page(let requested):
            let size = HomeSnapshot.pageSize
            var offsets = [String]()
            for row in try Row.fetchAll(db, sql: """
                SELECT \(bucket) AS period, COUNT(*) AS n FROM release_events r
                JOIN library_membership l ON l.media_id=r.media_id WHERE r.event_day >= ? GROUP BY period
                """, arguments: [lower.epochDay]) {
                guard let period = HomeSnapshot.Period(rawValue: row["period"]) else { throw PersistenceError.invalidRecord }
                let count: Int = row["n"]
                let page = min(max(0, requested[period] ?? 0), (count - 1) / size)
                result.counts[period] = count
                result.pages[period] = page
                offsets.append("WHEN \(period.rawValue) THEN \(page * size)")
            }
            guard !offsets.isEmpty else { return result }
            // Rank IDs only. Hydrate titles, artwork and viewing state after the page cut.
            selection = """
                WITH ranked AS (
                    SELECT r.id, r.media_id, \(bucket) AS period,
                           ROW_NUMBER() OVER (PARTITION BY \(bucket) ORDER BY \(order)) AS position
                    \(joins) WHERE r.event_day >= \(lower.epochDay)
                ), owners AS (
                    SELECT *, ROW_NUMBER() OVER (PARTITION BY media_id ORDER BY period,position)=1 AS first_owner,
                           CASE period \(offsets.joined(separator: " ")) END AS skipped FROM ranked
                ), marked AS (
                    SELECT *, position > skipped AND position <= skipped + \(size) AS visible,
                           first_owner AND SUM(first_owner) OVER (PARTITION BY period ORDER BY position)
                               <= \(HomeSnapshot.summaryLimit) AS summary FROM owners
                )
                SELECT id,visible,summary,period,position FROM marked WHERE visible OR summary
                """
        case .complete, nil:
            let ordering = center
                ? "CASE WHEN r.event_day>\(day) THEN 0 WHEN r.event_day=\(day) THEN 1 ELSE 2 END, CASE WHEN r.event_day<\(day) THEN -r.event_day ELSE r.event_day END, \(ties)"
                : "\(bucket), \(order)"
            selection = """
                SELECT r.id, 1 AS visible, 1 AS summary, 0 AS period,
                       ROW_NUMBER() OVER (ORDER BY \(ordering)) AS position
                \(joins) WHERE r.event_day BETWEEN \(lower.epochDay) AND \(upper.epochDay) AND \(center ? followed : "1")
                """
        }
        let rows = try Row.fetchCursor(db, sql: """
            WITH selected AS (\(selection))
            SELECT selected.visible, selected.summary, r.event_type, r.event_day, r.media_id, r.season_id, r.episode_id,
                   s.position AS season, s.external_id AS season_external_id, s.name AS season_name, e.position AS number,
                   EXISTS(SELECT 1 FROM episode_viewing v WHERE v.episode_id=e.id) AS watched,
                   e.external_id AS episode, e.title AS episode_title, m.kind, m.title, m.poster_url,
                   \(primary) AS primary_ext
            \(joins) JOIN selected ON selected.id=r.id
            ORDER BY selected.period, selected.position
            """)
        var seen = Set<MediaReference>()
        while let row = try rows.next() {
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
            if row["visible"] as Bool { result.events.append(item) }
            if !center, row["summary"] as Bool, seen.insert(item.media).inserted { result.summary.append(item) }
        }
        return result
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
            return Self.shouldEmit(value, after: last) { ($0.generation, $0.revision) }
        }) { db in
            let current = zone()
            let today = try Self.resolveToday(now(), timeZone: current)
            let coords = try Self.fetchCoordinationCoordinates(db)
            let preferences = try PortableStore.preferences(db)
            let followed = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM library_membership l JOIN media m ON m.id=l.media_id
                              WHERE \(Self.followed))
                """) == true
            let events = try Self.calendarEvents(db, today: today).events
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
