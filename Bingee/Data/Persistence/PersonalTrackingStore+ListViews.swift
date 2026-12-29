import Foundation
import GRDB

struct ListSummary: Identifiable, Equatable, Sendable {
    struct Poster: Equatable, Sendable {
        let kind: MediaKind
        let title: ExactText
        let url: ExactText?
    }

    let id: CustomListID
    let name: CustomListName
    let count: Int
    let member: MediaLocalID?
    let titleStored: Bool
    var cover: [Poster] = []
    /// nil only when the list is empty.
    var percent: Int?
}

struct ListContents: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let position: Int
        let id: MediaLocalID
        let reference: MediaReference
        let title: ExactText
        let posterURL: ExactText?
        let year: Int32?
        /// nil when the episodes of a series aren't known well enough.
        let progress: ProgressFraction?
    }

    let name: CustomListName
    let items: [Item]
    var percent: Int? { CollectionProjectionPolicy.completionPercent(of: items.map(\.progress)) }
}

extension PersonalTrackingStore {
    func listNameForEdit(_ id: CustomListID?, generation: Int64) async throws -> FencedValue<CustomListName?> {
        try await database.read { db in
            let state = try Self.fetchCoordinationCoordinates(db)
            guard state.generation == generation else { throw PersistenceError.staleGeneration }
            let name = try id.map { id in
                guard let row = try Row.fetchOne(db, sql: "SELECT name FROM custom_lists WHERE id=?", arguments: [id.rawValue])
                else { throw CustomListError.listNotFound }
                guard let name = try CustomListName(row.requiredText("name").string) else { throw PersistenceError.invalidRecord }
                return name
            }
            return FencedValue(value: name, generation: generation, revision: state.revision)
        }
    }

    /// Count without loading every title. Resolve aliases before showing the picker.
    func observeLists(for reference: MediaReference? = nil) -> RefreshableObservation<FencedValue<[ListSummary]>> {
        observeWithProgress { db, today in
            let media = try reference.flatMap { try PortableStore.resolveMedia(db, reference: $0) }
            return try Self.listSummaries(db, media: media, today: today)
        }
    }

    /// Progress depends on the current day as well as on the stored rows.
    private func observeWithProgress<Value: Equatable & Sendable>(
        _ fetch: @escaping @Sendable (Database, CivilDate) throws -> Value
    ) -> RefreshableObservation<FencedValue<Value>> {
        let now = clock, zone = timeZone
        return database.observeRefreshable(
            refreshHub: refreshHub,
            shouldEmit: { Self.shouldEmit($0, after: $1) { ($0.generation, $0.revision) } }
        ) { db in
            try FencedValue(fetch(db, Self.resolveToday(now(), timeZone: zone())), in: db)
        }
    }

    /// Progress of every title in the given lists, with the same rules as the collection.
    private static func listProgress(
        _ db: Database, lists: [CustomListID], today: CivilDate
    ) throws -> [CustomListID: [MediaLocalID: ProgressFraction?]] {
        let ids = String(decoding: try JSONEncoder().encode(lists.map(\.rawValue)), as: UTF8.self)
        let seasons = try fetchSeasonSummariesByMedia(db, sql: """
            WITH candidate_series(media_id) AS (
                SELECT DISTINCT i.media_id FROM custom_list_items i JOIN media m ON m.id = i.media_id
                WHERE m.kind = 'SERIES' AND i.list_id IN (SELECT value FROM json_each(?))
            )
            \(ProjectionSQL.seasonSummaryRows)
            """, candidates: [ids], today: today)
        let rows = try Row.fetchCursor(db, sql: """
            SELECT i.list_id, i.media_id, m.kind = 'MOVIE' AS is_movie, v.media_id IS NOT NULL AS is_watched
            FROM custom_list_items i JOIN media m ON m.id = i.media_id
            LEFT JOIN movie_viewing v ON v.media_id = i.media_id
            WHERE i.list_id IN (SELECT value FROM json_each(?))
            """, arguments: [ids])
        var result: [CustomListID: [MediaLocalID: ProgressFraction?]] = [:]
        while let row = try rows.next() {
            try Task.checkCancellation()
            guard let list = CustomListID(row["list_id"]) else { throw PersistenceError.invalidRecord }
            let media: Int64 = row["media_id"]
            let progress: ProgressFraction?
            if row["is_movie"] {
                progress = ProgressFraction(watched: row["is_watched"] ? 1 : 0, total: 1)
            } else {
                progress = CollectionProjectionPolicy.progressFraction(
                    kind: .tvSeries, movieViewing: nil,
                    seriesProgress: SeriesProgressPolicy.evaluateSeries(
                        seasonSummaries: seasons[media] ?? [], isInLibrary: false,
                        isAbandoned: false, historicalCompletion: nil
                    )
                )
            }
            result[list, default: [:]].updateValue(progress, forKey: MediaLocalID(media))
        }
        return result
    }

