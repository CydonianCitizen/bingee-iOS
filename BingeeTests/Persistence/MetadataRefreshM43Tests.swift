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
            let restore = BackupRestoreService(database: f.store.database)
            let file = try ConformanceHarnessSupport.fixture("m21-origin-v4.json")
            let plan = try await restore.prepareImport(from: file)
            let result = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(result.didCommitDatabaseChanges)
        case .superseded:
            let fence = try await f.store.database.captureFence(checkLanguage: true, checkRevision: true)
            let newer = try #require(MediaItem.PortableMetadata(aliases: original.metadata.aliases, title: ExactText("Newer")))
            try await f.store.reconcileMetadata(newer, seasons: [], expecting: fence)
        }
        gate.signal()
        if change == .personal || change == .superseded {
            // The overtaken response is dropped and Details fetches again under a new fence.
            try await request.value
            #expect(f.calls.withLock { $0.count } == 3)
        } else {
            await #expect(throws: (any Error).self) { try await request.value }
        }
        let current = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
        #expect(current.metadata.title.string != "Delayed")
        if change == .personal { #expect(current.isFavorite) }
        if change == .restore {
            #expect(current.productionStatus == nil && current.isFavorite)
            #expect(try await f.store.metadataStamp(for: movie, season: nil) == nil)
        }
        #expect(await f.refresh.consumerCount == 0)
    }

    private static func title(_ count: Int) -> String {
        #"{"id":500,"name":"Coast","status":"Returning Series","first_air_date":"2025-01-01","seasons":[{"id":51,"season_number":1,"episode_count":\#(count)}]}"#
    }

    private static func season(_ episodes: [(id: Int, number: Int)]) -> String {
        let rows = episodes.map { #"{"id":\#($0.id),"season_number":1,"episode_number":\#($0.number),"name":"E\#($0.id)","air_date":"2025-02-01"}"# }
        return #"{"id":51,"season_number":1,"episodes":[\#(rows.joined(separator: ","))]}"#
    }

    private func episode(_ id: String) -> EpisodeReference {
        EpisodeReference(identifier: ExternalIdentifier(provider: .tmdb, literal: id)!)
    }

    private func storedEpisodes(_ f: Fixture) async throws -> [String] {
        try await f.store.database.read {
            try Row.fetchAll($0, sql: "SELECT external_id, position FROM episodes ORDER BY position").map {
                "\($0["external_id"] as Int64)@\($0["position"] as Int32)"
            }
        }
    }

    @Test func titleSeasonAndPersonalChangesDoNotCancelEachOther() async throws {
        let f = try Fixture { path, _ in
            Thread.sleep(forTimeInterval: 0.02)
            return (200, path.hasSuffix("/season/1") ? Self.season([(511, 1), (512, 2)]) : Self.title(2))
        }
        try await f.refresh.refresh(series)
        try await f.refresh.refresh(series, season: first)
        for _ in 0..<10 {
            async let title: Void = f.refresh.refresh(series, force: true)
            async let season: Void = f.refresh.refresh(series, season: first, force: true)
            _ = try await (title, season)
        }
        let before = f.calls.withLock { $0.count }
        let refresh = Task { try await f.refresh.refresh(series, force: true) }
        while f.calls.withLock({ $0.count }) == before { try await Task.sleep(for: .milliseconds(1)) }
        _ = try await f.store.markEpisodeWatched(reference: episode("511"))
        try await refresh.value
        #expect(try await f.store.episodeViewing(for: episode("511")) != nil)
    }

    @Test func withdrawnAndRenumberedEpisodesKeepViewingAndCompletion() async throws {
        // Two episodes swap while an unwatched one is withdrawn, a watched one is withdrawn, then its number is reused.
        let lists: [[(id: Int, number: Int)]] = [
            [(511, 1), (512, 2), (513, 3)], [(511, 2), (512, 1)], [(511, 1)], [(511, 1), (514, 2)]
        ]
        let f = try Fixture { path, n in
            let list = lists[min(n, lists.count) - 1]
            return (200, path.hasSuffix("/season/1") ? Self.season(list) : Self.title(list.count))
        }
        func reload() async throws {
            try await f.refresh.refresh(series, force: true)
            try await f.refresh.refresh(series, season: first, force: true)
        }
        try await reload()
        _ = try await f.store.addToLibrary(reference: series)
        _ = try await f.store.markEpisodeWatched(reference: episode("511"))
        let kept = try await f.store.episodeViewing(for: episode("511"))

        try await reload()
        #expect(try await storedEpisodes(f) == ["512@1", "511@2"])
        #expect(try await f.store.episodeViewing(for: episode("511")) == kept)
        #expect(try await f.store.episodeViewing(for: episode("512")) == nil)
        #expect(try await f.store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events WHERE episode_id IS NOT NULL") } == 2)
        _ = try await f.store.markEpisodeWatched(reference: episode("512"))

        try await reload()
        #expect(try await storedEpisodes(f) == ["511@1", "512@10000"])
        #expect(try await f.store.episodeViewing(for: episode("512")) != nil)
        #expect(try #require(try await f.store.seriesProgress(for: series)).evaluation.isDerivedComplete)
        #expect(try await f.store.continueWatchingSnapshot().entries.isEmpty)

        try await reload()
        #expect(try await storedEpisodes(f) == ["511@1", "514@2", "512@10000"])
        #expect(try await f.store.episodeViewing(for: episode("514")) == nil)
        #expect(try await f.store.continueWatchingSnapshot().entries.first?.nextEpisode.reference == episode("514"))
    }

    @Test func calendarRefreshAfterRestoreRecoversFinishedSeries() async throws {
        let f = try Fixture { path, _ in
            (200, path.hasSuffix("/season/1") ? Self.season([(511, 1), (512, 2)]) : Self.title(2))
        }
        try await f.refresh.refresh(series)
        try await f.refresh.refresh(series, season: first)
        _ = try await f.store.addToLibrary(reference: series)
        _ = try await f.store.markSeasonWatched(reference: SeasonReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "51")!))
        #expect(try await f.store.collectionsSnapshot().watched.count == 1)
        let data = try await BackupExportService(database: f.store.database).testExport().data
        let restore = BackupRestoreService(database: f.store.database)
        let plan = try await restore.prepareImport(data: data)
        _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(try await f.store.collectionsSnapshot().watching.count == 1)
        #expect(await f.refresh.refreshCalendar().outcome == .success)
        let after = try await f.store.collectionsSnapshot()
        #expect(after.watched.count == 1 && after.watching.isEmpty)
    }

    @Test(arguments: [false, true])
    func restoredMaximumPositionAndLastLaterViewing(wholeSeason: Bool) async throws {
        let f = try Fixture { path, _ in
            (200, path.hasSuffix("/season/1") ? Self.season([(511, 1)]) : Self.title(1))
        }
        let json = #"""
        {"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-03-01T00:00:00Z",
         "movies":[],"series":[{"tmdbId":500,"title":"Synthetic","completedAt":"2025-03-01T00:00:00Z",
         "watchedDate":"2025-02-28","watchedEpisodes":[{"tmdbId":511,"season":1,
         "episode":2147483647,"watchedAt":"2026-02-01T12:00:00Z"}]}],"lists":[]}
        """#
        let restore = BackupRestoreService(database: f.store.database)
        let plan = try await restore.prepareImport(data: Data(json.utf8))
        _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let original = try #require(try await f.store.seriesCompletion(for: series))
        #expect(original.watchedDate?.iso8601 == "2025-02-28")
        try await f.refresh.refresh(series)
        try await f.refresh.refresh(series, season: first)
        #expect(try await storedEpisodes(f) == ["511@1"])
        if wholeSeason {
            let season = SeasonReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "51")!)
            #expect(try await f.store.markSeasonUnwatched(reference: season) == 1)
        } else {
            #expect(try await f.store.markEpisodeUnwatched(reference: episode("511")))
        }
        #expect(try await f.store.seriesCompletion(for: series) == original)
    }

    static func homeSeason(_ id: Int) -> String {
        let rows = (0..<4).map { index in
            #"{"id":\#(id * 10 + index),"episode_number":\#(index + 1),"name":"Synthetic","air_date":"2026-12-1\#(index + 1)"}"#
        }
        return #"{"id":\#(id),"season_number":1,"episodes":[\#(rows.joined(separator: ","))]}"#
    }

    @Test(arguments: [false, true])
    func withdrawalSurvivesPositionReuseUntilUnmarked(wholeSeason: Bool) async throws {
        let f = try Fixture { path, n in
            let rows = n == 1 ? [(511, 1), (512, 2)] : [(511, 1), (513, 2), (514, 10_000)]
            return (200, path.hasSuffix("/season/1") ? Self.season(rows) : Self.title(rows.count))
        }
        try await f.refresh.refresh(series)
        try await f.refresh.refresh(series, season: first)
        _ = try await f.store.addToLibrary(reference: series)
        _ = try await f.store.markEpisodeWatched(reference: episode("511"))
        _ = try await f.store.markEpisodeWatched(reference: episode("512"))
        try await f.refresh.refresh(series, force: true)
        try await f.refresh.refresh(series, season: first, force: true)
        #expect(try await f.store.episodeViewing(for: episode("512")) != nil)
        #expect(try await f.store.episodeViewing(for: episode("513")) == nil)
        #expect(try await f.store.mediaDetailsSnapshot(for: series)?.seasons.first?.episodes.count == 3)
        #expect(try await f.store.database.read {
            try Int.fetchOne($0, sql: "SELECT count(*) FROM release_events WHERE episode_id IS NOT NULL")
        } == 3)
        if wholeSeason {
            let ref = SeasonReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "51")!)
            #expect(try await f.store.markSeasonUnwatched(reference: ref) == 2)
        } else {
            #expect(try await f.store.markEpisodeUnwatched(reference: episode("512")))
            _ = try await f.store.markEpisodeWatched(reference: episode("513"))
            let next = try await f.store.continueWatchingSnapshot().entries.first?.nextEpisode
            #expect(next?.reference == episode("514"))
            _ = try await f.store.markEpisodeWatched(reference: episode("514"))
            #expect(try await f.store.continueWatchingSnapshot().entries.isEmpty)
        }
        #expect(try await storedEpisodes(f) == ["511@1", "513@2", "514@10000"])
    }

    @Test func dashboardIgnoresASeriesStartedOnlyWithAWithdrawnEpisode() async throws {
        let f = try Fixture { path, n in
            let rows = n == 1 ? [(511, 1), (512, 2)] : [(511, 1)]
            return (200, path.hasSuffix("/season/1") ? Self.season(rows) : Self.title(rows.count))
        }
        func reload() async throws {
            try await f.refresh.refresh(series, force: true)
            try await f.refresh.refresh(series, season: first, force: true)
        }
        func watching() async throws -> [Int64] {
            var iterator = f.store.observeDashboard().makeAsyncIterator()
            let dashboard = try #require(try await iterator.next())
            let collection = try await f.store.collectionsSnapshot()
            return [Int64(dashboard.counts.watching), Int64(dashboard.watching.count),
                    Int64(collection.watching.count), dashboard.lifetime.episodes.count]
        }
        try await reload()
        _ = try await f.store.addToLibrary(reference: series)
        _ = try await f.store.markEpisodeWatched(reference: episode("512"))
        #expect(try await watching() == [1, 1, 1, 1])

        try await reload()
        #expect(try await watching() == [0, 0, 0, 1])
        _ = try await f.store.markEpisodeWatched(reference: episode("511"))
        #expect(try await watching() == [0, 0, 0, 2])
    }

    @Test func withdrawnEpisodeHasNoPreviousEpisodesUntilListedAgain() async throws {
        // 512 is watched, withdrawn, then listed again. 514 really is number 10000.
        let all = [(511, 1), (512, 2), (513, 3), (514, 10_000)]
        let f = try Fixture { path, n in
            let rows = n == 2 ? all.filter { $0.0 != 512 } : all
            return (200, path.hasSuffix("/season/1") ? Self.season(rows) : Self.title(rows.count))
        }
        func reload() async throws {
            try await f.refresh.refresh(series, force: true)
            try await f.refresh.refresh(series, season: first, force: true)
        }
        func previousCount(_ id: String) async throws -> Int {
            try #require(try await f.store.episodeDetailsSnapshot(series: series, episode: episode(id))).previousEligibleRegularCount
        }
        try await reload()
        _ = try await f.store.markEpisodeWatched(reference: episode("512"))

        try await reload()
        #expect(try await previousCount("512") == 0)
        let before = try await f.store.database.coordinationState()
        #expect(try await f.store.markPreviousEpisodesWatched(before: episode("512")).markedEpisodes.isEmpty)
        #expect(try await f.store.database.coordinationState().revision == before.revision)
        #expect(try await f.store.episodeViewing(for: episode("511")) == nil)
        #expect(try await f.store.episodeViewing(for: episode("513")) == nil)
        #expect(try await previousCount("514") == 2)

        try await reload()
        #expect(try await previousCount("512") == 1)
        #expect(try await f.store.markPreviousEpisodesWatched(before: episode("512")).markedEpisodes == [episode("511")])
        #expect(try await previousCount("514") == 1)
        #expect(try await f.store.markPreviousEpisodesWatched(before: episode("514")).markedEpisodes == [episode("513")])
    }

    @Test func shortSeasonKeepsCachedEpisodesUntilTitleConfirmsWithdrawal() async throws {
        let f = try Fixture { path, n in
            let rows = n == 1 ? [(511, 1), (512, 2)] : [(511, 1)]
            return (200, path.hasSuffix("/season/1") ? Self.season(rows) : Self.title(rows.count))
        }
        try await f.refresh.refresh(series)
        try await f.refresh.refresh(series, season: first)
        _ = try await f.store.addToLibrary(reference: series)
        _ = try await f.store.markEpisodeWatched(reference: episode("511"))
        let before = try await f.store.database.coordinationState()
        await #expect(throws: BingeeError.invalidRemoteResponse) {
            try await f.refresh.refresh(series, season: first, force: true)
        }
        #expect(try await f.store.database.coordinationState().revision == before.revision)
        #expect(try await storedEpisodes(f) == ["511@1", "512@2"])
        _ = try await f.store.markEpisodeWatched(reference: episode("512"))
        try await f.refresh.refresh(series, force: true)
        try await f.refresh.refresh(series, season: first, force: true)
        _ = try await f.store.markEpisodeUnwatched(reference: episode("512"))
        #expect(try await storedEpisodes(f) == ["511@1"])
        #expect(try await f.store.continueWatchingSnapshot().entries.isEmpty)
    }
}
