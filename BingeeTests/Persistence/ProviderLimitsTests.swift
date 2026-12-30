import Foundation
import GRDB
import os
import Testing
@testable import Bingee

/// Rejected credentials and the waits TMDB asks for with `Retry-After`.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ProviderLimitsTests {
    typealias Fixture = MetadataRefreshM43Tests.Fixture
    private static let now = HomeFixture.now

    private static func film(_ path: String) -> String {
        #"{"id":\#(path.split(separator: "/").last!),"title":"Sky"}"#
    }

    private func movie(_ id: Int) -> MediaReference {
        MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: String(id))!)
    }

    private func seed(_ f: Fixture, _ count: Int) async throws {
        try await f.store.database.write { db in
            for id in 1...count {
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title) VALUES(?,'MOVIE',X'41');
                    INSERT INTO media_aliases(source,kind,external_id,media_id,is_alias) VALUES('TMDB','MOVIE',?,?,0);
                    INSERT INTO library_membership VALUES(?,0,0)
                    """, arguments: [id, id, id, id])
            }
        }
    }

    private func requests(_ f: Fixture) -> Int { f.calls.withLock { $0.count } }

    private func deadline(_ f: Fixture) async throws -> Int64? {
        try await f.store.database.read { try Int64.fetchOne($0, sql: "SELECT not_before FROM background_refresh_schedule") }
    }

    /// The same database after a relaunch: nothing kept in memory survives.
    private func relaunched(_ f: Fixture) -> MetadataRefreshCoordinator {
        MetadataRefreshCoordinator(store: f.store, client: TMDBClient(session: f.stub.session), credentials: f.credentials)
    }

    // MARK: Rejected credentials

    @Test func rejectedTokenStopsTheQueueAndAutomaticRuns() async throws {
        let f = try Fixture(clock: { Self.now }) { _, _ in (401, "{}") }
        try await seed(f, 24)
        let result = await f.refresh.refreshCalendar(importing: true)
        let first = requests(f)
        #expect(result.outcome == .failure && result.needsCredentials && result.rejectedCredentials)
        #expect(first <= 3)
        #expect(try await !f.refresh.hasInterruptedImport())
        #expect(await f.refresh.refreshCalendar(background: true).needsCredentials)
        #expect(requests(f) == first)

        // The user can always ask again, and new credentials let the import resume.
        _ = await f.refresh.refreshCalendar(importing: true)
        #expect(requests(f) > first && requests(f) <= first + 3)
        try await f.credentials.saveValidatedToken("another.synthetic.token")
        #expect(try await f.refresh.hasInterruptedImport())
    }

    @Test func aSuccessfulRequestForgetsTheRejection() async throws {
        let f = try Fixture(clock: { Self.now }) { path, n in n == 1 ? (401, "{}") : (200, Self.film(path)) }
        try await seed(f, 1)
        _ = await f.refresh.refreshCalendar(importing: true)
        #expect(try await !f.refresh.hasInterruptedImport())
        try await f.refresh.refresh(movie(1), force: true)
        #expect(try await f.refresh.hasInterruptedImport())
    }

    // MARK: Waits

    @Test(arguments: [429, 503])
    func longWaitStopsEveryRefresh(_ status: Int) async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { _, _ in (status, "{}") }
        try await seed(f, 24)
        let result = await f.refresh.refreshCalendar(importing: true)
        let first = requests(f)
        #expect(result.outcome == .failure && !result.committed)
        #expect(first <= 3)
        #expect(try await deadline(f) == Self.now.epochSeconds + 7200)

        for refresh in [f.refresh, relaunched(f)] {
            #expect(try await !refresh.hasInterruptedImport())
            _ = await refresh.refreshCalendar(background: true)
            #expect(await refresh.refreshCalendar().outcome == .failure)
            for id in 1...15 { try? await refresh.refresh(movie(id), force: true) }
            #expect(requests(f) == first)
        }
    }

    @Test func aBlockedImportStillResumesAfterTheWait() async throws {
        let now = OSAllocatedUnfairLock(initialState: Self.now)
        let f = try Fixture(clock: { now.withLock { $0 } }, headers: ["Retry-After": "7200"]) { path, n in
            path == "/3/movie/1" && n == 1 ? (429, "{}") : (200, Self.film(path))
        }
        try await seed(f, 1)
        try? await f.refresh.refresh(movie(1), force: true)
        #expect(await f.refresh.refreshCalendar(importing: true).outcome == .failure)
        #expect(requests(f) == 1)
        now.withLock { $0 = $0.adding(seconds: 7201)! }
        let refresh = relaunched(f)
        #expect(try await refresh.hasInterruptedImport())
        #expect(await refresh.refreshCalendar(importing: true).outcome == .success)
        #expect(requests(f) == 2)
    }

    @Test func calendarReceivesTheAdviceOfASharedDetailsRequest() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { _, _ in
            _ = gate.wait(timeout: .now() + 15)
            return (429, "{}")
        }
        try await seed(f, 1)
        let details = Task { try await f.refresh.refresh(movie(1), force: true) }
        while requests(f) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let calendar = Task { await f.refresh.refreshCalendar() }
        while await f.refresh.consumerCount != 2 { try await Task.sleep(for: .milliseconds(5)) }
        gate.signal()
        #expect(await calendar.value.retryAfter != nil)
        // Details keep the plain error.
        await #expect(throws: BingeeError.rateLimited) { try await details.value }
        #expect(requests(f) == 1)
    }

    @Test func shortWaitIsStoredEvenWhenTheRunIsCancelled() async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "20"]) { _, _ in (503, "{}") }
        try await seed(f, 6)
        let run = Task { await f.refresh.refreshCalendar(importing: true) }
        for _ in 0..<400 {
            if try await deadline(f) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(requests(f) <= 3)
        run.cancel()
        #expect(await run.value.outcome == .cancelled)
        #expect(try await deadline(f) == Self.now.epochSeconds + 20)
        #expect(try await !f.refresh.hasInterruptedImport())
    }

    @Test func aFinishedBackgroundRunKeepsAWaitStoredMeanwhile() async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { path, _ in
            path == "/3/movie/1" ? (404, "{}") : (429, "{}")
        }
        try await seed(f, 1)
        try? await f.refresh.refresh(movie(2), force: true)
        #expect(try await deadline(f) == Self.now.epochSeconds + 7200)
        try await f.store.database.write {
            try BackgroundRefreshPlan.finish($0, result: CalendarResult(outcome: .success), attempt: 1, now: Self.now)
        }
        #expect(try await deadline(f) == Self.now.epochSeconds + 7200)
    }

    @Test func restoreKeepsOnlyTheWait() async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { _, _ in (429, "{}") }
        try await seed(f, 3)
        let data = try await BackupExportService(database: f.store.database, clock: { Self.now }).testExport().data
        _ = await f.refresh.refreshCalendar(background: true)
        let first = requests(f)
        let restore = BackupRestoreService(database: f.store.database)
        let plan = try await restore.prepareImport(data: data)
        let outcome = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)
        let row = try await f.store.database.read { db -> [Int64?]? in
            try Row.fetchOne(db, sql: "SELECT regular_due,retry_due,attempts,not_before FROM background_refresh_schedule")
                .map { [$0[0], $0[1], $0[2], $0[3]] }
        }
        #expect(row == [0, nil, 1, Self.now.epochSeconds + 7200])
        _ = await relaunched(f).refreshCalendar(importing: true)
        #expect(requests(f) == first)
        let exported = try await BackupExportService(database: f.store.database, clock: { Self.now }).testExport().data
        #expect(exported == data)
    }

    // MARK: Device clock

    @Test func movingTheClockForwardDoesNotShortenTheWait() async throws {
        let now = OSAllocatedUnfairLock(initialState: Self.now)
        let f = try Fixture(clock: { now.withLock { $0 } }, headers: ["Retry-After": "7200"]) { _, _ in (429, "{}") }
        try await seed(f, 3)
        _ = await f.refresh.refreshCalendar(importing: true)
        let first = requests(f)
        now.withLock { $0 = $0.adding(seconds: 3 * 3600)! }
        #expect(try await !f.refresh.hasInterruptedImport())
        let blocked = await f.refresh.refreshCalendar()
        #expect(blocked.outcome == .failure && requests(f) == first)
        // The time shown follows the new clock.
        let shown = try #require(blocked.wait).date.timeIntervalSince1970
        #expect(abs(shown - Double(Self.now.epochSeconds + 5 * 3600)) < 60)
    }

    @Test func movingTheClockBackDoesNotExtendAnEndedWait() async throws {
        let now = OSAllocatedUnfairLock(initialState: Self.now)
        let f = try Fixture(clock: { now.withLock { $0 } }, headers: ["Retry-After": "1"]) { path, n in
            n == 1 ? (429, "{}") : (200, Self.film(path))
        }
        try await seed(f, 1)
        try? await f.refresh.refresh(movie(1), force: true)
        #expect(try await deadline(f) == Self.now.epochSeconds + 1)
        now.withLock { $0 = $0.adding(seconds: -12 * 3600)! }
        #expect(await f.refresh.refreshCalendar().outcome == .failure)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(await f.refresh.refreshCalendar().outcome == .success)
        #expect(try await deadline(f) == nil)
    }

    // MARK: Confirmed attempt

    @Test func onlyAWaitLongerThanADayAllowsAnAttempt() {
        func wait(_ seconds: Int64) -> ProviderWait {
            ProviderWait(deadline: 1, remaining: .seconds(seconds), date: .now, cause: nil)
        }
        #expect(!wait(86_400).allowsAttempt && !wait(86_400).isConfirmed(by: wait(86_400)))
        #expect(wait(86_401).allowsAttempt && wait(86_401).isConfirmed(by: wait(86_401)))
        #expect(!wait(86_401).isConfirmed(by: nil))
    }

    /// Stores a wait before the coordinator exists, as after a relaunch.
    private func store(_ f: Fixture, wait seconds: Int64) async throws {
        try await f.store.database.write {
            try BackgroundRefreshPlan.storeWait($0, until: Self.now.epochSeconds + seconds, now: Self.now.epochSeconds)
        }
    }

    @Test func aShorterWaitIgnoresTheConfirmation() async throws {
        let f = try Fixture(clock: { Self.now }) { path, _ in (200, Self.film(path)) }
        try await seed(f, 3)
        try await store(f, wait: 86_400)
        let wait = try #require(try await f.refresh.activeWait())
        #expect(!wait.allowsAttempt && wait.cause == nil)
        #expect(await f.refresh.refreshCalendar(confirming: wait).outcome == .failure)
        await #expect(throws: BingeeError.rateLimited) { try await f.refresh.refresh(movie(1), force: true, confirming: wait) }
        #expect(requests(f) == 0)
    }

    @Test func anAcceptedAttemptEndsTheWaitAndContinues() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            if path == "/3/movie/1" { _ = gate.wait(timeout: .now() + 15) }
            return (200, Self.film(path))
        }
        try await seed(f, 8)
        try await store(f, wait: 172_800)
        let blocked = await f.refresh.refreshCalendar()
        let wait = try #require(blocked.wait)
        #expect(blocked.outcome == .failure && wait.allowsAttempt && requests(f) == 0)
        #expect(await f.refresh.refreshCalendar(background: true).outcome == .skipped)

        let run = Task { await f.refresh.refreshCalendar(confirming: wait) }
        while requests(f) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        // Nothing else leaves until TMDB answers, not even another confirmed request.
        try await Task.sleep(for: .milliseconds(200))
        await #expect(throws: BingeeError.self) { try await f.refresh.refresh(movie(5), force: true, confirming: wait) }
        #expect(requests(f) == 1)
        gate.signal()
        let result = await run.value
        #expect(result.outcome == .success && result.titles == 8 && result.wait == nil)
        #expect(requests(f) == 8)
        #expect(try await deadline(f) == nil)
    }

    @Test(arguments: [(429, "259200", 259_200), (429, "7200", 172_800), (500, "", 172_800), (404, "", 172_800)])
    func aRefusedAttemptIsASingleRequest(_ status: Int, _ header: String, _ expected: Int64) async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": header]) { _, _ in (status, "{}") }
        try await seed(f, 8)
        try await store(f, wait: 172_800)
        let wait = try #require(try await f.refresh.activeWait())
        let result = await f.refresh.refreshCalendar(confirming: wait)
        #expect(result.outcome == .failure && result.wait?.allowsAttempt == true)
        #expect(requests(f) == 1)
        #expect(try await deadline(f) == Self.now.epochSeconds + expected)
        #expect(try await !f.refresh.hasInterruptedImport())
        #expect(await f.refresh.refreshCalendar().outcome == .failure)
        #expect(requests(f) == 1)
    }

    @Test func aNewerDeadlineSurvivesAnAcceptedAttempt() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { Self.now }) { path, _ in
            _ = gate.wait(timeout: .now() + 15)
            return (200, Self.film(path))
        }
        try await seed(f, 4)
        try await store(f, wait: 172_800)
        let wait = try #require(try await f.refresh.activeWait())
        let run = Task { await f.refresh.refreshCalendar(confirming: wait) }
        while requests(f) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let newer = Date(timeIntervalSince1970: Double(Self.now.epochSeconds + 259_200))
        await f.refresh.recordWait(TMDBRetryAdvice(cause: .remoteServiceFailure, earliest: newer))
        gate.signal()
        let result = await run.value
        #expect(result.outcome == .partial && result.titles == 1 && result.wait?.cause == .remoteServiceFailure)
        #expect(requests(f) == 1)
        #expect(try await deadline(f) == Self.now.epochSeconds + 259_200)
        // The old confirmation is not valid for the new deadline.
        #expect(await f.refresh.refreshCalendar(confirming: wait).outcome == .failure)
        #expect(requests(f) == 1)
    }

    @Test func detailsCanConfirmTheAttempt() async throws {
        let f = try Fixture(clock: { Self.now }, headers: ["Retry-After": "7200"]) { path, n in
            n == 1 ? (503, "{}") : (200, Self.film(path))
        }
        try await seed(f, 2)
        try await store(f, wait: 172_800)
        let wait = try #require(try await f.refresh.activeWait())
        await #expect(throws: BingeeError.remoteServiceFailure) {
            try await f.refresh.refresh(movie(1), force: true, confirming: wait)
        }
        #expect(requests(f) == 1)
        #expect(try await f.refresh.activeWait()?.deadline == wait.deadline)
        try await f.refresh.refresh(movie(1), force: true, confirming: wait)
        #expect(requests(f) == 2)
        #expect(try await f.refresh.activeWait() == nil)
        #expect(try await deadline(f) == nil)
    }
}