    /// One ordered query for both the manual list page and the recent dashboard shelf.
    /// Keep a slot for missing artwork so later titles never displace the first four.
    static func listSummaries(
        _ db: Database, media: MediaLocalID? = nil, recentLimit: Int? = nil, today: CivilDate
    ) throws -> [ListSummary] {
        let rows = try Row.fetchCursor(db, sql: """
            WITH selected AS (
                SELECT id, name, position, CASE WHEN ? THEN updated_revision ELSE 0 END AS recency
                FROM custom_lists ORDER BY recency DESC, position LIMIT ?
            )
            SELECT l.id, l.name, member.media_id, i.position, m.kind, m.title, m.poster_url,
                   (SELECT COUNT(*) FROM custom_list_items WHERE list_id = l.id) AS item_count
            FROM selected l
            LEFT JOIN custom_list_items member ON member.list_id = l.id AND member.media_id = ?
            LEFT JOIN custom_list_items i ON i.list_id = l.id AND i.position < 4
            LEFT JOIN media m ON m.id = i.media_id
            ORDER BY l.recency DESC, l.position, i.position
            """, arguments: [recentLimit != nil, recentLimit ?? -1, media?.value])

        var lists: [ListSummary] = []
        while let row = try rows.next() {
            try Task.checkCancellation()
            let position: Int? = row["position"]
            if position == nil || position == 0 {
                guard let id = CustomListID(row["id"]),
                      let name = try CustomListName(row.requiredText("name").string)
                else { throw PersistenceError.invalidRecord }
                let member: Int64? = row["media_id"]
                lists.append(ListSummary(id: id, name: name, count: row["item_count"],
                                         member: member.map(MediaLocalID.init), titleStored: media != nil))
            }
            guard let position, position == 0 || (row["item_count"] as Int) >= 4 else { continue }
            guard let kind = MediaKind(portableName: row["kind"]), !lists.isEmpty else {
                throw PersistenceError.invalidRecord
            }
            lists[lists.count - 1].cover.append(.init(
                kind: kind, title: try row.requiredText("title"), url: try row.exactText("poster_url")
            ))
        }
        let progress = try listProgress(db, lists: lists.map(\.id), today: today)
        for index in lists.indices {
            lists[index].percent = progress[lists[index].id]
                .flatMap { CollectionProjectionPolicy.completionPercent(of: Array($0.values)) }
        }
        return lists
    }

    func observeList(_ id: CustomListID) -> RefreshableObservation<FencedValue<ListContents?>> {
        observeWithProgress { db, today in
            guard let list = try Row.fetchOne(db, sql: "SELECT name FROM custom_lists WHERE id = ?",
                                              arguments: [id.rawValue]) else { return nil }
            guard let name = try CustomListName(list.requiredText("name").string) else {
                throw PersistenceError.invalidRecord
            }
            let progress = try Self.listProgress(db, lists: [id], today: today)[id] ?? [:]
            let items = try Row.fetchAll(db, sql: """
                SELECT i.position, m.id, m.kind, m.title, m.poster_url, m.release_day, m.release_year, a.external_id
                FROM custom_list_items i JOIN media m ON m.id = i.media_id
                JOIN media_aliases a ON a.media_id = m.id AND a.is_alias = 0
                WHERE i.list_id = ? ORDER BY i.position
                """, arguments: [id.rawValue]).map { row in
                    guard let kind = MediaKind(portableName: row["kind"]) else { throw PersistenceError.invalidRecord }
                    let ref = MediaReference(kind: kind, identifier: try PortableStore.tmdbIdentifier(row["external_id"]))
                    let media = MediaLocalID(row["id"])
                    return ListContents.Item(position: row["position"], id: media, reference: ref,
                                             title: try row.requiredText("title"),
                                             posterURL: try row.exactText("poster_url"),
                                             year: row.civilDate("release_day")?.year ?? row["release_year"],
                                             progress: progress[media] ?? nil)
                }
            return ListContents(name: name, items: items)
        }
    }
}
