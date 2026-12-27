import Foundation
import GRDB
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct BackgroundRefreshM62Tests {
    typealias Fixture = MetadataRefreshM43Tests.Fixture
    private static let now = HomeFixture.now
    private static let series = #"{"id":1,"name":"Sea","seasons":[{"id":104,"season_number":4,"air_date":"2026-12-15"}]}"#

    private static func film(_ path: String) -> String {
        let id = path.split(separator: "/").last!
        return #"{"id":\#(id),"title":"Ice","release_date":"2026-12-15"}"#
    }

    private func seedMovies(_ db: AppDatabase, range: ClosedRange<Int>) async throws {
        try await db.write { db in
            for id in range {
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title) VALUES(?,'MOVIE',X'41');
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB','MOVIE',?,?,0);
                    INSERT INTO library_membership VALUES(?,0,0)
                    """, arguments: [id,id,id,id])
            }
        }
    }

    private func due(_ fixture: Fixture) async throws -> Int64? {
        try await fixture.store.database.read { try BackgroundRefreshPlan.nextDue($0) }
    }

    private func waitUntil(isolation: isolated (any Actor)? = #isolation, _ condition: () async throws -> Bool) async throws {
        for _ in 0..<600 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for fixture")
        throw CancellationError()
    }

    @Test func claimsAndFairRetries() async throws {
        let clock = OSAllocatedUnfairLock(initialState: Self.now)
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { clock.withLock { $0 } }) { _, count in
            if count == 1 && clock.withLock({ $0 == Self.now }) { _ = gate.wait(timeout: .now()+15) }
            return (503, "{}")
        }
        try await HomeFixture.seed(f.store.database)
        try await seedMovies(f.store.database, range: 10...30)
        try await f.store.database.write { db in
            try db.execute(sql: """
                INSERT INTO abandoned_series(media_id) VALUES(2);
                INSERT INTO favorites VALUES(3,1,0);
                DELETE FROM library_membership WHERE media_id=3;
                INSERT INTO media_details(media_id,language,fetched_s,fetched_ns) VALUES(10,'ENGLISH',?,0)
                """, arguments: [Self.now.epochSeconds - 50])
        }
        let refresh = Task { await f.refresh.refreshCalendar(background: true) }
        defer { gate.signal() }
        try await waitUntil { await f.refresh.consumerCount == 3 }
        #expect(await f.refresh.refreshCalendar().outcome == .skipped)
        #expect(await f.refresh.refreshCalendar(background: true).outcome == .skipped)
        let claimed = try await f.store.database.read { db in
            try Int.fetchAll(db, sql: "SELECT media_id FROM background_refresh_titles ORDER BY media_id")
        }
        #expect(claimed.count == 20 && claimed.contains(2) && !claimed.contains(3) && !claimed.contains(10))
        #expect(!claimed.contains(30))
        for _ in 0..<24 { gate.signal() }
        #expect(await refresh.value.outcome == .failure)
        let first = Set(f.calls.withLock { $0.filter { !$0.contains("/season/") } })
        #expect(first.count == 20 && first.contains("/3/tv/2") && !first.contains("/3/movie/3") && !first.contains("/3/tv/91"))
        #expect(try await due(f) == Self.now.epochSeconds + 1800)
        #expect(await f.refresh.refreshCalendar(background: true).outcome == .skipped)
        clock.withLock { $0 = $0.adding(seconds: 1800)! }
        _ = await f.refresh.refreshCalendar(background: true)
        #expect(f.calls.withLock { $0.contains("/3/movie/10") && $0.contains("/3/movie/30") })
        #expect(try await due(f) == Self.now.epochSeconds + 5400)
        clock.withLock { $0 = $0.adding(seconds: 3600)! }
        _ = await f.refresh.refreshCalendar(background: true)
        #expect(try await due(f) == Self.now.epochSeconds + 86400)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == nil)
    }

    @Test func seasonCursorSurvivesReopening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("bingee.sqlite")
        let clock = OSAllocatedUnfairLock(initialState: Self.now)
        let response: @Sendable (String, Int) throws -> (Int, String) = { path, _ in
            guard path.contains("/season/") else { return (200, Self.series) }
            let n = Int(path.split(separator: "/").last!)!
            if n == 1 { return (200, MetadataRefreshM43Tests.homeSeason(1)) }
            return n == 4 ? (503, "{}") : (200, #"{"id":\#(100+n),"season_number":\#(n),"episodes":[]}"#)
        }
        do {
            let f = try Fixture(clock: { clock.withLock { $0 } }, database: AppDatabase.makeDatabase(at: url), response)
            try await HomeFixture.seed(f.store.database)
            try await f.store.database.write { db in
                try db.execute(sql: "DELETE FROM library_membership WHERE media_id<>1")
                for n in 2...4 {
                    try db.execute(sql: "INSERT INTO seasons(id,media_id,external_id,position,air_day) VALUES(?,1,?,?,?)",
                                   arguments: [100+n,100+n,n,HomeFixture.day.epochDay-8])
                }
                try db.execute(sql: "INSERT INTO background_refresh_titles(media_id,attempted_s,attempted_ns,season_cursor) VALUES(1,0,0,2)")
            }
            let result = await f.refresh.refreshCalendar(background: true)
            #expect(result.outcome == .partial && result.titles == 1 && result.seasons == 1)
            #expect(f.calls.withLock { $0 } == ["/3/tv/1", "/3/tv/1/season/4", "/3/tv/1/season/3"])
            #expect(try await f.store.homeSnapshot().lastCalendarSuccess == Self.now)
        }
        clock.withLock { $0 = $0.adding(seconds: 86400)! }
        let f = try Fixture(clock: { clock.withLock { $0 } }, database: AppDatabase.makeDatabase(at: url), response)
        _ = await f.refresh.refreshCalendar(background: true)
        #expect(f.calls.withLock { $0 } == ["/3/tv/1", "/3/tv/1/season/4", "/3/tv/1/season/1"])
        #expect(try await f.store.database.read {
            try Int.fetchOne($0, sql: "SELECT season_cursor FROM background_refresh_titles WHERE media_id=1")
        } == 1)
    }

    @Test func personalFactsAndCanonicalEventsSurviveBackgroundCommit() async throws {
        let f = try Fixture(clock: { Self.now }) { path, _ in
            if path == "/3/tv/1" { return (200, Self.series) }
            if path == "/3/tv/1/season/4" {
                return (200, #"{"id":104,"season_number":4,"episodes":[{"id":4001,"episode_number":1,"name":"Ice","air_date":"2026-12-16"}]}"#)
            }
            if path == "/3/tv/1/season/1" { return (200, MetadataRefreshM43Tests.homeSeason(1)) }
            return (200, Self.film(path))
        }
        try await HomeFixture.seed(f.store.database)
        try await f.store.database.write { db in
            try db.execute(sql: """
                DELETE FROM library_membership WHERE media_id NOT IN (1,3);
                INSERT INTO abandoned_series(media_id) VALUES(1);
                INSERT INTO favorites VALUES(1,1,0),(3,2,0);
                INSERT INTO ratings VALUES(3,8,1,0,1,0);
                INSERT INTO retained_media VALUES(3,3,'METADATA_ONLY');
                INSERT INTO movie_viewing VALUES(3,123,456,0);
                INSERT INTO series_completion VALUES(1,999,1,0);
                """)
        }
        func facts() async throws -> [String] {
            try await f.store.database.read { db in
                try ["library_membership", "favorites", "ratings", "abandoned_series", "movie_viewing",
                     "episode_viewing", "series_completion", "retained_media", "media_aliases",
                     "portable_preferences"].flatMap { table in
                    try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY rowid").map(\.description)
                }
            }
        }
        let before = try await facts()
        let result = await f.refresh.refreshCalendar(background: true)
        #expect(result.outcome == .success && result.titles == 2 && result.seasons == 2)
        #expect(try await facts() == before)
        #expect(try await f.store.database.read { db in
            try Int.fetchOne(db, sql: """
                SELECT count(*) FROM release_events WHERE event_type='EPISODE_AIRING' AND media_id=1
                """)
        } == 5)
        let home = try await f.store.homeSnapshot()
        #expect(home.lastCalendarSuccess == Self.now)
        #expect(home.events.filter { $0.media.identifier.canonical.string == "1" }.count == 7)
    }

    @Test func unprioritizedRotationAndUnfetchedPriority() {
        let specials = CalendarSeason(number: SeasonNumber(0)!, active: false, unfetched: true)
        let stale = CalendarSeason(number: SeasonNumber(2)!, active: false, unfetched: false)
        let missing = CalendarSeason(number: SeasonNumber(3)!, active: false, unfetched: true)
        #expect(BackgroundRefreshPlan.seasonBatch([specials,stale,missing], cursor: 0).map(\.value) == [3,2])
        #expect(BackgroundRefreshPlan.seasonBatch([stale], cursor: 2).map(\.value) == [2])
    }

    @Test(arguments: [401, 429, 422, 503, 200])
    func credentialAndRetryOutcomes(_ status: Int) async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { _, _ in (status, "{}") }
        try await seedMovies(f.store.database, range: 10...10)
        if status == 200 { try f.credentials.clearToken() }
        let result = await f.refresh.refreshCalendar(background: true)
        #expect(!result.committed)
        #expect(result.outcome == (status == 200 ? .missingCredentials : .failure))
        #expect(result.rejectedCredentials == (status == 401))
        #expect(result.rateLimited == (status == 429))
        if status == 429 || status == 503 {
            let retry = try #require(try await due(f))
            #expect(retry == Self.now.epochSeconds + 7200)
        } else {
            #expect(try await due(f) == Self.now.epochSeconds + 86400)
        }
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == nil)
    }

    @Test func permanentFailureDisarmsMixedBatchRetry() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            _ = gate.wait(timeout: .now()+15)
            return (path == "/3/movie/10" ? 503 : 401, "{}")
        }
        defer { gate.signal(); gate.signal() }
        try await seedMovies(f.store.database, range: 10...11)
        let batch = Task { await f.refresh.refreshCalendar(background: true) }
        try await waitUntil { await f.refresh.consumerCount == 2 }
        gate.signal()
        gate.signal()
        let result = await batch.value
        #expect(result.outcome == .failure && result.temporary && result.rejectedCredentials)
        #expect(try await due(f) == Self.now.epochSeconds + 86400)
    }

    enum Invalidation: CaseIterable { case language, credentials, restore, membership }

    @MainActor
    @Test(arguments: Invalidation.allCases)
    func heldBackgroundResponse(_ change: Invalidation) async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            _ = gate.wait(timeout: .now()+15)
            return (200, #"{"id":10,"title":"Stale response","release_date":"2026-12-17"}"#)
        }
        try await seedMovies(f.store.database, range: 10...10)
        try await f.store.database.write { db in
            try db.execute(sql: """
                UPDATE media SET release_day=? WHERE id=10;
                INSERT INTO release_events(media_id,event_type,event_day) VALUES(10,'MOVIE_RELEASE',?)
                """, arguments: [HomeFixture.day.epochDay + 1, HomeFixture.day.epochDay + 1])
        }
        try await f.store.setNotificationPreferences(movieReleases: true, leadDays: .sameDay)
        let settings = AppSettingsStore(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        settings.localNotificationsEnabled = true
        let center = ReleaseNotificationsM63Tests.FakeCenter()
        let notifications = ReleaseNotificationCoordinator(database: f.store.database, settings: settings, center: center,
                                                            clock: { Self.now }, timeZone: { .gmt })
        #expect(await notifications.enqueue().value)
        let previous = try #require(center.requests.values.first)
        let link = try #require(ReleaseNotificationLink(previous.payload))
        let originalCredentials = try f.credentials.readToken()
        let request = Task { await f.refresh.refreshCalendar(background: true) }
        defer { gate.signal() }
        try await waitUntil { f.calls.withLock { !$0.isEmpty } }
        let reference = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "10")!)
        switch change {
        case .language: _ = try await f.store.setLanguage(.italian)
        case .credentials: try f.credentials.clearToken()
        case .membership: _ = try await f.store.removeFromLibrary(reference: reference)
        case .restore:
            let restore = BackupRestoreService(database: f.store.database,
                                               postCommitHandler: notifications)
            let input = BackupOperationalRestoreTests.sampleV4BackupJSON(title: "Synthetic reset")
            let bytes = Data(input.utf8)
            let plan = try await restore.prepareImport(data: bytes)
            let restored = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(restored.didCommitDatabaseChanges)
            #expect(try await f.store.database.read { try BackgroundRefreshPlan.nextDue($0) } == 0)
            #expect(try await f.store.database.read {
                try Int.fetchOne($0, sql: "SELECT count(*) FROM background_refresh_titles")
            } == 0)
            #expect(try f.credentials.readToken() == originalCredentials)
            #expect(settings.localNotificationsEnabled && center.access.authorization == .authorized)
            #expect(center.permissionRequests == 0)
            #expect(center.requests[previous.id] == nil)
            #expect(center.requests.isEmpty)
            #expect(try await f.store.notificationDestination(link) == nil)
            let exported = try await BackupExportService(database: f.store.database, clock: { Self.now }).testExport()
            var doc = try BackupV4Decoder.decode(data: bytes)
            doc.exportedAt = Self.now
            let expected = try BackupV4Encoder.encodeToData(doc)
            #expect(exported.data == expected)
        }
        gate.signal()
        let result = await request.value
        #expect(result.outcome == .obsolete && !result.committed)
        #expect(try await f.store.metadataStamp(for: reference, season: nil) == nil)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == nil)
        #expect(await notifications.enqueue().value)
        switch change {
        case .language:
            #expect(center.requests[previous.id]?.title == "Uscita film")
            #expect(center.requests[previous.id]?.date == previous.date)
        case .credentials:
            #expect(center.requests[previous.id] == previous)
        case .membership:
            #expect(center.requests.isEmpty)
        case .restore:
            #expect(center.requests.isEmpty)
        }
    }

    @Test func sharedForegroundConsumerKeepsItsFlight() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            _ = gate.wait(timeout: .now()+15)
            return (200, Self.film(path))
        }
        try await seedMovies(f.store.database, range: 10...10)
        let batch = Task { await f.refresh.refreshCalendar(background: true) }
        defer { gate.signal() }
        try await waitUntil { f.calls.withLock { !$0.isEmpty } }
        let reference = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "10")!)
        let details = Task { try await f.refresh.refresh(reference, force: true) }
        try await waitUntil { await f.refresh.consumerCount == 2 }
        batch.cancel()
        #expect(await batch.value.outcome == .cancelled)
        #expect(await f.refresh.consumerCount == 1)
        gate.signal()
        try await details.value
        #expect(f.calls.withLock { $0.count } == 1)
        #expect(try await f.store.metadataStamp(for: reference, season: nil) != nil)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == nil)
    }

    @Test func baselineCalendarRefreshAndRollback() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("bingee.sqlite")
        let database = try AppDatabase.makeDatabase(at: url)
        try await database.write {
            try $0.execute(sql: "INSERT INTO calendar_refresh(singleton,attempted,succeeded,job) VALUES(1,?,?,'v1_baseline')",
                           arguments: [Self.now.iso8601, Self.now.iso8601])
        }
        try database.close()
        let f = try Fixture(clock: { Self.now }, database: AppDatabase.makeDatabase(at: url)) { path, _ in (200, Self.film(path)) }
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == Self.now)
        try await seedMovies(f.store.database, range: 10...10)
        try await f.store.database.write {
            try $0.execute(sql: """
                CREATE TRIGGER reject_background_claim BEFORE INSERT ON background_refresh_titles
                BEGIN SELECT RAISE(ABORT,'synthetic claim rollback'); END;
                """)
        }
        #expect(await f.refresh.refreshCalendar(background: true).outcome == .failure)
        #expect(f.calls.withLock { $0 }.isEmpty)
        #expect(try await due(f) == 0)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == Self.now)
        try await f.store.database.write { try $0.execute(sql: "DROP TRIGGER reject_background_claim") }
        #expect(await f.refresh.refreshCalendar(background: true).outcome == .success)
        let restore = BackupRestoreService(database: f.store.database)
        let input = BackupOperationalRestoreTests.sampleV4BackupJSON(title: "Synthetic reset")
        try await f.store.database.write {
            try $0.execute(sql: """
                CREATE TRIGGER reject_background_replace BEFORE DELETE ON background_refresh_titles
                BEGIN SELECT RAISE(ABORT,'synthetic restore rollback'); END;
                """)
        }
        let plan = try await restore.prepareImport(data: Data(input.utf8))
        do {
            _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            Issue.record("Expected restore rollback")
        } catch BackupRestoreFailure.transactionRolledBack {
            // The trigger forces the replacement to fail after admission.
        }
        #expect(try await due(f) == Self.now.epochSeconds + 86400)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == Self.now)
    }

    @MainActor
    private final class FakeScheduler: CalendarBackgroundScheduler {
        var launch: (@MainActor (any CalendarBackgroundTask) -> Void)?
        var pending: Date?
        var registrationCount = 0
        var submissions = 0
        var fails = false
        func register(_ launch: @escaping @MainActor (any CalendarBackgroundTask) -> Void) -> Bool {
            registrationCount += 1
            self.launch = launch
            return true
        }
        func pendingDate() async -> Date? { pending }
        func submit(earliest: Date) throws {
            submissions += 1
            if fails { throw URLError(.cannotConnectToHost) }
            pending = earliest
        }
    }

    @MainActor
    private final class FakeTask: CalendarBackgroundTask {
        var expire: (@Sendable () -> Void)?
        var completions: [Bool] = []
        var expireOnRegistration = false
        var onComplete: (() -> Void)?
        func onExpiration(_ handler: (@Sendable () -> Void)?) {
            if let handler {
                expire = handler
                if expireOnRegistration { handler() }
            }
        }
        func complete(success: Bool) {
            completions.append(success)
            onComplete?()
        }
    }

    @MainActor
    @Test func pendingLaunchCompletesOnceAcrossStartupFailure() async {
        let scheduler = FakeScheduler()
        let lifecycle = BackgroundRefreshLifecycle(coordinator: nil, scheduler: scheduler)
        lifecycle.register()
        let pending = FakeTask()
        scheduler.launch?(pending)
        #expect(pending.completions.isEmpty)
        pending.expire?()
        lifecycle.startupFailed()
        await Task.yield()
        #expect(pending.completions == [false])
        let later = FakeTask()
        scheduler.launch?(later)
        #expect(later.completions == [false])
    }

    @MainActor
    @Test func coldBackgroundLaunchOpensDatabaseWithoutAScene() async throws {
        struct Locked: Error {}
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var attempts = 0
        let factory = AppContainerFactory {
            attempts += 1
            if attempts == 1 { throw Locked() }
            return try AppContainer(database: AppDatabase.makeDatabase(inMemory: true), inMemory: true, defaults: defaults,
                                    credentialRepository: SearchM41Tests.InMemoryCredentialRepository(token: nil),
                                    notificationCenter: ReleaseNotificationsM63Tests.FakeCenter())
        }
        func launch(_ lifecycle: BackgroundRefreshLifecycle, _ scheduler: FakeScheduler) async -> [Bool] {
            lifecycle.register()
            let task = FakeTask()
            await withCheckedContinuation { done in
                task.onComplete = { done.resume() }
                scheduler.launch?(task)
            }
            return task.completions
        }

        // A failure nobody saw ends the system task and leaves the first scene its own attempt.
        let scheduler = FakeScheduler()
        let lifecycle = BackgroundRefreshLifecycle(coordinator: nil, scheduler: scheduler)
        let startup = AppStartup(factory: factory, backgroundRefresh: lifecycle)
        #expect(await launch(lifecycle, scheduler) == [false])
        while startup.isOpening { await Task.yield() }
        startup.beginIfNeeded()
        while startup.isOpening { await Task.yield() }
        guard case .ready = startup.state else { Issue.record("Expected a ready container"); return }
        startup.beginIfNeeded()
        #expect(attempts == 2)

        let cold = FakeScheduler()
        let coldLifecycle = BackgroundRefreshLifecycle(coordinator: nil, scheduler: cold)
        let coldStartup = AppStartup(factory: factory, backgroundRefresh: coldLifecycle)
        // An empty collection has nothing to refresh, which counts as a successful run.
        #expect(await launch(coldLifecycle, cold) == [true])
        guard case .ready = coldStartup.state else { Issue.record("Expected a ready container"); return }
    }

    @MainActor
    @Test func committedBackgroundMovieReconcilesWithoutAnActiveScene() async throws {
        let f = try Fixture(clock: { Self.now }) { path, _ in (200, Self.film(path)) }
        try await seedMovies(f.store.database, range: 10...10)
        try await f.store.setNotificationPreferences(movieReleases: true, leadDays: .sameDay)
        let settings = AppSettingsStore(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        settings.localNotificationsEnabled = true
        let center = ReleaseNotificationsM63Tests.FakeCenter()
        let notifications = ReleaseNotificationCoordinator(database: f.store.database, settings: settings, center: center,
                                                            clock: { Self.now }, timeZone: { .gmt })
        let scheduler = FakeScheduler()
        let lifecycle = BackgroundRefreshLifecycle(coordinator: f.refresh, scheduler: scheduler, notifications: notifications)
        lifecycle.register()
        let task = FakeTask()
        task.onComplete = {
            #expect(center.requests.values.map { $0.payload["id"] } == ["10"])
        }
        let launch = try #require(scheduler.launch)
        launch(task)
        try await waitUntil { task.completions == [true] }
        let home = try await f.store.homeSnapshot()
        let event = try #require(home.events.first)
        let request = try #require(center.requests.values.first)
        #expect(home.events.count == 1 && event.date.iso8601 == "2026-12-15")
        #expect(event.media.identifier.canonical.string == request.payload["id"])
        #expect(home.lastCalendarSuccess == Self.now)
    }

    @MainActor
    @Test(arguments: [false, true])
    func nativeExpiration(_ partial: Bool) async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            if partial && path == "/3/tv/1" { return (200, Self.series) }
            _ = gate.wait(timeout: .now()+15)
            return (200, Self.film(path))
        }
        if partial {
            try await HomeFixture.seed(f.store.database)
            try await f.store.database.write { try $0.execute(sql: "DELETE FROM library_membership WHERE media_id<>1") }
        } else {
            try await seedMovies(f.store.database, range: 10...10)
        }
        let scheduler = FakeScheduler()
        let lifecycle = BackgroundRefreshLifecycle(coordinator: f.refresh, scheduler: scheduler)
        lifecycle.register()
        lifecycle.register()
        let task = FakeTask()
        let launch = try #require(scheduler.launch)
        launch(task)
        defer { gate.signal() }
        try await waitUntil { f.calls.withLock { $0.count } >= (partial ? 2 : 1) }
        #expect(scheduler.registrationCount == 1)
        task.expire?()
        gate.signal()
        try await waitUntil { !task.completions.isEmpty }
        task.expire?()
        #expect(task.completions == [false])
        #expect(await f.refresh.consumerCount == 0)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == (partial ? Self.now : nil))
        #expect(try await f.store.database.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM background_refresh_titles")
        } == 1)
    }

    @MainActor
    @Test func schedulerAndForegroundFallback() async throws {
        let f = try Fixture(clock: { Self.now }) { path, _ in (200, Self.film(path)) }
        try await seedMovies(f.store.database, range: 10...10)
        let scheduler = FakeScheduler()
        scheduler.fails = true
        let lifecycle = BackgroundRefreshLifecycle(coordinator: f.refresh, scheduler: scheduler)
        lifecycle.register()
        await lifecycle.schedule()
        #expect(scheduler.submissions == 1 && scheduler.pending == nil)
        scheduler.fails = false
        let expired = FakeTask()
        expired.expireOnRegistration = true
        let launch = try #require(scheduler.launch)
        launch(expired)
        try await waitUntil { expired.completions == [false] }
        #expect(f.calls.withLock { $0 }.isEmpty)
        lifecycle.sceneActivated()
        lifecycle.sceneActivated()
        try await waitUntil { try await f.store.homeSnapshot().lastCalendarSuccess != nil }
        await lifecycle.schedule()
        await lifecycle.schedule()
        let regular = Self.now.epochSeconds + 86400
        try await waitUntil { scheduler.pending?.timeIntervalSince1970 == Double(regular) }
        let submissions = scheduler.submissions
        await lifecycle.schedule()
        #expect(scheduler.submissions == submissions)
        #expect(f.calls.withLock { $0.count } == 1)
        let noWork = FakeTask()
        launch(noWork)
        try await waitUntil { noWork.completions == [true] }
        noWork.expire?()
        #expect(noWork.completions == [true])
    }
}
