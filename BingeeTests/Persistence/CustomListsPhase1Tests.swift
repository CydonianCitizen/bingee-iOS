import Foundation
import GRDB
import Testing
@testable import Bingee

struct CustomListsPhase1Tests {
    private func metadata(_ id: String, kind: MediaKind = .movie, day: CivilDate? = nil,
                          year: Int? = nil) throws -> MediaItem.PortableMetadata {
        let identifier = try #require(ExternalIdentifier(provider: .tmdb, literal: id))
        let reference = MediaReference(kind: kind, identifier: identifier)
        let aliases = try #require(MediaAliases([reference], primary: reference))
        return try #require(MediaItem.PortableMetadata(aliases: aliases, title: ExactText("Synthetic " + id),
                                                       releaseDate: day, releaseYear: year))
    }

    @Test func namesAndIDs() {
        #expect(CustomListName("   ") == nil)
        #expect(CustomListName("a\nb") == nil)
        #expect(CustomListName(String(repeating: "🎬", count: 60)) != nil)
        #expect(CustomListName(String(repeating: "🎬", count: 61)) == nil)
        #expect(CustomListID("bbbbbbbb-1111-4000-8000-000000000001") != nil)
        #expect(CustomListID("BBBBBBBB-1111-4000-8000-000000000001") == nil)
        #expect(CustomListID("bbbbbbbb-1111-1000-8000-000000000001") == nil)
    }

    @Test func orderedListsFencesAndIndependentRetention() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let name = try #require(CustomListName("Weekend"))
        let a = try await store.createList(name: name, expecting: store.customLists().fence)
        let stale = try await store.customLists().fence
        let b = try await store.createList(name: name, expecting: stale)
        await #expect(throws: PersistenceError.staleRevision) {
            try await store.renameList(a, name: name, expecting: stale)
        }
        let one = try metadata("42")
        let two = try metadata("81")
        try await store.addListItem(a, metadata: one, expecting: store.customLists().fence)
        try await store.addListItem(a, metadata: two, at: 0, expecting: store.customLists().fence)
        await #expect(throws: CustomListError.alreadyPresent) {
            try await store.addListItem(a, metadata: one, expecting: store.customLists().fence)
        }
        try await store.addListItem(b, metadata: one, expecting: store.customLists().fence)
        try await store.moveList(b, to: 0, expecting: store.customLists().fence)
        let snapshot = try await store.customLists()
        #expect(snapshot.lists.map(\.id) == [b, a])
        #expect(snapshot.lists[1].items == [two.aliases.primary, one.aliases.primary])
        let resolved = try await db.read { try PortableStore.resolveMedia($0, reference: one.aliases.primary) }
        let local = try #require(resolved)
        try await store.moveListItem(a, media: local, to: 0, expecting: snapshot.fence)
        _ = try await store.addToLibrary(reference: one.aliases.primary)
        try await store.deleteList(b, expecting: store.customLists().fence)
        try await store.removeListItem(a, media: local, expecting: store.customLists().fence)
        #expect(try await store.membership(for: one.aliases.primary) != nil)
        try await store.removeFromLibrary(reference: one.aliases.primary)
        #expect(try await db.read { try PortableStore.resolveMedia($0, reference: two.aliases.primary) } != nil)
        try await store.deleteList(a, expecting: store.customLists().fence)
        #expect(try await store.customLists().lists.isEmpty)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media") } == 0)
    }

    @Test func appendAtLimitDoesNotRewritePositions() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let id = try await store.createList(name: #require(CustomListName("Synthetic")),
                                            expecting: store.customLists().fence)
        try await db.write { db in
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<49999)
                INSERT INTO media(id,kind,title) SELECT i,'MOVIE',X'41' FROM n;
                INSERT INTO media_aliases(source,kind,external_id,media_id,is_alias)
                    SELECT 'TMDB',kind,id,id,0 FROM media;
                INSERT INTO custom_list_items SELECT ?,id,id-1 FROM media;
                CREATE TRIGGER reject_reorder BEFORE UPDATE OF position ON custom_list_items
                    BEGIN SELECT RAISE(ABORT,'Unexpected reorder'); END;
                """, arguments: [id.rawValue])
        }
        let last = try metadata("50000")
        try await store.addListItem(id, metadata: last, expecting: db.captureFence(checkRevision: true))
        #expect(try await db.read {
            try Int.fetchOne($0, sql: "SELECT position FROM custom_list_items WHERE media_id=50000")
        } == 49_999)
        let overflow = try metadata("50001")
        await #expect(throws: CustomListError.limitExceeded) {
            try await store.addListItem(id, metadata: overflow, expecting: db.captureFence(checkRevision: true))
        }
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media") } == 50_000)
    }

    @Test func positionGapIsRejected() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let id = try await store.createList(name: #require(CustomListName("Synthetic")),
                                            expecting: store.customLists().fence)
        try await store.addListItem(id, metadata: metadata("42"), at: 0, expecting: store.customLists().fence)
        await #expect(throws: PersistenceError.invalidRecord) {
            try await db.write { db in
                try db.execute(sql: "UPDATE custom_list_items SET position=1")
                try PortableSchema.validateLists(db)
            }
        }
    }

    @Test func precisionDoesNotInventOrEraseDays() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let year = try metadata("42", year: 1998)
        let day = try #require(CivilDate(iso8601: "2024-02-29"))
        let full = try metadata("42", day: day)
        let added = try await store.addToLibrary(metadata: year)
        #expect(try await db.read { try PortableStore.media($0, id: added.localID)?.releaseYear } == 1998)
        #expect(try await db.read { try PortableStore.media($0, id: added.localID)?.releaseDate } == nil)
        _ = try await store.addToLibrary(metadata: full)
        _ = try await store.addToLibrary(metadata: year)
        let result = try await db.read { try PortableStore.media($0, id: added.localID) }
        #expect(result?.releaseDate == day)
        #expect(result?.releaseYear == nil)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT event_day FROM release_events WHERE media_id=?", arguments: [added.localID.value]) } == Int(day.epochDay))
    }
    @Test func baselineMigrationIsAtomicAndReopens() async throws {
        try await withDatabaseLocation { url in
            let queue = try DatabaseQueue(path: url.path)
            var migrator = DatabaseMigrator()
            migrator.registerMigration(PortableSchema.migration) { db in
                try db.execute(sql: PortableSchema.sql)
            }
            try migrator.migrate(queue)
            try await queue.write { db in
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title,release_day) VALUES (10,'MOVIE',X'41',19782);
                    INSERT INTO media_aliases VALUES ('TMDB','MOVIE',42,10,0);
                    INSERT INTO library_membership VALUES (10,100,123);
                    CREATE TABLE custom_lists (collision INTEGER);
                    """)
            }
            try queue.close()
            #expect(throws: DatabaseError.self) { try AppDatabase.makeDatabase(at: url) }
            let check = try DatabaseQueue(path: url.path)
            try await check.write { db in
                #expect(try !db.columns(in: "media").contains { $0.name == "release_year" })
                #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations") == ["v1_baseline"])
                try db.execute(sql: "DROP TABLE custom_lists")
            }
            try check.close()
            for _ in 0..<2 {
                let database = try AppDatabase.makeDatabase(at: url)
                let values = try await database.read { db in
                    #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                    #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
                    #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM custom_lists") == 0)
                    #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM library_membership WHERE media_id=10") == 1)
                    #expect(try Int.fetchOne(db, sql: "SELECT release_year FROM media WHERE id=10") == nil)
                    return try Int64.fetchOne(db, sql: "SELECT release_day FROM media WHERE id=10")
                }
                #expect(values == 19782)
                try database.close()
            }
        }
    }

    @Test func futureAndPartialRegistriesAreRejected() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            try database.close()
            let queue = try DatabaseQueue(path: url.path)
            try await queue.write { db in
                try db.execute(sql: "INSERT INTO grdb_migrations VALUES ('future')")
            }
            try queue.close()
            do {
                let unexpected = try AppDatabase.makeDatabase(at: url)
                try unexpected.close()
                Issue.record("Incompatible database was accepted")
            } catch let error as Bingee.PersistenceError {
                guard case .incompatibleDatabaseSchema = error else { throw error }
            }
            let check = try DatabaseQueue(path: url.path)
            try await check.write { db in
                try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier IN ('future','v1_baseline')")
            }
            try check.close()
            do {
                let unexpected = try AppDatabase.makeDatabase(at: url)
                try unexpected.close()
                Issue.record("Incompatible database was accepted")
            } catch let error as Bingee.PersistenceError {
                guard case .incompatibleDatabaseSchema = error else { throw error }
            }
        }
    }

}
