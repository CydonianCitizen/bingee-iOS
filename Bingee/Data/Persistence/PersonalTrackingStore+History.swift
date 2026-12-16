import Foundation
import GRDB

enum HistoryFilter: Hashable, Sendable { case all, movies, series }

struct HistoryKey: Hashable, Sendable {
    let day: CivilDate
    let media: MediaReference
}

struct HistoryEpisode: Equatable, Identifiable, Sendable {
    let id: EpisodeReference
    let season: Int
    let number: Int
    let title: String?
    let watched: PortableInstant
}

struct HistoryEntry: Equatable, Identifiable, Sendable {
    let id: HistoryKey
    let title: String
    let poster: ExactText?
    let movieWatch: PortableInstant?
    let manualDay: CivilDate?
    let completion: PortableInstant?
    let completionDay: CivilDate?
    let count: Int
    var children: [HistoryEpisode] = []
    var more = false
}

struct HistoryScope: Equatable, Sendable {
    let generation: Int64
    let revision: Int64
    let zone: String
    let today: CivilDate
    let filter: HistoryFilter
}

struct HistoryRequest: Equatable, Sendable {
    var filter = HistoryFilter.all
    fileprivate var scope: HistoryScope?
    fileprivate var pivot: HistoryKey?
    fileprivate var before = 30
    fileprivate var after = 0
    fileprivate var children: [HistoryKey: HistoryEpisode] = [:]
}

extension HistoryRequest {
    init(filter: HistoryFilter) { self.init(); self.filter = filter }
}

struct HistoryWindow: Equatable, Sendable {
    let scope: HistoryScope
    let total: Int
    let factCount: Int
    let earlier: Bool
    let later: Bool
    let entries: [HistoryEntry]
    fileprivate let cursors: [HistoryKey: HistoryEpisode]

    enum Move { case earlier, later, stay }

    // The pivot belongs to the right half. Fetch both halves anew in one snapshot.
    func request(_ move: Move = .stay) -> HistoryRequest {
        var request = HistoryRequest(filter: scope.filter, scope: scope, children: cursors)
        guard let first = entries.first, let last = entries.last else { return request }
        switch move {
        case .earlier:
            request.pivot = first.id
            request.before = 30
            request.after = min(60, entries.count)
        case .later:
            request.pivot = last.id
            request.before = min(59, entries.count - 1)
            request.after = 31
        case .stay:
            request.pivot = first.id
            request.before = 0
            request.after = entries.count
        }
        return request
    }

    func children(of entry: HistoryEntry, restart: Bool = false) -> HistoryRequest {
        var next = request()
        next.children[entry.id] = restart ? nil : entry.children.last
        return next
    }

    func hasPreviousChildren(_ key: HistoryKey) -> Bool { cursors[key] != nil }
}

extension PersonalTrackingStore {
    func history(_ request: HistoryRequest = .init()) async throws -> HistoryWindow {
        let now = clock, zone = timeZone
        return try await database.read { db in
            let page = try HistoryQuery.fetch(db, request, now(), zone())
            guard page.scope.generation.isMultiple(of: 2) else { throw PersistenceError.restoreActive }
            return page
        }
    }

    func observeHistory(_ request: HistoryRequest) -> RefreshableObservation<HistoryWindow> {
        let now = clock, zone = timeZone
        return database.observeRefreshable(refreshHub: refreshHub, shouldEmit: { value, previous in
            let current = zone()
            guard value.scope.generation.isMultiple(of: 2), value.scope.zone == current.identifier,
                  value.scope.today == now().civilDate(in: current) else { return false }
            guard let previous else { return true }
            return (value.scope.generation, value.scope.revision) >= (previous.scope.generation, previous.scope.revision)
                && value != previous
        }) { db in
            try HistoryQuery.fetch(db, request, now(), zone())
        }
    }
}

