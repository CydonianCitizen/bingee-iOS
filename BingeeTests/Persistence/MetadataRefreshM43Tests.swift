import Foundation
import GRDB
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct MetadataRefreshM43Tests {
    private let movie = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "500")!)
    private let series = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "500")!)
    private let first = SeasonNumber(1)!
    private let second = SeasonNumber(2)!
    private static let now = PortableInstant(iso8601: "2026-06-15T12:00:00.123456789Z")!
    private static let film = #"{"id":500,"title":"Glacier","status":"Released","release_date":"2025-01-02","runtime":112,"backdrop_path":"/bay.jpg"}"#

    final class Fixture: Sendable {
        let store: PersonalTrackingStore
        let refresh: MetadataRefreshCoordinator
        let credentials = SearchM41Tests.InMemoryCredentialRepository(token: "synthetic.test.token")
        let stub: TMDBProviderM41Tests.StubSession
        let calls = OSAllocatedUnfairLock(initialState: [String]())

        init(clock: @escaping @Sendable () -> PortableInstant = { MetadataRefreshM43Tests.now },
             database: AppDatabase? = nil, headers: [String: String]? = nil, _ response: @escaping @Sendable (String, Int) throws -> (Int, String)) throws {
            store = PersonalTrackingStore(database: try database ?? AppDatabase.makeDatabase(inMemory: true),
                                          clock: clock, timeZone: { TimeZone.gmt })
            stub = TMDBProviderM41Tests.StubSession { [calls] request in
                let url = request.url!
                let n = calls.withLock { paths in
                    paths.append(url.path)
                    return paths.filter { $0 == url.path }.count
                }
                let (code, json) = try response(url.path, n)
                return (HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!, Data(json.utf8))
            }
            refresh = MetadataRefreshCoordinator(store: store, client: TMDBClient(session: stub.session), credentials: credentials)
        }

        deinit { stub.close() }
    }

    @Test func exactFreshness() {
        let stamp = MetadataStamp(fetched: Self.now, language: .english)
        #expect(stamp.isFresh(at: PortableInstant(iso8601: "2026-06-16T12:00:00.123456788Z")!, language: .english))
        #expect(!stamp.isFresh(at: PortableInstant(iso8601: "2026-06-16T12:00:00.123456789Z")!, language: .english))
        #expect(!stamp.isFresh(at: PortableInstant(iso8601: "2026-06-15T12:00:00.123456788Z")!, language: .english))
        #expect(!stamp.isFresh(at: Self.now, language: .italian))
    }

    @Test func cacheFirstForceAndFailures() async throws {
        let f = try Fixture { _, n in
            switch n {
            case 1, 2: return (200, Self.film)
            case 3: return (401, "{}")
            case 4: return (429, "{}")
            case 5: return (200, "{")
            default: throw URLError(.notConnectedToInternet)
            }
        }
        try await f.refresh.refresh(movie)
        let snap = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
        #expect(!snap.isInLibrary && !snap.isFavorite && snap.productionStatus == "Released")
        #expect(snap.backdropURL != nil)
        #expect(try await f.store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events") } == 1)
        try await f.refresh.refresh(movie)
        #expect(f.calls.withLock { $0.count } == 1)
        try await f.refresh.refresh(movie, force: true)
        let cached = try await f.store.mediaDetailsSnapshot(for: movie)
        for error in [BingeeError.unauthorizedToken, .rateLimited, .invalidRemoteResponse, .networkUnavailable, .missingCredentials] {
            if error == .missingCredentials { try f.credentials.clearToken() }
            await #expect(throws: error) { try await f.refresh.refresh(movie, force: true) }
            #expect(try await f.store.mediaDetailsSnapshot(for: movie) == cached)
        }
        _ = try await f.store.addFavorite(reference: movie)
        #expect(try await f.store.favorite(for: movie) != nil)
    }

    @Test func persistenceFailureRollsBackTitleAndReleaseEvent() async throws {
        let f = try Fixture { _, _ in (200, Self.film) }
        try await f.store.database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER reject_cache BEFORE INSERT ON media_details
                BEGIN SELECT RAISE(ABORT, 'synthetic rollback'); END;
                """)
        }
        await #expect(throws: (any Error).self) { try await f.refresh.refresh(movie) }
        #expect(try await f.store.metadataStamp(for: movie, season: nil) == nil)
        #expect(try await f.store.mediaDetailsSnapshot(for: movie) == nil)
        #expect(try await f.store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events") } == 0)
    }

    @Test func independentLazySeasons() async throws {
        let f = try Fixture { path, n in
            if path.hasSuffix("/season/1") {
                let suffix = ["", #","episodes":null"#, #","episodes":[]"#][n - 1]
                return (200, #"{"id":51,"season_number":1"# + suffix + "}")
            }
            if path.hasSuffix("/season/2") {
                return (200, #"{"id":52,"season_number":2,"episodes":[{"id":521,"season_number":2,"episode_number":1,"name":"Arrival","air_date":"2025-02-01"}]}"#)
            }
            return (200, #"{"id":500,"name":"Coast","seasons":[{"id":51,"season_number":1,"episode_count":0},{"id":52,"season_number":2,"episode_count":1}]}"#)
        }
        try await f.refresh.refresh(series)
        #expect(f.calls.withLock { $0.count } == 1)
        for _ in 0..<2 {
            await #expect(throws: BingeeError.invalidRemoteResponse) { try await f.refresh.refresh(series, season: first) }
            #expect(try await f.store.metadataStamp(for: series, season: first) == nil)
            try await f.refresh.refresh(series, season: second)
        }
        try await f.refresh.refresh(series, season: first)
        #expect(f.calls.withLock { $0.count } == 5)
        let snap = try #require(try await f.store.mediaDetailsSnapshot(for: series))
        #expect(snap.seasons.last?.episodes.count == 1)
        #expect(try await f.store.database.read { db in
            try PortableStore.coverage(db, season: snap.seasons[0].localID)?.declared?.isKnownEmpty
        } == true)
    }

    enum Change: CaseIterable { case shared, cancelled, removed, replaced, language, personal, restore, superseded }

    @Test(arguments: Change.allCases)
    func heldResponse(_ change: Change) async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture { _, n in
            if n == 2 {
                guard gate.wait(timeout: .now() + 20) == .success else { throw URLError(.timedOut) }
                return (200, #"{"id":500,"title":"Delayed"}"#)
            }
            return (200, Self.film)
        }
        try await f.refresh.refresh(movie)
        let original = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
        let request = Task { try await f.refresh.refresh(movie, force: true) }
        defer { gate.signal() }
        while f.calls.withLock({ $0.count }) < 2 { try await Task.sleep(for: .milliseconds(5)) }
        switch change {
        case .shared:
            let other = Task { try await f.refresh.refresh(movie, force: true) }
            while await f.refresh.consumerCount != 2 { try await Task.sleep(for: .milliseconds(5)) }
            request.cancel()
            await #expect(throws: CancellationError.self) { try await request.value }
            gate.signal()
            try await other.value
            #expect(f.calls.withLock { $0.count } == 2)
            #expect(try await f.store.mediaDetailsSnapshot(for: movie)?.metadata.title.string == "Delayed")
            return
        case .cancelled:
            request.cancel()
            await #expect(throws: CancellationError.self) { try await request.value }
        case .removed: try f.credentials.clearToken()
        case .replaced: try await f.credentials.saveValidatedToken("new.synthetic.token")
        case .language: _ = try await f.store.setLanguage(.italian)
        case .personal: _ = try await f.store.addFavorite(reference: movie)
        case .restore:
            let restore = BackupRestoreService(database: f.store.database, clock: { Self.now }, timeZone: { .gmt })
            let file = try ConformanceHarnessSupport.repositoryRoot().appendingPathComponent("BingeeTests/Fixtures/M24/m21-origin-v3.json")
            let plan = try await restore.prepareImport(from: file)
            let result = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(result.didCommitDatabaseChanges)
        case .superseded:
            let fence = try await f.store.database.captureFence(checkLanguage: true, checkRevision: true)
            let newer = try #require(MediaItem.PortableMetadata(aliases: original.metadata.aliases, title: ExactText("Newer")))
            try await f.store.reconcileMetadata(newer, seasons: [], expecting: fence)
        }
        gate.signal()
        await #expect(throws: (any Error).self) { try await request.value }
        let current = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
        #expect(current.metadata.title.string != "Delayed")
        if change == .personal { #expect(current.isFavorite) }
        if change == .restore {
            #expect(current.productionStatus == nil && current.isFavorite)
            #expect(try await f.store.metadataStamp(for: movie, season: nil) == nil)
        }
        #expect(await f.refresh.consumerCount == 0)
    }
}
