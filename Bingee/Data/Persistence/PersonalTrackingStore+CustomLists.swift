import Foundation
import GRDB

/// Exact user-entered name, measured in UTF-16 units.
public struct CustomListName: Hashable, Sendable {
    public let text: ExactText

    public init?(_ string: String) {
        let text = ExactText(string)
        guard text.isPortableLabel, text.utf16Count <= 120,
              !string.unicodeScalars.contains(where: {
                  (0...31).contains($0.value) || (127...159).contains($0.value)
              }) else { return nil }
        self.text = text
    }
}

public struct CustomListID: Hashable, Sendable {
    public let rawValue: String

    public init?(_ value: String) {
        let bytes = Array(value.utf8)
        guard bytes.count == 36 else { return nil }
        for (index, byte) in bytes.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard byte == 45 else { return nil }
            } else {
                guard (48...57).contains(byte) || (97...102).contains(byte) else { return nil }
            }
        }
        guard bytes[14] == 52, [56, 57, 97, 98].contains(bytes[19]) else { return nil }
        rawValue = value
    }

    static func generate() -> Self {
        Self(UUID().uuidString.lowercased())!
    }
}

struct CustomListSnapshot: Equatable, Sendable {
    struct List: Equatable, Sendable {
        let id: CustomListID
        let name: CustomListName
        let items: [MediaReference]
    }
    let lists: [List]
    let fence: WriteFence
}

enum CustomListError: Error, Equatable {
    case revisionRequired
    case listNotFound
    case itemNotFound
    case invalidPosition
    case alreadyPresent
    case limitExceeded
}

extension PersonalTrackingStore {
    func customLists() async throws -> CustomListSnapshot {
        try await database.read { db in
            let state = try Self.fetchCoordinationCoordinates(db)
            let lists = try Row.fetchAll(db, sql: "SELECT id, name FROM custom_lists ORDER BY position").map { row in
                guard let id = CustomListID(row["id"]),
                      let name = String(data: row["name"], encoding: .utf8).flatMap(CustomListName.init)
                else { throw PersistenceError.invalidRecord }
                let items = try Row.fetchAll(db, sql: """
                    SELECT a.kind, a.external_id FROM custom_list_items i
                    JOIN media_aliases a ON a.media_id = i.media_id AND a.is_alias = 0
                    WHERE i.list_id = ? ORDER BY i.position
                    """, arguments: [id.rawValue]).map { item in
                        guard let kind = MediaKind(portableName: item["kind"]) else {
                            throw PersistenceError.invalidRecord
                        }
                        return MediaReference(kind: kind, identifier: try PortableStore.tmdbIdentifier(item["external_id"]))
                    }
                return CustomListSnapshot.List(id: id, name: name, items: items)
            }
            return CustomListSnapshot(lists: lists, fence: WriteFence(
                generation: state.generation, language: nil, revision: state.revision))
        }
    }

    private func editLists<Value: Sendable>(
        updating id: CustomListID? = nil,
        expecting fence: WriteFence,
        _ edit: @escaping @Sendable (Database) throws -> (Value, Bool)
    ) async throws -> Value {
        guard fence.revision != nil else { throw CustomListError.revisionRequired }
        return try await database.writeConditional(expecting: fence) { db in
            let result = try edit(db)
            if result.1 {
                // writeConditional commits this revision atomically with the list change.
                if let id {
                    try db.execute(sql: """
                        UPDATE custom_lists SET updated_revision =
                            (SELECT revision + 1 FROM restore_state WHERE singleton = 1)
                        WHERE id = ?
                        """, arguments: [id.rawValue])
                }
                try PortableSchema.validateLists(db)
            }
            return (result.0, result.1)
        }
    }

    func createList(name: CustomListName, expecting fence: WriteFence) async throws -> CustomListID {
        let id = CustomListID.generate()
        return try await editLists(updating: id, expecting: fence) { db in
            let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_lists") ?? 0
            guard count < 1000 else { throw CustomListError.limitExceeded }
            try db.execute(sql: "INSERT INTO custom_lists (id, name, position) VALUES (?, ?, ?)",
                           arguments: [id.rawValue, name.text.utf8Bytes, count])
            return (id, true)
        }
    }

    func renameList(_ id: CustomListID, name: CustomListName, expecting fence: WriteFence) async throws {
        try await editLists(updating: id, expecting: fence) { db in
            let ids = try Self.listIDs(db)
            guard ids.contains(id.rawValue) else { throw CustomListError.listNotFound }
            try db.execute(sql: "UPDATE custom_lists SET name = ? WHERE id = ? AND name <> ?",
                           arguments: [name.text.utf8Bytes, id.rawValue, name.text.utf8Bytes])
            return ((), db.changesCount != 0)
        }
    }

    func deleteList(_ id: CustomListID, expecting fence: WriteFence) async throws {
        try await editLists(expecting: fence) { db in
            var ids = try Self.listIDs(db)
            guard let index = ids.firstIndex(of: id.rawValue) else { throw CustomListError.listNotFound }
            ids.remove(at: index)
            try db.execute(sql: "DELETE FROM custom_lists WHERE id = ?", arguments: [id.rawValue])
            try Self.orderLists(db, ids)
            _ = try PortableStore.pruneDisposableCacheMedia(db)
            return ((), true)
        }
    }