enum HistoryQuery {
    // Only the offset lookup needs whole seconds. Never reconstruct authoritative instants from Date.
    static func dayFunction() -> DatabaseFunction {
        DatabaseFunction("history_day", argumentCount: 2, pure: true) { args in
            guard let seconds = Int64.fromDatabaseValue(args[0]),
                  let name = String.fromDatabaseValue(args[1]), let zone = TimeZone(identifier: name),
                  let instant = PortableInstant(epochSeconds: seconds, nanoseconds: 0),
                  let day = instant.civilDate(in: zone) else { throw PersistenceError.invalidRecord }
            return day.epochDay
        }
    }

    static func fetch(_ db: Database, _ input: HistoryRequest, _ now: PortableInstant,
                      _ timeZone: TimeZone) throws -> HistoryWindow {
        let coordinates = try PersonalTrackingStore.fetchCoordinationCoordinates(db)
        let zone = timeZone.identifier
        guard let frozen = TimeZone(identifier: zone) else { throw PersistenceError.invalidRecord }
        let today = try PersonalTrackingStore.resolveToday(now, timeZone: frozen)
        let scope = HistoryScope(generation: coordinates.generation, revision: coordinates.revision,
                                 zone: zone, today: today, filter: input.filter)
        var request = input
        if input.scope != scope {
            request = HistoryRequest(filter: input.filter)
            // Within one generation a portable key may still locate the viewport.
            // Revalidate membership below. Never reuse child boundaries on changed facts.
            if let old = input.scope, old.generation == scope.generation, old.filter == scope.filter,
               let pivot = input.pivot {
                request.pivot = pivot
                request.before = input.before
                request.after = input.after
            }
        }
        let pivot = request.pivot
        let sql = """
            WITH facts AS (
              SELECT media_id, coalesce(watched_day, history_day(watched_s,:zone)) AS d
              FROM movie_viewing WHERE :movies
              UNION ALL
              SELECT s.media_id, history_day(v.watched_s,:zone)
              FROM episode_viewing v JOIN episodes e ON e.id=v.episode_id JOIN seasons s ON s.id=e.season_id
              WHERE :series
            ), grouped AS (
              SELECT media_id,d,count(*) AS n FROM facts WHERE d<=:today GROUP BY d,media_id
            ), parents AS (
              SELECT g.*,m.kind,(SELECT min(CAST(external_id AS TEXT)) FROM media_aliases
                WHERE media_id=g.media_id) AS primary_ext
              FROM grouped g JOIN media m ON m.id=g.media_id
            ), ranked AS (
              SELECT *,row_number() OVER (ORDER BY d,kind,primary_ext) AS ordinal,
                count(*) OVER () AS total,sum(n) OVER () AS fact_count FROM parents
            ), older AS (
              SELECT * FROM ranked WHERE (d,kind,primary_ext)<(:day,:kind,:ext)
              ORDER BY d DESC,kind DESC,primary_ext DESC LIMIT :before
            ), newer AS (
              SELECT * FROM ranked WHERE (d,kind,primary_ext)>=(:day,:kind,:ext)
              ORDER BY d,kind,primary_ext LIMIT :after
            ), page AS (SELECT * FROM older UNION ALL SELECT * FROM newer)
            SELECT p.*,m.title,m.poster_url,v.watched_s,v.watched_ns,v.watched_day,
                   c.completed_s,c.completed_ns,c.watched_day AS completion_day
            FROM page p JOIN media m ON m.id=p.media_id
            LEFT JOIN movie_viewing v ON v.media_id=p.media_id
            LEFT JOIN series_completion c ON c.media_id=p.media_id ORDER BY ordinal
            """
        let rows = try Row.fetchAll(db, sql: sql, arguments: [
            "movies": input.filter != .series, "series": input.filter != .movies, "zone": zone,
            "today": today.epochDay, "day": pivot?.day.epochDay ?? Int64.max,
            "kind": pivot?.media.kind == .movie ? "MOVIE" : "SERIES",
            "ext": pivot?.media.identifier.canonical.string ?? "",
            "before": request.before, "after": request.after
        ])
        var entries = try rows.map { row -> HistoryEntry in
            guard let day = row.civilDate("d") else { throw PersistenceError.invalidRecord }
            let key = HistoryKey(day: day, media: try PersonalTrackingStore.decodePrimaryReference(row))
            return HistoryEntry(id: key, title: try row.requiredText("title").string,
                poster: try row.exactText("poster_url"),
                movieWatch: try row.optionalInstant(seconds: "watched_s", nanos: "watched_ns"),
                manualDay: row.civilDate("watched_day"),
                completion: try row.optionalInstant(seconds: "completed_s", nanos: "completed_ns"),
                completionDay: row.civilDate("completion_day"), count: row["n"])
        }
        if let pivot, !entries.contains(where: { $0.id == pivot }) {
            return try fetch(db, HistoryRequest(filter: input.filter), now, frozen)
        }
        let total: Int = rows.first?["total"] ?? 0
        let first: Int = rows.first?["ordinal"] ?? 0
        let last: Int = rows.last?["ordinal"] ?? 0
        let cursors = request.children.filter { key, _ in entries.contains { $0.id == key } }
        try fetchChildren(db, rows, &entries, cursors, zone)
        return HistoryWindow(scope: scope, total: total, factCount: rows.first?["fact_count"] ?? 0,
            earlier: first > 1, later: last < total, entries: entries, cursors: cursors)
    }

