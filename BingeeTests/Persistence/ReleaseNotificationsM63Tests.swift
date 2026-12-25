import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@MainActor
struct ReleaseNotificationsM63Tests {
    nonisolated private static let zone = TimeZone(secondsFromGMT: 0)!

    @Test func civilWindowsAndDST() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = try #require(CivilDate(iso8601: "2026-03-08"))
        let today = try #require(day.adding(days: -1))
        let midnight = Date(timeIntervalSince1970: Double(today.epochDay * 86400 + 8 * 3600))
        let planned = try #require(ReleaseNotificationPolicy.plan(
            day: day, lead: 0, today: today, now: midnight, zone: zone, pending: nil))
        #expect(planned.date.timeIntervalSince1970 == Double(day.epochDay * 86400 + 16 * 3600))
        let alternate = try #require(ReleaseNotificationPolicy.plan(
            day: day, lead: 0, today: today, now: midnight, zone: Self.zone, pending: nil))
        #expect(alternate.date != planned.date)

        let late = Date(timeIntervalSince1970: Double(day.epochDay * 86400 + 12 * 3600))
        let catchUp = try #require(ReleaseNotificationPolicy.plan(
            day: day, lead: 7, today: day, now: late, zone: Self.zone, pending: nil))
        #expect(catchUp.catchUp && catchUp.remaining == 0 && catchUp.date > late)
        #expect(ReleaseNotificationPolicy.plan(day: day, lead: 7, today: day,
            now: late.addingTimeInterval(43195), zone: Self.zone, pending: nil) == nil)
        #expect(ReleaseNotificationPolicy.plan(day: day, lead: 7, today: try #require(day.adding(days: 1)),
            now: late.addingTimeInterval(86400), zone: Self.zone, pending: nil) == nil)
        #expect(ReleaseNotificationPolicy.plan(day: try #require(day.adding(days: 8)), lead: 7,
            today: day, now: late, zone: Self.zone, pending: nil) == nil)
        let skipped = try #require(CivilDate(iso8601: "2011-12-30"))
        let apia = try #require(TimeZone(identifier: "Pacific/Apia"))
        #expect(ReleaseNotificationPolicy.plan(day: skipped, lead: 0, today: skipped,
            now: Date(timeIntervalSince1970: Double(skipped.epochDay * 86400)), zone: apia, pending: nil) == nil)
    }

    @Test func authorizationIsContextualAndDisableCancelsOnlyOwnedRequests() async throws {
        let harness = try await Harness()
        harness.center.access = .init(authorization: .undetermined)
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.permissionRequests == 0)
        #expect(harness.center.requests.isEmpty)

        harness.settings.localNotificationsEnabled = true
        await harness.scheduler.requestAuthorization()
        #expect(harness.center.permissionRequests == 1)
        #expect(harness.center.requests.count == 7)
        let requests = harness.center.added
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.added == requests)

        harness.center.access = .init(authorization: .denied)
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests.isEmpty)
        await harness.scheduler.requestAuthorization()
        #expect(harness.center.permissionRequests == 1)

        harness.center.access = .init(authorization: .provisional)
        #expect(await harness.scheduler.enqueue().value)
        #expect(!harness.center.requests.isEmpty)
        #expect(harness.center.requests.values.allSatisfy { !$0.sound })
        harness.settings.localNotificationsEnabled = false
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests.isEmpty)
        #expect(harness.center.removed.allSatisfy { $0.hasPrefix(ReleaseNotificationRequest.prefix) })
    }

    @Test func offlineEligibilityAndSpoilersUseCanonicalEvents() async throws {
        let harness = try await Harness()
        #expect(await harness.scheduler.enqueue().value)
        let original = harness.center.requests
        #expect(original.values.contains { $0.body.contains("First Snow") })
        #expect(original.values.contains { $0.title == "Movie release" })
        #expect(original.values.contains { $0.title == "Season premiere" })

        try await harness.db.write { db in
            try db.execute(sql: """
                UPDATE portable_preferences SET hide_spoilers=1, language='ITALIAN';
                DELETE FROM library_membership WHERE media_id=4;
                INSERT INTO abandoned_series(media_id) VALUES (2);
                INSERT INTO favorites(media_id) VALUES (4);
                """)
        }
        try await harness.tracking.setNotificationPreferences(leadDays: .one)
        #expect(await harness.scheduler.enqueue().value)
        let updated = harness.center.requests
        #expect(updated.values.contains { $0.title == "Messa in onda dell’episodio" })
        #expect(!updated.values.contains { $0.body.contains("First Snow") || $0.body.contains("After the Tide")
            || $0.body.contains("The Night Ferry") })
        #expect(Set(original.keys).isDisjoint(with: updated.keys))
        #expect(updated.values.allSatisfy { $0.payload.count == 4 })
        var center = harness.tracking.observeReleaseCenter().makeAsyncIterator()
        let centerSnapshot = try await center.next()
        #expect(centerSnapshot?.grouped.values.flatMap { $0 }.allSatisfy { $0.eventKind != .movieRelease } == true)
        let home = try await harness.tracking.homeSnapshot()
        #expect(home.events.contains { $0.title == "After the Tide" })
        #expect(home.events.count > home.upcoming.count + home.available.count)
    }

    @Test func aliasChangeAndDismissedDeliveryNeverReplay() async throws {
        let harness = try await Harness()
        #expect(await harness.scheduler.enqueue().value)
        let movie = try #require(harness.center.requests.values.first { $0.payload["id"] == "10" })
        try await harness.db.write { db in
            try db.execute(sql: """
                DELETE FROM media_aliases WHERE kind='MOVIE' AND external_id=10;
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB','MOVIE',3,3,0);
                """)
        }
        // The first pass already recorded aliases 10 and 11. The second keeps the same request ID through alias 11.
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests[movie.id]?.payload["id"] == "3")
        harness.center.requests[movie.id] = nil
        let adds = harness.center.added
        #expect(await harness.scheduler.enqueue().value)
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.added == adds)
        let state = try await harness.db.read { db in
            try String.fetchOne(db, sql: "SELECT state FROM release_notification_ledger WHERE request_id=?", arguments: [movie.id])
        }
        #expect(state == "ambiguous")
    }

    @Test func observedDeliveryStaysTerminalAndChangedDateCreatesNewIdentity() async throws {
        let harness = try await Harness()
        #expect(await harness.scheduler.enqueue().value)
        let old = try #require(harness.center.requests.values.first { $0.payload["id"] == "10" })
        harness.center.requests[old.id] = nil
        harness.center.observed[old.id] = Date(timeIntervalSince1970: Double(HomeFixture.now.epochSeconds))
        #expect(await harness.scheduler.enqueue().value)
        harness.center.observed = [:]
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests[old.id] == nil)
        #expect(try await harness.db.read { db in
            try String.fetchOne(db, sql: "SELECT state FROM release_notification_ledger WHERE request_id=?", arguments: [old.id])
        } == "delivered")

        try await harness.db.write { db in
            try db.execute(sql: "UPDATE release_events SET event_day=event_day+1 WHERE media_id=3")
        }
        #expect(await harness.scheduler.enqueue().value)
        let updated = try #require(harness.center.requests.values.first { $0.payload["id"] == "10" })
        #expect(updated.id != old.id && updated.date > old.date)
    }

    @Test func expiredClaimsAndLostAcknowledgement() async throws {
        let harness = try await Harness()
        let id = ReleaseNotificationRequest.prefix + "synthetic-claim"
        let stamp = Double(HomeFixture.now.epochSeconds)
        try await harness.db.write { db in
            let first = try ReleaseNotificationLedger.claim(db, id: id, keys: ["claim"], token: "first", now: stamp, catchUp: false)
            let early = try ReleaseNotificationLedger.claim(db, id: id, keys: ["claim"], token: "second", now: stamp + 299, catchUp: false)
            let expired = try ReleaseNotificationLedger.claim(db, id: id, keys: ["claim"], token: "second", now: stamp + 300, catchUp: false)
            let wrongOwner = try ReleaseNotificationLedger.complete(db, id: id, token: "first", state: .accepted, now: stamp + 301)
            let currentOwner = try ReleaseNotificationLedger.complete(db, id: id, token: "second", state: .accepted, now: stamp + 301)
            #expect(first && !early && expired && !wrongOwner && currentOwner)
        }

        #expect(await harness.scheduler.enqueue().value)
        let item = try #require(harness.center.requests.values.first)
        try await harness.db.write { db in
            try db.execute(sql: """
                UPDATE release_notification_ledger SET state='submitting', token='lost', expires=?
                WHERE request_id=?
                """, arguments: [stamp - 1, item.id])
        }
        let adds = harness.center.added
        let restarted = harness.makeScheduler()
        #expect(await restarted.enqueue().value)
        #expect(harness.center.added == adds)
        #expect(harness.center.requests[item.id] == item)
        #expect(try await harness.db.read { db in
            try String.fetchOne(db, sql: "SELECT state FROM release_notification_ledger WHERE request_id=?", arguments: [item.id])
        } == "pending")
    }

    @Test func acknowledgementWriteFailureAndDiskReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("bingee.sqlite")
        let morning = HomeFixture.now.adding(seconds: -5 * 3600)!
        let clock = OSAllocatedUnfairLock(initialState: morning)
        let harness = try await Harness(database: AppDatabase.makeDatabase(at: url), clock: { clock.withLock { $0 } })
        let prefix = ReleaseNotificationRequest.prefix
        let stamp = morning.epochSeconds
        try await harness.db.write { db in
            try db.execute(sql: """
                INSERT INTO release_notification_ledger(request_id,state,updated,catch_up)
                VALUES (?,'delivered',?,0), (?,'ambiguous',?,0);
                CREATE TRIGGER reject_acceptance BEFORE UPDATE ON release_notification_ledger
                WHEN NEW.state='accepted'
                BEGIN SELECT RAISE(ABORT,'synthetic lost acknowledgement'); END;
                """, arguments: [prefix + "old", stamp - 30 * 86400 - 1,
                                  prefix + "retained", stamp + 300 - 30 * 86400])
        }
        #expect(!(await harness.scheduler.enqueue().value))
        let accepted = try #require(harness.center.requests.values.first)
        #expect(harness.center.added == 1)
        #expect(try await harness.db.read { db in
            try String.fetchOne(db, sql: "SELECT state FROM release_notification_ledger WHERE request_id=?",
                                arguments: [accepted.id])
        } == "submitting")
        try harness.db.close()

        clock.withLock { $0 = $0.adding(seconds: 300)! }
        let reopened = try AppDatabase.makeDatabase(at: url)
        defer { try? reopened.close() }
        try await reopened.write { db in try db.execute(sql: "DROP TRIGGER reject_acceptance") }
        let restarted = ReleaseNotificationCoordinator(database: reopened, settings: harness.settings, center: harness.center,
                                                        clock: { clock.withLock { $0 } }, timeZone: { Self.zone })
        let first = restarted.enqueue()
        let duplicate = restarted.enqueue()
        #expect(await first.value)
        #expect(await duplicate.value)
        #expect(harness.center.requests[accepted.id] == accepted)
        #expect(harness.center.added == harness.center.requests.count)
        try await reopened.read { db in
            let query = "SELECT state FROM release_notification_ledger WHERE request_id=?"
            let recovered = try String.fetchOne(db, sql: query, arguments: [accepted.id])
            let retained = try String.fetchOne(db, sql: query, arguments: [prefix + "retained"])
            let expired = try String.fetchOne(db, sql: query, arguments: [prefix + "old"])
            #expect(recovered == "pending")
            #expect(retained == "ambiguous")
            #expect(expired == nil)
        }
        clock.withLock { $0 = $0.adding(seconds: 1)! }
        #expect(await restarted.enqueue().value)
        #expect(try await reopened.read { db in
            try String.fetchOne(db, sql: "SELECT state FROM release_notification_ledger WHERE request_id=?",
                                arguments: [prefix + "retained"])
        } == nil)
    }

    @Test func adapterReschedulesAllLeadTimesAndCalendarChanges() async throws {
        let now = HomeFixture.now.adding(seconds: -5 * 3600)!
        let clock = OSAllocatedUnfairLock(initialState: now)
        let zone = OSAllocatedUnfairLock(initialState: Self.zone)
        let harness = try await Harness(clock: { clock.withLock { $0 } }, timeZone: { zone.withLock { $0 } })
        let release = HomeFixture.day.epochDay + 7
        try await harness.db.write { db in
            try db.execute(sql: """
                UPDATE media SET release_day=? WHERE id=3;
                UPDATE release_events SET event_day=? WHERE media_id=3
                """, arguments: [release, release])
        }
        var old: ReleaseNotificationRequest?
        for lead in PortablePreferences.NotificationLeadDays.allCases {
            try await harness.tracking.setNotificationPreferences(leadDays: lead)
            #expect(await harness.scheduler.enqueue().value)
            let item = try #require(harness.center.requests.values.first { $0.payload["id"] == "10" })
            #expect(item.date.timeIntervalSince1970 == Double((release - Int64(lead.rawValue)) * 86400 + 9 * 3600))
            if let old {
                #expect(item.id != old.id && harness.center.requests[old.id] == nil)
            }
            old = item
        }
        let previous = try #require(old)
        zone.withLock { $0 = TimeZone(identifier: "America/Los_Angeles")! }
        harness.scheduler.calendarChanged()
        #expect(await harness.scheduler.enqueue().value)
        // The release is now eight civil days out and lies outside the candidate horizon.
        #expect(harness.center.requests[previous.id] == nil)
        clock.withLock { $0 = now.adding(seconds: 2 * 3600)! }
        harness.scheduler.calendarChanged()
        #expect(await harness.scheduler.enqueue().value)
        let moved = try #require(harness.center.requests[previous.id])
        #expect(moved.date == previous.date.addingTimeInterval(8 * 3600))
        #expect(moved.zone == "America/Los_Angeles")
    }

    @Test func partialFailuresLimitsAndStaleWriteCompensation() async throws {
        let harness = try await Harness()
        try await harness.db.write { db in
            let day = HomeFixture.day.epochDay + 4
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 1000 UNION ALL SELECT i+1 FROM n WHERE i<1249)
                INSERT INTO media(id,kind,title,release_day) SELECT i,'MOVIE',CAST('Synthetic ' || i AS BLOB),? FROM n;
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) SELECT 'TMDB','MOVIE',id,id,0 FROM media WHERE id>=1000;
                INSERT INTO library_membership SELECT id,0,0 FROM media WHERE id>=1000;
                INSERT INTO release_events(media_id,event_type,event_day)
                    SELECT id,'MOVIE_RELEASE',release_day FROM media WHERE id>=1000;
                """, arguments: [day])
        }
        #expect(try await harness.db.read { db in
            try PersonalTrackingStore.notificationCandidates(db, today: HomeFixture.day,
                preferences: PortableStore.preferences(db)).count
        } == 200)
        harness.center.failNext = true
        #expect(!(await harness.scheduler.enqueue().value))
        #expect(harness.center.requests.count == 59)
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests.count == 60)

        harness.center.onAdd = {
            _ = try? await harness.tracking.setNotificationPreferences(movieReleases: false)
        }
        _ = try await harness.tracking.setNotificationPreferences(leadDays: .three)
        #expect(await harness.scheduler.enqueue().value)
        #expect(harness.center.requests.values.allSatisfy { $0.payload["kind"] == "SERIES" })
    }

    @Test func restoreFailureKeepsSchedulesAndPostCommitFailureKeepsRestoredFacts() async throws {
        let target = try await Harness()
        let source = try await Harness()
        try await source.db.write { db in
            try db.execute(sql: "UPDATE media SET release_day = release_day + 1 WHERE id = 6")
        }
        let sourceExport = BackupExportService(database: source.db, clock: { HomeFixture.now })
        let bytes = try await sourceExport.testExport().data
        #expect(await target.scheduler.enqueue().value)
        let pendingBefore = target.center.requests
        let technicalBefore = try await target.db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM release_notification_ledger ORDER BY request_id")
                .map(\.description)
        }
        let failingRestore = BackupRestoreService(database: target.db, postCommitHandler: target.scheduler,
            faultInjector: RestoreFaultInjector { stage, _ in
                if stage == .duringPersonalFactInsertion { throw ReleaseNotificationError.schedulingIncomplete }
            })
        let doomed = try await failingRestore.prepareImport(data: bytes)
        await #expect(throws: BackupRestoreFailure.self) {
            _ = try await failingRestore.applyRestore(plan: doomed, confirmation: .confirmReplaceAllPortableData(for: doomed))
        }
        #expect(target.center.requests == pendingBefore)
        #expect(try await target.db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM release_notification_ledger ORDER BY request_id").map(\.description)
        } == technicalBefore)

        let restore = BackupRestoreService(database: target.db, postCommitHandler: target.scheduler)
        let plan = try await restore.prepareImport(data: bytes)
        let local = try await target.tracking.portablePreferences()
        target.center.failNext = true
        let result = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        guard case .committedWithPostCommitFailure(let summary, _) = result else {
            Issue.record("Expected committedWithPostCommitFailure after injected post-commit scheduling error")
            return
        }
        #expect(!target.center.failNext)
        #expect(target.scheduler.schedulingFailed)
        #expect(summary.preferences == local)
        #expect(target.settings.localNotificationsEnabled)
        #expect(target.center.permissionRequests == 0)
        let exported = try await BackupExportService(database: target.db, clock: { HomeFixture.now }).testExport()
        #expect(exported.data == bytes)
        #expect(summary.reconstructedReleaseEventCount > 0)
        // Unchanged full release dates retain their identity, while the changed movie failed post-commit and recovers on retry.
        #expect(target.center.requests.count == 3)
        #expect(target.center.requests.values.allSatisfy { $0.payload["kind"] == "MOVIE" })
        #expect(await target.scheduler.enqueue().value)
        #expect(!target.scheduler.schedulingFailed)
        #expect(target.center.requests.count == 4)
        #expect(target.center.requests.values.allSatisfy { $0.payload["kind"] == "MOVIE" })
    }

    @Test func linksResolveQualifiedTargetsAndDeduplicateColdAndWarmCallbacks() async throws {
        let harness = try await Harness()
        let inbox = ReleaseNotificationInbox()
        let id = ReleaseNotificationRequest.prefix + "tap"
        let link = try #require(ReleaseNotificationLink(["v": "1", "source": "TMDB", "kind": "MOVIE", "id": "10"]))
        #expect(ReleaseNotificationLink(["v": "2", "source": "TMDB", "kind": "MOVIE", "id": "10"]) == nil)
        #expect(ReleaseNotificationLink(["v": "1", "source": "TMDB", "kind": "MOVIE", "id": "010"]) == nil)
        inbox.receive(id: id, link: link)
        let cold = try #require(inbox.next)
        let destination = try #require(try await harness.tracking.notificationDestination(link))
        #expect(destination.0 == .title(link.reference, "Paper Satellites"))
        let export = BackupExportService(database: harness.db, clock: { HomeFixture.now })
        let before = try await export.testExport().data
        inbox.consume(cold)
        inbox.receive(id: id, link: link)
        #expect(inbox.next == nil)
        inbox.receive(id: id + "2", link: link)
        #expect(inbox.next?.link == link)
        inbox.consume(try #require(inbox.next))
        let series = try #require(ReleaseNotificationLink(["v": "1", "source": "TMDB", "kind": "SERIES", "id": "91"]))
        inbox.receive(id: id + "3", link: series)
        let seriesTap = try #require(inbox.next)
        let seriesLink = try #require(seriesTap.link)
        #expect(try await harness.tracking.notificationDestination(seriesLink)?.0 == .title(series.reference, "Northbound"))
        inbox.consume(seriesTap)
        inbox.receive(id: id + "4", link: nil)
        #expect(inbox.next?.id == id + "4" && inbox.next?.link == nil)
        #expect(try await export.testExport().data == before)
        try await harness.db.write { db in
            try db.execute(sql: "DELETE FROM library_membership WHERE media_id=3")
        }
        #expect(try await harness.tracking.notificationDestination(link) == nil)
    }

    @MainActor
    private final class Harness {
        let db: AppDatabase
        let settings: AppSettingsStore
        let center = FakeCenter()
        let tracking: PersonalTrackingStore
        let clock: @Sendable () -> PortableInstant
        let timeZone: @Sendable () -> TimeZone
        lazy var scheduler = makeScheduler()

        init(database: AppDatabase? = nil, clock: @escaping @Sendable () -> PortableInstant = { HomeFixture.now },
             timeZone: @escaping @Sendable () -> TimeZone = { ReleaseNotificationsM63Tests.zone }) async throws {
            db = try database ?? AppDatabase.makeDatabase(inMemory: true)
            self.clock = clock
            self.timeZone = timeZone
            let suite = "M63." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defaults.removePersistentDomain(forName: suite)
            settings = AppSettingsStore(defaults: defaults)
            settings.localNotificationsEnabled = true
            tracking = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { Self.zone })
            try await HomeFixture.seed(db)
            try await db.write { db in
                let today = HomeFixture.day.epochDay
                try db.execute(sql: """
                    UPDATE release_events SET event_day=? WHERE event_type='SEASON_PREMIERE' AND media_id=1;
                    UPDATE release_events SET event_day=? WHERE event_type='EPISODE_AIRING' AND episode_id=13;
                    DELETE FROM media_aliases WHERE kind='MOVIE' AND external_id=3;
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB','MOVIE',10,3,0), ('TMDB','MOVIE',11,3,1);
                    """, arguments: [today + 1, today + 2])
            }
            _ = try await tracking.setNotificationPreferences(movieReleases: true, seasonPremieres: true,
                                                               episodeAirings: true, leadDays: .sameDay)
        }

        nonisolated static var zone: TimeZone { TimeZone(secondsFromGMT: 0)! }

        func makeScheduler() -> ReleaseNotificationCoordinator {
            ReleaseNotificationCoordinator(database: db, settings: settings, center: center,
                clock: clock, timeZone: timeZone)
        }
    }

    @MainActor
    final class FakeCenter: ReleaseNotificationCenter {
        var access = ReleaseNotificationPermission(authorization: .authorized, sound: true)
        var requests: [String: ReleaseNotificationRequest] = [:]
        var observed: [String: Date] = [:]
        var removed: [String] = []
        var added = 0
        var permissionRequests = 0
        var failNext = false
        var onAdd: (() async -> Void)?

        func permission() async -> ReleaseNotificationPermission { access }
        func requestAuthorization(provisional: Bool) async throws {
            permissionRequests += 1
            access = .init(authorization: provisional ? .provisional : .authorized, sound: !provisional)
        }
        func pending() async -> [PendingReleaseNotification] { requests.values.map { .init(id: $0.id, request: $0) } }
        func delivered() async -> [String: Date] { observed }
        func add(_ request: ReleaseNotificationRequest) async throws {
            if failNext {
                failNext = false
                throw ReleaseNotificationError.schedulingIncomplete
            }
            added += 1
            requests[request.id] = request
            if let action = onAdd {
                onAdd = nil
                await action()
            }
        }
        func remove(_ ids: [String]) {
            removed += ids
            for id in ids { requests[id] = nil }
        }
    }
}
