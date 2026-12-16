import Foundation
import GRDB

struct RatedTitle: Equatable, Sendable, Identifiable {
    let id: MediaReference
    let title: String
    let poster: ExactText?
    let rating: Int
}

struct RatingInsights: Equatable, Sendable {
    let titles: [RatedTitle]
    let counts: [Int]
    let average: Double?

    init(_ titles: [RatedTitle]) {
        self.titles = titles
        var buckets = Array(repeating: 0, count: 10)
        var sum = 0
        for title in titles {
            buckets[title.rating - 1] += 1
            sum += title.rating
        }
        counts = buckets
        average = titles.isEmpty ? nil : Double(sum) / Double(titles.count)
    }

    var relative: [Double] { normalized(counts) }
    func shelf(_ rating: Int) -> [RatedTitle] { titles.filter { $0.rating == rating } }
    func formattedAverage(_ locale: Locale) -> String? {
        average?.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }
}

private func normalized(_ counts: [Int]) -> [Double] {
    let peak = Double(max(1, counts.max() ?? 0))
    return counts.map { Double($0) / peak }
}

enum TasteScope: Hashable, Sendable { case all, movies, series }

struct RankedGenre: Identifiable, Equatable, Sendable {
    let id: GenreIdentity
    let name: String
    var count: Int
}

struct TasteRanking: Equatable, Sendable {
    let genres: [RankedGenre]
    var preview: ArraySlice<RankedGenre> { genres.prefix(3) }
    func visible(expanded: Bool) -> ArraySlice<RankedGenre> { genres.prefix(expanded ? genres.count : 4) }
    var radar: [Double] {
        genres.count < 3 ? [] : normalized(genres.prefix(6).map(\.count))
    }

    init(_ counts: [GenreIdentity: RankedGenre] = [:]) {
        genres = counts.values.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return ($0.id.provider.rawValue, $0.id.id) < ($1.id.provider.rawValue, $1.id.id)
        }
    }
}

extension PersonalTrackingStore {
    // One row per owner, independent of membership, aliases, completion and abandonment.
    private static let watchedOwners = """
        WITH watched(media_id) AS (
          SELECT media_id FROM movie_viewing
          UNION
          SELECT s.media_id FROM episode_viewing v JOIN episodes e ON e.id=v.episode_id
          JOIN seasons s ON s.id=e.season_id WHERE s.position>0
        )
        """

    func allRatedStatistics() async throws -> RatingInsights {
        try await database.read { db in
            guard try Self.fetchCoordinationCoordinates(db).generation.isMultiple(of: 2)
            else { throw PersistenceError.restoreActive }
            return try Self.fetchRatings(db, watchedOnly: false)
        }
    }

    static func fetchRatings(_ db: Database, watchedOnly: Bool) throws -> RatingInsights {
        let cohort = watchedOnly ? "JOIN watched w ON w.media_id=r.media_id" : ""
        let rows = try Row.fetchCursor(db, sql: """
            \(watchedOnly ? watchedOwners : "")
            SELECT m.kind,m.title,m.poster_url,r.value,a.source,min(CAST(a.external_id AS TEXT)) AS primary_ext
            FROM ratings r JOIN media m ON m.id=r.media_id
            \(cohort)
            JOIN media_aliases a ON a.media_id=m.id
            GROUP BY m.id
            ORDER BY r.updated_s DESC NULLS LAST,r.updated_ns DESC NULLS LAST,a.source,primary_ext,m.kind
            """)
        var titles: [RatedTitle] = []
        while let row = try rows.next() {
            try Task.checkCancellation()
            titles.append(RatedTitle(id: try decodePrimaryReference(row),
                title: try row.requiredText("title").string, poster: try row.exactText("poster_url"),
                rating: row["value"]))
        }
        return RatingInsights(titles)
    }

    static func fetchTaste(_ db: Database) throws -> [TasteScope: TasteRanking] {
        let rows = try Row.fetchCursor(db, sql: """
            \(watchedOwners)
            SELECT m.kind,g.media_id,g.name,g.source,g.genre_id
            FROM watched w JOIN media m ON m.id=w.media_id JOIN media_genres g ON g.media_id=m.id
            WHERE g.source IS NOT NULL AND g.genre_id IS NOT NULL
            ORDER BY g.media_id,g.position
            """)
        var counts: [TasteScope: [GenreIdentity: RankedGenre]] = [:]
        var owner: Int64?
        var seen = Set<GenreIdentity>()
        while let row = try rows.next() {
            try Task.checkCancellation()
            let current: Int64 = row["media_id"]
            if current != owner { seen.removeAll(keepingCapacity: true); owner = current }
            let genre = try PortableStore.decodeGenre(name: row.requiredText("name"),
                sourceRaw: row["source"], genreID: row["genre_id"])
            guard let id = genre.identity, seen.insert(id).inserted else { continue }
            let scope: TasteScope = (row["kind"] as String) == "MOVIE" ? .movies : .series
            for key in [TasteScope.all, scope] {
                counts[key, default: [:]][id, default: RankedGenre(id: id, name: genre.name.string, count: 0)].count += 1
            }
        }
        return counts.mapValues(TasteRanking.init)
    }
}