    private static func fetchChildren(_ db: Database, _ rows: [Row], _ entries: inout [HistoryEntry],
                                      _ cursors: [HistoryKey: HistoryEpisode], _ zone: String) throws {
        var arguments = StatementArguments()
        var values: [String] = []
        for i in entries.indices where entries[i].id.media.kind == .tvSeries {
            let key = entries[i].id
            let cursor = cursors[key]
            let owner: Int64 = rows[i]["media_id"]
            values.append("(?,?,?,?,?,?)")
            arguments += [i, owner, key.day.epochDay, cursor?.season ?? -1, cursor?.number ?? 0,
                          cursor?.id.identifier.canonical.string ?? ""]
        }
        guard !values.isEmpty else { return }
        arguments += [zone]
        let hide = try PortableStore.preferences(db).hideEpisodeSpoilers
        let children = try Row.fetchAll(db, sql: """
            WITH wanted(idx,owner,d,sn,en,ext) AS (VALUES \(values.joined(separator: ","))),
            ranked AS (
              SELECT w.idx,s.position AS season,e.position AS number,e.id,v.watched_s,v.watched_ns,
                row_number() OVER (PARTITION BY w.idx ORDER BY s.position,e.position,e.external_id) AS rn
              FROM wanted w JOIN seasons s ON s.media_id=w.owner JOIN episodes e ON e.season_id=s.id
              JOIN episode_viewing v ON v.episode_id=e.id
              WHERE (s.position,e.position,CAST(e.external_id AS TEXT))>(w.sn,w.en,w.ext)
                AND v.watched_s >= (w.d-1)*86400 AND v.watched_s < (w.d+2)*86400
                AND history_day(v.watched_s,?)=w.d
            )
            SELECT r.*,e.external_id,e.title FROM ranked r JOIN episodes e ON e.id=r.id
            WHERE rn<=21 ORDER BY idx,rn
            """, arguments: arguments)
        for row in children {
            let i: Int = row["idx"]
            if entries[i].children.count == 20 { entries[i].more = true; continue }
            let reference = EpisodeReference(identifier: try PortableStore.tmdbIdentifier(row["external_id"]))
            let title = EpisodeSpoilerPolicy.visibleTitle(rawTitle: try row.requiredText("title"),
                                                         hideEpisodeSpoilers: hide, isWatched: true)
            entries[i].children.append(HistoryEpisode(id: reference, season: row["season"], number: row["number"],
                title: title, watched: try row.instant(seconds: "watched_s", nanos: "watched_ns")))
        }
    }
}
