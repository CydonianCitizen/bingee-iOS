import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupListsPhase2Tests {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: ConformanceHarnessSupport.fixture(name))
    }

    @Test func contractFixtureRoundTripsThroughStore() async throws {
        let input = try fixture("valid-lists-v4.json")
        let canonical = try fixture("canonical-lists-v4.json")
        #expect(input.count == 1838)
        #expect(canonical.count == 1318)
        let document = try BackupV4Decoder.decode(data: input)
        #expect(document.contentsSummary == .init(titles: 4, library: 2, listOnly: 2, lists: 3, items: 5,
            episodes: 2, favorites: 1, ratings: 1, movieWatches: 1, completions: 1, abandoned: 1))
        #expect(try BackupV4Encoder.encodeToData(document) == canonical)
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        try await db.write { try $0.execute(sql: "UPDATE portable_preferences SET language='ITALIAN', theme='DARK'") }
        let preferences = try await db.read(PortableStore.preferences)
        let restore = BackupRestoreService(database: db)
        let plan = try await restore.prepareImport(data: input)
        #expect(plan.preview.incoming == document.contentsSummary)
        #expect(plan.preview.current?.titles == 0)
        let outcome = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)
        #expect(try await db.read(PortableStore.preferences) == preferences)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await BackupExportService(database: db, clock: { document.exportedAt }).exportV4(to: url)
        #expect(try Data(contentsOf: url) == canonical)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media") } == 4)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM library_membership") } == 2)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events WHERE event_type='MOVIE_RELEASE'") } == 1)
        #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media WHERE release_year IS NOT NULL AND release_day IS NULL") } == 2)
    }

    @Test func restoredListAloneDoesNotOfferMetadataRefresh() async throws {
        let f = try MetadataRefreshM43Tests.Fixture { _, _ in
            Issue.record("Unexpected TMDB request")
            return (500, "{}")
        }
        let restore = BackupRestoreService(database: f.store.database)
        var document = BackupV4Document(exportedAt: HomeFixture.now, movies: [.init(tmdbId: 1, title: "Synthetic")],
            series: [], lists: [.init(id: "00000000-0000-4000-8000-000000000001", name: "Synthetic",
                                     items: [.init(kind: .movie, tmdbId: 1)])])
        let plan = try await restore.prepareImport(data: BackupV4Encoder.encodeToData(document))
        let outcome = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let summary = try #require(outcome.commitSummary)
        #expect(!summary.contents.hasRefreshableTitles)
        #expect(await f.refresh.refreshCalendar().outcome == .empty)
        #expect(f.calls.withLock { $0.isEmpty })
        document.movies[0].favorite = true
        #expect(document.contentsSummary.hasRefreshableTitles)
        document.movies[0].favorite = false
        document.movies[0].addedAt = HomeFixture.now
        #expect(document.contentsSummary.hasRefreshableTitles)
    }

    @Test func arbitraryOrderAliasesAndUnknownFields() throws {
        var root = try #require(JSONSerialization.jsonObject(with: fixture("valid-lists-v4.json")) as? [String: Any])
        var lists = try #require(root["lists"] as? [[String: Any]])
        var items = try #require(lists[0]["items"] as? [[String: Any]])
        items[3]["tmdbId"] = 7
        items[3]["extra"] = ["nested": [true, false]]
        lists[0]["items"] = items
        lists[0]["extra"] = NSNull()
        root["lists"] = lists
        root["preferences"] = ["theme": "ignored"]
        // Sorted root keys put lists before both catalogs.
        let input = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        let doc = try BackupV4Decoder.decode(data: input)
        #expect(try BackupV4Encoder.encodeToData(doc) == fixture("canonical-lists-v4.json"))
    }

    @Test func invalidGraphsNeverChangeDatabase() async throws {
        let original = try #require(JSONSerialization.jsonObject(with: fixture("valid-lists-v4.json")) as? [String: Any])
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let service = BackupRestoreService(database: db)
        let valid = try await service.prepareImport(data: fixture("valid-lists-v4.json"))
        _ = try await service.applyRestore(plan: valid, confirmation: .confirmReplaceAllPortableData(for: valid))
        let before = try await db.coordinationState()
        let summary = try await db.read(BackupContentsSummary.fetch)
        var variants = [[String: Any]]()
        var lists = try #require(original["lists"] as? [[String: Any]])
        var items = try #require(lists[0]["items"] as? [[String: Any]])
        var root = original
        items.append(["type": "MOVIE", "tmdbId": 7])
        lists[0]["items"] = items
        root["lists"] = lists
        variants.append(root)
        lists = try #require(original["lists"] as? [[String: Any]])
        lists[1]["id"] = lists[0]["id"]
        root = original; root["lists"] = lists; variants.append(root)
        lists = try #require(original["lists"] as? [[String: Any]])
        lists[0]["items"] = [["type": "MOVIE", "tmdbId": 999999]]
        root = original; root["lists"] = lists; variants.append(root)
        var movies = try #require(original["movies"] as? [[String: Any]])
        movies[0]["year"] = 2024
        root = original; root["movies"] = movies; variants.append(root)
        movies[0].removeValue(forKey: "year")
        movies[0]["releaseDate"] = "2023-02-29"
        root = original; root["movies"] = movies; variants.append(root)
        var series = try #require(original["series"] as? [[String: Any]])
        series[0].removeValue(forKey: "addedAt")
        root = original; root["series"] = series; variants.append(root)
        for variant in variants {
            let bytes = try JSONSerialization.data(withJSONObject: variant)
            do {
                _ = try await service.prepareImport(data: bytes)
                Issue.record("Invalid graph accepted")
            } catch BackupRestoreFailure.inputRejected { }
        }
        let duplicate = Data(#"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-01-01T00:00:00Z","movies":[],"series":[],"lists":[],"\u006cists":[]}"#.utf8)
        do {
            _ = try await service.prepareImport(data: duplicate)
            Issue.record("Duplicate escaped key accepted")
        } catch BackupRestoreFailure.inputRejected { }
        #expect(try await db.coordinationState().revision == before.revision)
        #expect(try await db.coordinationState().generation == before.generation)
        #expect(try await db.read(BackupContentsSummary.fetch) == summary)
    }

    @Test func absentListsClearOnlyOnConfirmation() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let service = BackupRestoreService(database: db)
        let first = try await service.prepareImport(data: fixture("valid-lists-v4.json"))
        _ = try await service.applyRestore(plan: first, confirmation: .confirmReplaceAllPortableData(for: first))
        var root = try #require(JSONSerialization.jsonObject(with: fixture("valid-lists-v4.json")) as? [String: Any])
        root.removeValue(forKey: "lists")
        root["movies"] = Array(try #require(root["movies"] as? [[String: Any]]).prefix(1))
        root["series"] = Array(try #require(root["series"] as? [[String: Any]]).prefix(1))
        let plan = try await service.prepareImport(data: JSONSerialization.data(withJSONObject: root))
        #expect(plan.preview.current?.lists == 3)
        #expect(plan.preview.incoming?.lists == 0)
        try await service.cancelImport(plan)
        #expect(try await db.read(BackupContentsSummary.fetch).lists == 3)
        let confirmed = try await service.prepareImport(data: JSONSerialization.data(withJSONObject: root))
        _ = try await service.applyRestore(plan: confirmed, confirmation: .confirmReplaceAllPortableData(for: confirmed))
        #expect(try await db.read(BackupContentsSummary.fetch).lists == 0)
    }

    @Test func oversizedExportDoesNotPublish() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let service = BackupRestoreService(database: db)
        let plan = try await service.prepareImport(data: fixture("valid-lists-v4.json"))
        _ = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let sentinel = Data("existing".utf8)
        try sentinel.write(to: url)
        do {
            _ = try await BackupExportService(database: db, maxBytes: 128).exportV4(to: url)
            Issue.record("Oversized export published")
        } catch BackupV4OperationalError.limitExceeded(let reason) {
            #expect(reason.contains("bytes"))
        }
        #expect(try Data(contentsOf: url) == sentinel)
    }
    @Test func limitsRejectBeforeBuildingAnUnboundedGraph() throws {
        let header = #"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-01-01T00:00:00Z","movies":[],"series":[],"lists":["#
        let list = #"{"id":"00000000-0000-4000-8000-000000000001","name":"List","items":[]}"#
        let tooManyLists = header + Array(repeating: list, count: 1001).joined(separator: ",") + "]}"
        #expect(throws: BackupV4Error.limitExceeded("lists")) {
            try BackupV4Decoder.decode(data: Data(tooManyLists.utf8))
        }
        let titleHeader = #"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-01-01T00:00:00Z","movies":["#
        let titles = (1...50_001).map { #"{"tmdbId":\#($0),"title":"T","favorite":true}"# }.joined(separator: ",")
        let tooManyTitles = titleHeader + titles + #"],"series":[]}"#
        #expect(throws: BackupV4Error.limitExceeded("titles")) {
            try BackupV4Decoder.decode(data: Data(tooManyTitles.utf8))
        }
        let aliases = (2...50_002).map(String.init).joined(separator: ",")
        let tooManyAliases = titleHeader + #"{"tmdbId":1,"title":"T","tmdbAliases":["# + aliases + #"]}],"series":[]}"#
        #expect(throws: BackupV4Error.limitExceeded("aliases > 50000")) {
            try BackupV4Decoder.decode(data: Data(tooManyAliases.utf8))
        }
        let item = #"{"type":"MOVIE","tmdbId":1}"#
        let entries = Array(repeating: item, count: 50_000).joined(separator: ",")
        let listPrefix = #"{"id":"00000000-0000-4000-8000-000000000001","name":"List","items":["#
        let tooManyItems = header + listPrefix + entries + "]}," + listPrefix + entries + "]}," + listPrefix + item + "]}]}"
        #expect(throws: BackupV4Error.limitExceeded("list items")) {
            try BackupV4Decoder.decode(data: Data(tooManyItems.utf8))
        }
    }

    private enum Injected: Error { case failure }

    @Test func listReplacementRollsBackOnFailure() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let input = try fixture("valid-lists-v4.json")
        let service = BackupRestoreService(database: db)
        let first = try await service.prepareImport(data: input)
        _ = try await service.applyRestore(plan: first, confirmation: .confirmReplaceAllPortableData(for: first))
        let before = try await db.read(BackupContentsSummary.fetch)
        let faulty = BackupRestoreService(database: db, faultInjector: RestoreFaultInjector { stage, _ in
            if stage == .duringPersonalFactInsertion { throw Injected.failure }
        })
        let plan = try await faulty.prepareImport(data: Data(#"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-01-01T00:00:00Z","movies":[],"series":[]}"#.utf8))
        do {
            _ = try await faulty.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            Issue.record("Injected failure committed")
        } catch BackupRestoreFailure.transactionRolledBack { }
        #expect(try await db.read(BackupContentsSummary.fetch) == before)
    }

}