    func moveList(_ id: CustomListID, to position: Int, expecting fence: WriteFence) async throws {
        try await editLists(expecting: fence) { db in
            var ids = try Self.listIDs(db)
            guard let index = ids.firstIndex(of: id.rawValue) else { throw CustomListError.listNotFound }
            guard ids.indices.contains(position) else { throw CustomListError.invalidPosition }
            guard index != position else { return ((), false) }
            ids.remove(at: index)
            ids.insert(id.rawValue, at: position)
            try Self.orderLists(db, ids)
            return ((), true)
        }
    }

    func addListItem(
        _ id: CustomListID, metadata: MediaItem.PortableMetadata, at position: Int? = nil,
        expecting fence: WriteFence
    ) async throws {
        let sanitized = try Self.sanitizeLocalMetadata(metadata)
        try await editLists(updating: id, expecting: fence) { db in
            let matches = try sanitized.aliases.references.compactMap { try PortableStore.resolveMedia(db, reference: $0) }
            let media: MediaLocalID
            if let first = matches.first {
                guard matches.allSatisfy({ $0 == first }) else { throw PersistenceError.invalidRecord }
                media = first
            } else {
                media = try Self.ensureMedia(db, metadata: sanitized).id
            }
            try Self.insertListItem(db, id: id, media: media, at: position)
            return ((), true)
        }
    }

    /// Adds an already stored title using its primary or a qualified alias.
    func addListItem(
        _ id: CustomListID, reference: MediaReference, at position: Int? = nil, expecting fence: WriteFence
    ) async throws {
        try await editLists(updating: id, expecting: fence) { db in
            guard let media = try PortableStore.resolveMedia(db, reference: reference) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            try Self.insertListItem(db, id: id, media: media, at: position)
            return ((), true)
        }
    }

    private static func insertListItem(_ db: Database, id: CustomListID, media: MediaLocalID, at position: Int?) throws {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT (SELECT count(*) FROM custom_list_items WHERE list_id=l.id) AS item_count,
                   EXISTS(SELECT 1 FROM custom_list_items WHERE list_id=l.id AND media_id=?) AS present
            FROM custom_lists l WHERE l.id=?
            """, arguments: [media.value, id.rawValue]) else { throw CustomListError.listNotFound }
        let count: Int = row["item_count"]
        let target = position ?? count
        guard (0...count).contains(target) else { throw CustomListError.invalidPosition }
        guard !(row["present"] as Bool) else { throw CustomListError.alreadyPresent }
        guard count < 50_000 else { throw CustomListError.limitExceeded }
        try movePosition(db, id, from: count, to: target, count: count + 1)
        try db.execute(sql: "INSERT INTO custom_list_items VALUES (?, ?, ?)",
                       arguments: [id.rawValue, media.value, target])
    }

    func removeListItem(_ id: CustomListID, media: MediaLocalID, expecting fence: WriteFence) async throws {
        try await editLists(updating: id, expecting: fence) { db in
            let item = try Self.itemPosition(db, id, media)
            try db.execute(sql: "DELETE FROM custom_list_items WHERE list_id = ? AND media_id = ?",
                           arguments: [id.rawValue, media.value])
            try Self.movePosition(db, id, from: item.position, to: item.count - 1, count: item.count)
            _ = try PortableStore.pruneDisposableCacheMedia(db)
            return ((), true)
        }
    }

    func moveListItem(_ id: CustomListID, media: MediaLocalID, to position: Int, expecting fence: WriteFence) async throws {
        try await editLists(updating: id, expecting: fence) { db in
            let item = try Self.itemPosition(db, id, media)
            guard (0..<item.count).contains(position) else { throw CustomListError.invalidPosition }
            guard item.position != position else { return ((), false) }
            try Self.movePosition(db, id, from: item.position, to: position, count: item.count)
            return ((), true)
        }
    }

    private static func listIDs(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT id FROM custom_lists ORDER BY position")
    }

    private static func itemPosition(
        _ db: Database, _ id: CustomListID, _ media: MediaLocalID
    ) throws -> (position: Int, count: Int) {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT (SELECT count(*) FROM custom_list_items WHERE list_id=l.id) AS item_count,
                   (SELECT position FROM custom_list_items WHERE list_id=l.id AND media_id=?) AS position
            FROM custom_lists l WHERE l.id=?
            """, arguments: [media.value, id.rawValue]) else { throw CustomListError.listNotFound }
        guard let position: Int = row["position"] else { throw CustomListError.itemNotFound }
        return (position, row["item_count"])
    }

    private static func orderLists(_ db: Database, _ ids: [String]) throws {
        let offset = (try Int.fetchOne(db, sql: "SELECT max(position) FROM custom_lists") ?? 0) + 1
        try db.execute(sql: "UPDATE custom_lists SET position = position + ?", arguments: [offset])
        for (position, id) in ids.enumerated() {
            try db.execute(sql: "UPDATE custom_lists SET position = ? WHERE id = ?", arguments: [position, id])
        }
    }

    /// Moves the item at `source`, or the gap of a removed or new one, to `target` in a list of `count` places.
    /// Only the rows between the two change. They first go past the end, so no two ever share a position.
    private static func movePosition(
        _ db: Database, _ id: CustomListID, from source: Int, to target: Int, count: Int
    ) throws {
        guard source != target else { return }
        try db.execute(sql: """
            UPDATE custom_list_items SET position = position + ? WHERE list_id = ? AND position BETWEEN ? AND ?
            """, arguments: [count, id.rawValue, min(source, target), max(source, target)])
        try db.execute(sql: """
            UPDATE custom_list_items SET position = CASE position WHEN ? THEN ? ELSE position - ? END
            WHERE list_id = ? AND position >= ?
            """, arguments: [source + count, target, source < target ? count + 1 : count - 1, id.rawValue, count])
    }
}
