import Foundation
import GRDB
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct CalendarM44Tests {
    typealias Fixture = MetadataRefreshM43Tests.Fixture
    private let movie = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "500")!)
    private let series = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "1")!)
    private static let film = #"{"id":500,"title":"Glacier","release_date":"2026-12-15"}"#

    @Test func cohortAndCommits() async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture(clock: { HomeFixture.now }) { path, _ in
            if path == "/3/tv/1" {
                guard gate.wait(timeout: .now()+15) == .success else { throw URLError(.timedOut) }
            }
            let id = Int(path.split(separator: "/")[2])!
            if path.contains("season") {
                return (200, MetadataRefreshM43Tests.homeSeason(id))
            }
            if path.contains("tv") {
                return (200, #"{"id":\#(id),"name":"Sea","seasons":[]}"#)
            }
            return (200, #"{"id":\#(id),"title":"Sky","release_date":"2026-12-15"}"#)
        }
        try await HomeFixture.seed(f.store.database)
        try await f.store.database.write { db in
            try db.execute(sql: """
                INSERT INTO abandoned_series(media_id) VALUES(2);
                INSERT INTO favorites VALUES(1,1,0),(3,2,0);
                DELETE FROM library_membership WHERE media_id IN (3,4);
                INSERT INTO ratings VALUES(3,8,1,0,1,0);
                INSERT INTO retained_media VALUES(3,3,'METADATA_ONLY');
                INSERT INTO movie_viewing VALUES(3,123,456,0);
                INSERT INTO series_completion VALUES(1,999,1,0);
                """)
            for id in 8...24 {
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title) VALUES(?,'MOVIE',X'41');
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB','MOVIE',?,?,0);
                    INSERT INTO library_membership VALUES(?,0,0)
                    """, arguments: [id,id,id,id])
            }
        }
        func facts() async throws -> [String] {
            try await f.store.database.read { db in
                try ["library_membership","favorites","ratings","abandoned_series","movie_viewing","episode_viewing",
                     "series_completion","retained_media","media_aliases"].flatMap { table in
                    try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY rowid").map { $0.description }
                }
            }
        }
        let before = try await facts()
        let task = Task { await f.refresh.refreshCalendar() }
        defer { gate.signal() }
        for _ in 0..<500 {
            if await f.refresh.consumerCount == 3 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await f.refresh.consumerCount == 3)
        #expect(await f.refresh.refreshCalendar().outcome == .skipped)
        gate.signal()
        let result = await task.value
        #expect(result.outcome == .success)
        #expect(result.titles == 23 && result.seasons == 2 && result.stale == 0)
        let paths = f.calls.withLock { $0 }
        #expect(paths.count == 25 && Set(paths).count == 25)
        #expect(paths.contains("/3/movie/3") && !paths.contains("/3/movie/4") && !paths.contains("/3/tv/91"))
        #expect(try await facts() == before)
        let home = try await f.store.homeSnapshot()
        #expect(home.lastCalendarSuccess == HomeFixture.now)
        #expect(!home.upcoming.contains { $0.media.identifier.canonical.string == "3" })
        #expect(try await f.store.database.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM release_events WHERE event_type='EPISODE_AIRING'")
        } == 8)
    }

    @Test func selectionsAndPartialSeries() async throws {
        let f = try Fixture(clock: { HomeFixture.now }) { path, _ in
            if path == "/3/tv/1" {
                return (200, #"{"id":1,"name":"Sea","seasons":[{"id":102,"season_number":2,"air_date":"2026-12-07"}]}"#)
            }
            let number = Int(path.split(separator: "/").last!)!
            if number == 0 { return (503, "{}") }
            if number == 1 { return (200, MetadataRefreshM43Tests.homeSeason(1)) }
            if number >= 7 {
                let key = 100 + number
                return (200, #"{"id":\#(key),"season_number":\#(number),"episodes":[{"id":\#(key),"episode_number":1,"name":"Synthetic"}]}"#)
            }
            return (200, #"{"id":\#(100+number),"season_number":\#(number),"episodes":[]}"#)
        }
        try await HomeFixture.seed(f.store.database)
        try await f.store.database.write { db in
            try db.execute(sql: "DELETE FROM library_membership WHERE media_id<>1")
            let day = HomeFixture.day.epochDay
            for n in [0,2,3,4,5,6,7,8,9] {
                let key = n + 100
                try db.execute(sql: "INSERT INTO seasons(id,media_id,external_id,position,air_day) VALUES(?,1,?,?,?)",
                               arguments: [key,key,n,day-8])
                if n == 0 { continue }
                let age: Int64 = n == 3 ? 86400 : n == 4 ? -1 : 0
                try db.execute(sql: "INSERT INTO season_cache_state VALUES(?,?,?,0)",
                               arguments: [key,n == 5 ? "ITALIAN" : "ENGLISH", HomeFixture.now.epochSeconds-age])
                if n >= 7 {
                    let air: Int64? = n == 7 ? nil : day + Int64(n-8)
                    try db.execute(sql: "INSERT INTO episodes(season_id,external_id,position,title,air_day) VALUES(?,?,1,X'41',?)",
                                   arguments: [key,key,air])
                }
            }
        }
        let result = await f.refresh.refreshCalendar()
        #expect(result.outcome == .partial && result.titles == 1 && result.seasons == 8 && result.failures == 1)
        let calls = f.calls.withLock { $0 }
        #expect(calls.contains("/3/tv/1/season/2") && !calls.contains("/3/tv/1/season/6"))
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == HomeFixture.now)
    }

    @Test func markers() async throws {
        let clock = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let f = try Fixture(clock: { clock.withLock { $0 } }) { _, n in (n <= 2 ? 200 : 401, Self.film) }
        try await f.refresh.refresh(movie)
        #expect(await f.refresh.refreshCalendar().outcome == .empty)
        _ = try await f.store.addFavorite(reference: movie)
        #expect(await f.refresh.refreshCalendar().outcome == .success)
        clock.withLock { $0 = $0.adding(seconds: 10)! }
        let failed = await f.refresh.refreshCalendar()
        #expect(failed.outcome == .failure && failed.needsCredentials)
        #expect(try await f.store.database.read { try String.fetchOne($0, sql: "SELECT attempted FROM calendar_refresh") }
                == HomeFixture.now.adding(seconds: 10)?.iso8601)
        try f.credentials.clearToken()
        #expect(await f.refresh.refreshCalendar().outcome == .missingCredentials)
        _ = try await f.store.removeFavorite(reference: movie)
        #expect(await f.refresh.refreshCalendar().outcome == .empty)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == HomeFixture.now)
    }

    @Test func rolledBackResponseCannotPublishSuccess() async throws {
        let f = try Fixture { _, n in
            if n == 1 { return (200, Self.film) }
            return (200, #"{"id":500,"title":"Changed","release_date":"2026-12-17"}"#)
        }
        try await f.refresh.refresh(movie)
        _ = try await f.store.addToLibrary(reference: movie)
        try await f.store.database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER reject_calendar_cache BEFORE INSERT ON media_details
                BEGIN SELECT RAISE(ABORT, 'synthetic rollback'); END;
                """)
        }
        let before = try await f.store.homeSnapshot(asOf: HomeFixture.day)
        let result = await f.refresh.refreshCalendar()
        #expect(result.outcome == .failure && !result.committed && result.failures == 1)
        let after = try await f.store.homeSnapshot(asOf: HomeFixture.day)
        #expect(before == after && after.lastCalendarSuccess == nil)
        #expect(try await f.store.database.read { db in
            try Int.fetchOne(db, sql: """
                SELECT count(*) FROM calendar_refresh WHERE attempted IS NOT NULL AND succeeded IS NULL
                    AND base_revision IS NULL AND last_revision IS NULL
                """)
        } == 1)
    }

    enum Change: CaseIterable { case cancel, remove, replace, language, personal, restore, supersede }

    @Test(arguments: Change.allCases)
    func held(_ change: Change) async throws {
        let gate = DispatchSemaphore(value: 0)
        let f = try Fixture { _, n in
            if n == 1 { return (200, Self.film) }
            guard gate.wait(timeout: .now()+20) == .success else { throw URLError(.timedOut) }
            return (200, #"{"id":500,"title":"Delayed"}"#)
        }
        try await f.refresh.refresh(movie)
        _ = try await f.store.addToLibrary(reference: movie)
        let task = Task { await f.refresh.refreshCalendar() }
        defer { gate.signal() }
        while f.calls.withLock({ $0.count }) < 2 { try await Task.sleep(for: .milliseconds(5)) }
        switch change {
        case .cancel: task.cancel()
        case .remove: try f.credentials.clearToken()
        case .replace: try await f.credentials.saveValidatedToken("new.synthetic.token")
        case .language: _ = try await f.store.setLanguage(.italian)
        case .personal: _ = try await f.store.addFavorite(reference: movie)
        case .restore:
            let restore = BackupRestoreService(database: f.store.database)
            let url = try ConformanceHarnessSupport.fixture("m21-origin-v4.json")
            let plan = try await restore.prepareImport(from: url)
            let applied = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(applied.didCommitDatabaseChanges)
        case .supersede:
            let fence = try await f.store.database.captureFence(checkLanguage: true, checkRevision: true)
            let item = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
            let newer = try #require(MediaItem.PortableMetadata(aliases: item.metadata.aliases, title: ExactText("Newer")))
            try await f.store.reconcileMetadata(newer, seasons: [], expecting: fence)
        }
        gate.signal()
        let result = await task.value
        #expect(result.outcome == (change == .cancel ? CalendarResult.Outcome.cancelled : .obsolete))
        #expect(result.failures == 0)
        #expect(try await f.store.homeSnapshot().lastCalendarSuccess == nil)
        let item = try #require(try await f.store.mediaDetailsSnapshot(for: movie))
        #expect(item.metadata.title.string != "Delayed")
        if change == .personal { #expect(item.isFavorite && result.stale == 1) }
        if change == .restore {
            #expect(try await f.store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM calendar_refresh") } == 0)
        }
    }
}
