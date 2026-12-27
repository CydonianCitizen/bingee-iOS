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
}

struct ListContents: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let position: Int
        let id: MediaLocalID
        let reference: MediaReference
        let title: ExactText
        let year: Int32?
    }

    let name: CustomListName
    let items: [Item]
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
    func observeLists(for reference: MediaReference? = nil) -> AsyncValueObservation<FencedValue<[ListSummary]>> {
        database.observeDistinct { db in
            let media = try reference.flatMap { try PortableStore.resolveMedia(db, reference: $0) }
            return try FencedValue(Self.listSummaries(db, media: media), in: db)
        }
    }

    /// One ordered query for both the manual list page and the recent dashboard shelf.
    /// Keep a slot for missing artwork so later titles never displace the first four.
    static func listSummaries(
        _ db: Database, media: MediaLocalID? = nil, recentLimit: Int? = nil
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
        return lists
    }

    func observeList(_ id: CustomListID) -> AsyncValueObservation<FencedValue<ListContents?>> {
        database.observeDistinct { db in
            guard let list = try Row.fetchOne(db, sql: "SELECT name FROM custom_lists WHERE id = ?",
                                              arguments: [id.rawValue]) else {
                return try FencedValue(nil, in: db)
            }
            guard let name = try CustomListName(list.requiredText("name").string) else {
                throw PersistenceError.invalidRecord
            }
            let items = try Row.fetchAll(db, sql: """
                SELECT i.position, m.id, m.kind, m.title, m.release_day, m.release_year, a.external_id
                FROM custom_list_items i JOIN media m ON m.id = i.media_id
                JOIN media_aliases a ON a.media_id = m.id AND a.is_alias = 0
                WHERE i.list_id = ? ORDER BY i.position
                """, arguments: [id.rawValue]).map { row in
                    guard let kind = MediaKind(portableName: row["kind"]) else { throw PersistenceError.invalidRecord }
                    let ref = MediaReference(kind: kind, identifier: try PortableStore.tmdbIdentifier(row["external_id"]))
                    return ListContents.Item(position: row["position"], id: MediaLocalID(row["id"]), reference: ref,
                                             title: try row.requiredText("title"),
                                             year: row.civilDate("release_day")?.year ?? row["release_year"])
                }
            return try FencedValue(ListContents(name: name, items: items), in: db)
        }
    }
}
