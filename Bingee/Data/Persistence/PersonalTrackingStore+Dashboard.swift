import Foundation
import GRDB

struct DashboardPoster: Equatable, Identifiable, Sendable {
    let primaryReference: MediaReference
    let title: ExactText
    let posterURL: ExactText?
    var id: MediaReference { primaryReference }
    var kind: MediaKind { primaryReference.kind }
}

struct DashboardSnapshot: Equatable, Sendable {
    let generation: Int64
    let revision: Int64
    let zone: String
    let today: CivilDate
    let lifetime: ViewingActivity
    let completedSeries: Int
    let counts: CollectionCounts
    let watching: [DashboardPoster]
    let favorites: [DashboardPoster]
    let lists: [ListSummary]
}

extension PersonalTrackingStore {
    func observeDashboard() -> RefreshableObservation<DashboardSnapshot> {
        let now = clock, zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, previous in
            let current = zone()
            guard value.generation.isMultiple(of: 2), current.identifier == value.zone,
                  now().civilDate(in: current) == value.today else { return false }
            return Self.shouldEmit(value, after: previous) { ($0.generation, $0.revision) }
        }) { db in
            let current = zone()
            let today = try Self.resolveToday(now(), timeZone: current)
            return try Self.fetchDashboard(db, today: today, zone: current.identifier)
        }
    }

    private static func fetchDashboard(_ db: Database, today: CivilDate, zone: String) throws -> DashboardSnapshot {
        let coordinates = try fetchCoordinationCoordinates(db)
        var lifetime = ViewingActivity()
        let totals = try Row.fetchAll(db, sql: """
            SELECT 1 AS movie, count(*) AS n, count(*)-count(m.runtime_minutes) AS missing,
                   coalesce(sum(m.runtime_minutes),0) AS minutes
            FROM movie_viewing v JOIN media m ON m.id=v.media_id
            UNION ALL
            SELECT 0, count(*), count(*)-count(e.runtime_minutes), coalesce(sum(e.runtime_minutes),0)
            FROM episode_viewing v JOIN episodes e ON e.id=v.episode_id
            JOIN seasons s ON s.id=e.season_id WHERE s.position>0
            """)
        for row in totals { try lifetime.record(row) }

        // Completion includes titles outside the library. Only members belong on a shelf.
        var started: [Int64: Bool] = [:]
        let completed = try completedSeriesCount(db, today) { started[$0] = $1 }
        guard let counts = try Row.fetchOne(db, sql: """
            SELECT count(*) AS members, count(v.media_id) AS movies, count(a.media_id) AS abandoned,
                   (SELECT count(*) FROM favorites) AS favorites
            FROM library_membership l
            LEFT JOIN movie_viewing v ON v.media_id=l.media_id
            LEFT JOIN abandoned_series a ON a.media_id=l.media_id
            """) else { throw PersistenceError.invalidRecord }

        var watching = 0
        var watched: Int = counts["movies"]
        let series = try Row.fetchCursor(db, sql: """
            SELECT l.media_id, l.added_s, l.added_ns
            FROM library_membership l JOIN media m ON m.id=l.media_id
            WHERE m.kind='SERIES'
            ORDER BY l.added_s DESC, l.added_ns DESC
            """)
        var current = PosterShelf()
        while let row = try series.next() {
            try Task.checkCancellation()
            guard let complete = started[row["media_id"]] else { continue }
            if complete {
                watched += 1
            } else {
                watching += 1
                try current.consider(row, db: db)
            }
        }
        let favorites = try Row.fetchCursor(db, sql: """
            SELECT media_id, added_s, added_ns FROM favorites ORDER BY added_s DESC, added_ns DESC
            """)
        var saved = PosterShelf()
        while let row = try favorites.next() {
            try Task.checkCancellation()
            if try !saved.consider(row, db: db) { break }
        }
        let members: Int = counts["members"]
        let abandoned: Int = counts["abandoned"]
        return DashboardSnapshot(
            generation: coordinates.generation, revision: coordinates.revision, zone: zone, today: today,
            lifetime: lifetime, completedSeries: completed,
            counts: CollectionCounts(watching: watching, watchLater: members - watching - watched - abandoned,
                                     watched: watched, favorites: counts["favorites"], abandoned: abandoned),
            watching: try current.posters(db), favorites: try saved.posters(db),
            lists: try listSummaries(db, recentLimit: CollectionsDashboardPreview.defaultLimit, today: today)
        )
    }

    // Read only keys until the seventh eligible instant, including ties. SQLite
    // cannot reproduce the domain's Unicode case folding with NOCASE.
    private struct PosterShelf {
        private let limit = CollectionsDashboardPreview.defaultLimit
        private var dates: [Int64: PortableInstant?] = [:]
        private var cutoff: PortableInstant?
        private var selected: [(poster: DashboardPoster, date: PortableInstant?)] = []

        @discardableResult
        mutating func consider(_ row: Row, db: Database) throws -> Bool {
            let date = try row.optionalInstant(seconds: "added_s", nanos: "added_ns")
            if selected.count + dates.count >= limit, date != cutoff { return false }
            cutoff = date
            dates.updateValue(date, forKey: row["media_id"])
            // Bound memory and SQL parameters even if all dates are unknown.
            if dates.count == 128 { try flush(db) }
            return true
        }

        mutating func posters(_ db: Database) throws -> [DashboardPoster] {
            try flush(db)
            return selected.map { $0.poster }
        }

        private mutating func flush(_ db: Database) throws {
            guard !dates.isEmpty else { return }
            let ids = Array(dates.keys)
            let request: SQLRequest<Row> = """
                SELECT m.id, m.kind, m.title, m.poster_url, CAST(a.external_id AS TEXT) AS primary_ext
                FROM media m JOIN media_aliases a ON a.media_id=m.id AND a.is_alias=0
                WHERE m.id IN \(ids)
                """
            let candidates = try Row.fetchCursor(db, request)
            while let row = try candidates.next() {
                let poster = DashboardPoster(primaryReference: try decodePrimaryReference(row),
                                             title: try row.requiredText("title"), posterURL: try row.exactText("poster_url"))
                selected.append((poster, dates[row["id"]] ?? nil))
            }
            selected.sort { lhs, rhs in
                if lhs.date != rhs.date {
                    guard let left = lhs.date else { return false }
                    guard let right = rhs.date else { return true }
                    return left > right
                }
                return CollectionProjectionPolicy.compareTitleAndIdentity(
                    lhsTitle: lhs.poster.title, lhsRef: lhs.poster.id, rhsTitle: rhs.poster.title, rhsRef: rhs.poster.id
                )
            }
            selected = Array(selected.prefix(limit))
            dates.removeAll(keepingCapacity: true)
        }
    }
}
