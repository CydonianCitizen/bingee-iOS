import Foundation
import GRDB

struct ViewingActivity: Equatable, Sendable {
    struct Component: Equatable, Sendable {
        var count: Int64 = 0
        var minutes: Int64 = 0
        var unknown: Int64 = 0
        var incomplete: Bool { unknown > 0 }
    }

    var movies = Component()
    var episodes = Component()
    var totalMinutes: Int64 { movies.minutes + episodes.minutes }
    var incomplete: Bool { movies.incomplete || episodes.incomplete }
    var isEmpty: Bool { movies.count == 0 && episodes.count == 0 }

    mutating func record(_ row: Row) throws {
        let movie: Bool = row["movie"]
        var component = movie ? movies : episodes
        component.count += row["n"] as Int64
        component.unknown += row["missing"] as Int64
        let minutes: Int64 = row["minutes"]
        guard minutes <= Int64.max - totalMinutes else { throw PersistenceError.invalidRecord }
        component.minutes += minutes
        if movie { movies = component } else { episodes = component }
    }
}

struct ViewingStatistics: Sendable, Equatable {
    let generation: Int64
    let revision: Int64
    let zone: String
    let today: CivilDate
    let lifetime: ViewingActivity
    let completedSeries: Int
    let years: ClosedRange<Int32>
    let year: Int32
    let ratings: RatingInsights
    let taste: [TasteScope: TasteRanking]
    let dashboard: CollectionsDashboardPreview?
    let months: [ViewingActivity]
}

extension PersonalTrackingStore {
    func viewingStatistics(year: Int32? = nil) async throws -> ViewingStatistics {
        let now = clock, zone = timeZone
        return try await database.read { db in
            let result = try Self.fetchViewing(db, now(), zone(), year)
            guard result.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            return result
        }
    }

    func observeViewing(year: Int32? = nil, dashboard: Bool = false) -> RefreshableObservation<ViewingStatistics> {
        let now = clock, zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, previous in
            let current = zone()
            guard value.generation.isMultiple(of: 2), current.identifier == value.zone,
                  now().civilDate(in: current) == value.today else { return false }
            return Self.shouldEmit(value, after: previous) { ($0.generation, $0.revision) }
        }) { db in
            try Self.fetchViewing(db, now(), zone(), year, dashboard: dashboard)
        }
    }

    private static func fetchViewing(_ db: Database, _ now: PortableInstant, _ zone: TimeZone,
                                     _ selection: Int32?, dashboard: Bool = false) throws -> ViewingStatistics {
        let coordinates = try fetchCoordinationCoordinates(db)
        guard let frozen = TimeZone(identifier: zone.identifier) else { throw PersistenceError.invalidRecord }
        let today = try resolveToday(now, timeZone: frozen)
        let requested = selection ?? today.year
        var first = today.year
        var lifetime = ViewingActivity()
        var current = Array(repeating: ViewingActivity(), count: 12)
        var selected = current
        // Both viewing tables have one row per local identity. Never fan out through aliases.
        let rows = try Row.fetchCursor(db, sql: """
            WITH activity(movie,day,runtime) AS (
              SELECT 1,coalesce(v.watched_day,history_day(v.watched_s,:zone)),m.runtime_minutes
              FROM movie_viewing v JOIN media m ON m.id=v.media_id
              UNION ALL
              SELECT 0,history_day(v.watched_s,:zone),e.runtime_minutes
              FROM episode_viewing v JOIN episodes e ON e.id=v.episode_id
              JOIN seasons s ON s.id=e.season_id WHERE s.position>0
            )
            SELECT movie,day,count(*) AS n,count(*)-count(runtime) AS missing,
                   coalesce(sum(runtime),0) AS minutes FROM activity GROUP BY movie,day
            """, arguments: ["zone": frozen.identifier])
        while let row = try rows.next() {
            try Task.checkCancellation()
            try lifetime.record(row)
            guard let day = row.civilDate("day") else { throw PersistenceError.invalidRecord }
            guard day <= today else { continue }
            first = min(first, day.year)
            let index = Int(day.month) - 1
            if day.year == today.year { try current[index].record(row) }
            else if day.year == requested { try selected[index].record(row) }
        }
        let years = first...today.year
        let year = years.contains(requested) ? requested : today.year
        return ViewingStatistics(generation: coordinates.generation, revision: coordinates.revision,
            zone: frozen.identifier, today: today, lifetime: lifetime,
            completedSeries: try completedSeriesCount(db, today), years: years, year: year,
            ratings: try fetchRatings(db, watchedOnly: true), taste: try fetchTaste(db),
            dashboard: dashboard ? try fetchCollectionsSnapshot(db, today: today)
                .dashboardPreview(limit: CollectionsDashboardPreview.defaultLimit) : nil,
            months: year == today.year ? current : selected)
    }

    static func completedSeriesCount(
        _ db: Database, _ today: CivilDate,
        onStarted: (_ mediaID: Int64, _ complete: Bool) -> Void = { _, _ in }
    ) throws -> Int {
        let sql = """
            WITH candidate_series(media_id) AS (
              SELECT DISTINCT s.media_id FROM episode_viewing v
              JOIN episodes e ON e.id=v.episode_id JOIN seasons s ON s.id=e.season_id
              LEFT JOIN abandoned_series a ON a.media_id=s.media_id
              WHERE s.position>0 AND e.is_withdrawn=0 AND a.media_id IS NULL
            )
            \(ProjectionSQL.seasonSummaryRows)
            """
        let day = today.epochDay
        let rows = try Row.fetchCursor(db, sql: sql, arguments: [day, day, day, day])
        var summaries: [SeasonProgressSummary] = []
        var previous: Int64?
        var count = 0
        func finishSeries() {
            guard let previous, !summaries.isEmpty else { return }
            // Only derived completion is relevant, independent of membership and historical evidence.
            let complete = SeriesProgressPolicy.evaluateSeries(seasonSummaries: summaries, isInLibrary: false,
                isAbandoned: false, historicalCompletion: nil).isDerivedComplete
            if complete { count += 1 }
            onStarted(previous, complete)
            summaries.removeAll(keepingCapacity: true)
        }
        while let row = try rows.next() {
            try Task.checkCancellation()
            let id: Int64 = row["media_id"]
            if previous != id { finishSeries() }
            previous = id
            summaries.append(try seasonSummary(row))
        }
        finishSeries()
        return count
    }
}
