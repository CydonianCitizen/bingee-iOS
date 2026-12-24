#if DEBUG
import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct ReleaseCalendarM61Tests {
    @Test func sealedCalendar() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let now = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!
        let zone = TimeZone(identifier: "Europe/Rome")!
        let store = PersonalTrackingStore(database: db, clock: { now }, timeZone: { zone })
        let root = try ConformanceHarnessSupport.repositoryRoot().appendingPathComponent("ios-bootstrap-v2/backup")
        let data = try Data(contentsOf: root.appendingPathComponent("expected/parity-projection.json"))
        let expected = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        _ = try await store.setLanguage(.italian)
        let service = BackupRestoreService(database: db)
        let plan = try await service.prepareImport(from: ConformanceHarnessSupport.parity)
        var stream = store.observeReleaseCenter().makeAsyncIterator()
        let before = try #require(await stream.next())
        #expect(!before.followed)
        let result = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(result.didCommitDatabaseChanges)
        let offline = try #require(await stream.next())
        #expect(offline.grouped.isEmpty)
        try await ConformanceHarnessSupport.enrich(db)
        let after = try #require(await stream.next())
        #expect(after.generation != before.generation && after.language == .italian)
        let home = try await store.homeSnapshot()
        let item = try #require(home.upcoming.first { $0.episode?.identifier.canonical.string == "311" })
        #expect(try await store.isSeriesAbandoned(for: item.media))
        #expect(try await store.validRelease(item, generation: after.generation, center: false))
        #expect(try await !store.validRelease(item, generation: before.generation, center: false))
        #expect(try await !store.validRelease(item, generation: after.generation, center: true))
        let actual: NSDictionary = [
            "homeIncludes": ["episodeExternalId": item.episode!.identifier.canonical.string, "civilDate": item.date.iso8601],
            "centerEventCount": after.grouped.values.flatMap { $0 }.count,
            "centerExcludedAbandonedSeriesExternalId": item.media.identifier.canonical.string
        ]
        #expect(actual == expected["calendar"] as? NSDictionary)
    }

    @Test func groupsAliasesSpoilersAndLifecycle() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let zone = OSAllocatedUnfairLock(initialState: HomeFixture.zone)
        let clock = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let store = PersonalTrackingStore(database: db, clock: { clock.withLock { $0 } }, timeZone: { zone.withLock { $0 } })
        try await HomeFixture.seed(db)
        let day = HomeFixture.day.epochDay
        try await db.write { db in
            for (id, offset) in [10: -31, 11: -30, 12: -8, 13: 0, 20: -7, 21: -1, 22: 30, 23: 31] {
                try db.execute(sql: "UPDATE release_events SET event_day=? WHERE episode_id=?", arguments: [day + Int64(offset),id])
            }
            try db.execute(sql: "UPDATE release_events SET event_day=? WHERE event_type='SEASON_PREMIERE'", arguments: [day])
        }
        var center = store.observeReleaseCenter().makeAsyncIterator()
        var home = store.observeHome().makeAsyncIterator()
        let first = try #require(await center.next())
        let summary = try #require(await home.next())
        #expect(first.sections == [.upcoming, .today, .week, .earlier])
        #expect(first.sections.map { first.grouped[$0]!.map { $0.date.epochDay - day } } == [[30],[0,0,0],[-1,-7],[-8,-30]])
        #expect(first.grouped[.today]?.map(\.title) == ["After the Tide", "Northbound", "Northbound"])
        #expect(summary.rows(.today, all: true).count == 3)
        #expect(summary.rows(.today, all: false).count == 2)
        let item = try #require(summary.available.first)
        #expect(item.eventKind == .episodeAiring && item.episodeCode == "S1 E4")
        #expect(item.visibleSubject(hideSpoilers: true) == nil)
        #expect(item.visibleSubject(hideSpoilers: false) == "First Snow")
        #expect(summary.events.contains { $0.date.epochDay == day + 31 })
        #expect(Set(summary.events.map(\.id)).count == summary.events.count)
        #expect(try await store.validRelease(item, generation: first.generation, center: true))
        zone.withLock { $0 = TimeZone(identifier: "Europe/Rome")! }
        store.refreshProjections()
        let zoned = try #require(await center.next())
        let zonedHome = try #require(await home.next())
        #expect(zoned.today == first.today && zoned.zoneID != first.zoneID)
        #expect(zonedHome.zoneID == zoned.zoneID)
        clock.withLock { $0 = PortableInstant(epochSeconds: HomeFixture.now.epochSeconds + 86400, nanoseconds: 0)! }
        store.refreshProjections()
        let tomorrow = try #require(await center.next())
        #expect(tomorrow.today.epochDay == day + 1)
        _ = try await store.abandonSeries(reference: item.media)
        let abandoned = try #require(await center.next())
        #expect(abandoned.grouped.values.flatMap { $0 }.allSatisfy { $0.media != item.media })
        #expect(try await store.homeSnapshot().events.contains { $0.id == item.id })
        _ = try await store.resumeSeries(reference: item.media)
        let resumed = try #require(await center.next())
        #expect(resumed.grouped.values.flatMap { $0 }.contains { $0.id == item.id })
        try await db.write { try $0.execute(sql: "DELETE FROM release_events") }
        let empty = try #require(await center.next())
        #expect(empty.followed && empty.sections.isEmpty)
    }

    @Test func directMembershipPreservesPrimaryWhenAddingAlias() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let movie = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "99")!)
        let alias = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "11")!)
        let original = try #require(MediaItem.PortableMetadata(
            aliases: MediaAliases([movie])!, title: ExactText("Winter"), releaseDate: HomeFixture.day))
        let added = try await store.addToLibrary(metadata: original)
        let first = try #require(try await store.homeSnapshot().events.first)
        #expect(first.id == .movieRelease(media: added.localID))
        let updated = try #require(MediaItem.PortableMetadata(
            aliases: MediaAliases([movie, alias])!, title: ExactText("Winter"), releaseDate: HomeFixture.day.adding(days: 45)))
        let repeated = try await store.addToLibrary(metadata: updated)
        let home = try await store.homeSnapshot()
        #expect(repeated.localID == added.localID && home.events.map(\.id) == [first.id])
        #expect(home.upcoming.first?.media == movie)
        #expect(try await store.essentialDetails(for: alias)?.0.aliases.primary == movie)
        #expect(try await !store.validRelease(first, generation: home.restoreGeneration, center: false))
        _ = try await store.addFavorite(reference: movie)
        _ = try await store.removeFromLibrary(reference: alias)
        #expect(try await store.homeSnapshot().events.isEmpty)
        #expect(try await store.favorite(for: alias) != nil)
        #expect(try await store.essentialDetails(for: movie)?.0.aliases.references.count == 2)
    }

    @Test func readFailureAndPartialRefresh() async throws {
        let fixture = try MetadataRefreshM43Tests.Fixture(clock: { HomeFixture.now }) { path, _ in
            if path == "/3/tv/1" { return (200, #"{"id":1,"name":"Northbound"}"#) }
            return (503, "{}")
        }
        let store = fixture.store
        try await HomeFixture.seed(store.database)
        func readCenter() async throws -> ReleaseCenterSnapshot {
            var stream = store.observeReleaseCenter().makeAsyncIterator()
            return try #require(await stream.next())
        }
        let original = try await readCenter()
        let result = await fixture.refresh.refreshCalendar()
        #expect(result.outcome == .partial)
        let retained = try await readCenter()
        #expect(retained.grouped == original.grouped)
        try await store.database.write { db in
            try db.execute(sql: "DROP TABLE release_events")
        }
        await #expect(throws: DatabaseError.self) { _ = try await readCenter() }
    }

    @Test func providerDatesAndQualifiedCollision() async throws {
        let fixture = try MetadataRefreshM43Tests.Fixture(clock: { HomeFixture.now }) { path, n in
            let field = ["\"2026-12-14\"", "\"2026-12-16\"", "", "null"][n-1]
            let air = field.isEmpty ? "" : ",\"air_date\":" + field
            if path.contains("/movie/") {
                return (200, "{\"id\":500,\"title\":\"Film\"" + air.replacingOccurrences(of: "air_date", with: "release_date") + "}")
            }
            if path.contains("/season/") {
                return (200, #"{"id":51,"season_number":1"# + air + #","episodes":[{"id":511,"season_number":1,"episode_number":1,"name":"Arrival""# + air + "}]}")
            }
            return (200, #"{"id":500,"name":"Series","seasons":[{"id":51,"season_number":1,"episode_count":1}]}"#)
        }
        let store = fixture.store
        let identifier = ExternalIdentifier(provider: .tmdb, literal: "500")!
        let movie = MediaReference(kind: .movie, identifier: identifier)
        let series = MediaReference(kind: .tvSeries, identifier: identifier)
        try await fixture.refresh.refresh(series)
        _ = try await store.addFavorite(reference: series)
        var ids = Set<HomeRelease.ID>()
        for i in 0..<4 {
            try await fixture.refresh.refresh(movie, force: true)
            try await fixture.refresh.refresh(series, season: SeasonNumber(1)!, force: true)
            if i == 0 {
                #expect(try await store.homeSnapshot().events.isEmpty)
                _ = try await store.addToLibrary(reference: series)
                _ = try await store.addToLibrary(reference: movie)
            }
            let events = try await store.homeSnapshot().events
            if i == 3 {
                #expect(events.count == 1)
                #expect(events.first?.eventKind == .movieRelease)
                #expect(events.first?.date == HomeFixture.day.adding(days: 2))
                break
            }
            if i == 0 { ids = Set(events.map(\.id)) }
            #expect(events.count == 3 && ids.count == 3 && Set(events.map(\.id)) == ids)
            #expect(events.allSatisfy { $0.date == HomeFixture.day.adding(days: i == 0 ? 0 : 2) })
        }
    }
}
#endif
