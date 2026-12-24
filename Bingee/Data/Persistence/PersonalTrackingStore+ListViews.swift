import GRDB

struct ListSummary: Identifiable, Equatable, Sendable {
    let id: CustomListID
    let name: CustomListName
    let count: Int
    let member: MediaLocalID?
    let titleStored: Bool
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
    /// Count without loading every title. Resolve aliases before showing the picker.
    func observeLists(for reference: MediaReference? = nil) -> AsyncValueObservation<FencedValue<[ListSummary]>> {
        database.observeDistinct { db in
            let media = try reference.flatMap { try PortableStore.resolveMedia(db, reference: $0) }
            let rows = try Row.fetchAll(db, sql: """
                SELECT l.id, l.name, m.media_id,
                       (SELECT COUNT(*) FROM custom_list_items WHERE list_id = l.id) AS item_count
                FROM custom_lists l LEFT JOIN custom_list_items m ON m.list_id = l.id AND m.media_id = ?
                ORDER BY l.position
                """, arguments: [media?.value])
            let lists = try rows.map { row in
                guard let id = CustomListID(row["id"]),
                      let name = try CustomListName(row.requiredText("name").string)
                else { throw PersistenceError.invalidRecord }
                let member: Int64? = row["media_id"]
                return ListSummary(id: id, name: name, count: row["item_count"], member: member.map(MediaLocalID.init),
                                   titleStored: media != nil)
            }
            return try FencedValue(lists, in: db)
        }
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
