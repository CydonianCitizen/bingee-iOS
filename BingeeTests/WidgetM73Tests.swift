import Combine
import GRDB
import Foundation
import Testing
@testable import Bingee

@MainActor
struct WidgetM73Tests {
    @Test(.timeLimit(.minutes(1)))
    func backgroundArtworkNotificationReachesWidgetSubscriberOnMainThread() async {
        let center = NotificationCenter()
        let (delivery, continuation) = AsyncStream<Bool>.makeStream()
        let subscription = ProjectionLifecycle.artworkChanges(in: center).sink { @Sendable _ in
            continuation.yield(Thread.isMainThread)
            continuation.finish()
        }
        defer { subscription.cancel() }
        DispatchQueue.global().async {
            center.post(name: ArtworkService.didCacheArtwork, object: nil)
        }
        for await onMainThread in delivery {
            #expect(onMainThread)
        }
    }

    private static let date = Date(timeIntervalSince1970: Double(HomeFixture.now.epochSeconds))

    private func store(_ database: AppDatabase) -> PersonalTrackingStore {
        PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
    }

    @Test func projectionUsesFullCalendarAndOmitsHiddenEpisodeMetadata() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let store = store(database)
        let empty = WidgetProjection(home: try await store.homeSnapshot(), publishedAt: Self.date)
        #expect(empty.isValid)
        #expect(empty.content.watching == nil && empty.content.releases.isEmpty)

        try await HomeFixture.seed(database)
        try await database.write { db in
            try db.execute(sql: """
                UPDATE release_events SET event_day = ? WHERE season_id = 1 AND episode_id IS NULL;
                UPDATE release_events SET event_day = ? WHERE episode_id = 14;
                DELETE FROM library_membership WHERE media_id = 2;
                UPDATE portable_preferences SET hide_spoilers = 1;
                """, arguments: [HomeFixture.day.epochDay, HomeFixture.day.epochDay])
        }
        let home = try await store.homeSnapshot()
        let projection = WidgetProjection(home: home, publishedAt: Self.date)
        let watching = try #require(projection.content.watching)
        #expect(projection.isValid)
        #expect(watching.title == "Northbound")
        #expect(watching.target.episodeID == home.watching.entries.first.flatMap {
            Int64($0.nextEpisode.reference.identifier.canonical.string)
        })
        #expect(watching.episodeTitle == nil)
        #expect(projection.content.releases.map(\.title) == ["Northbound", "Northbound"])
        #expect(projection.content.releases.first?.target.episodeID != nil)
        #expect(projection.content.releases.last?.target.episodeID == nil)
        let encoded = String(decoding: try JSONEncoder().encode(projection), as: UTF8.self)
        for excluded in ["The Crossing", "Signal Fires", "Shoreline", "token", "history", "stillURL", "posterURL"] {
            #expect(!encoded.contains(excluded))
        }
        let expiration = try #require(projection.expiration)
        #expect(expiration.timeIntervalSince(Self.date) == 43_200)
        #expect(projection.isCurrent(at: expiration.addingTimeInterval(-1), zone: HomeFixture.zone))
        #expect(!projection.isCurrent(at: expiration, zone: HomeFixture.zone))
        #expect(!projection.isCurrent(at: Self.date, zone: TimeZone(identifier: "Europe/Rome")!))
    }

    @Test func nextEpisodeSurvivesMidnightAndPastReleasesDisappear() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let base = WidgetProjection(home: try await store(database).homeSnapshot(), publishedAt: Self.date)
        let watching = try #require(base.content.watching)
        let today = base.content.civilDay
        let target = WidgetTarget(kind: .movie, mediaID: 3)
        let projection = WidgetProjection(
            generation: base.generation, revision: base.revision, publishedAt: Self.date,
            content: .init(civilDay: today, zoneID: base.content.zoneID, language: "en", hideSpoilers: false, watching: watching,
                           releases: [today, today + 2].map { .init(target: target, title: "Film", day: $0, season: nil, episode: nil) })
        )
        let dates = WidgetProjection.timelineDates(from: Self.date, zone: HomeFixture.zone)
        #expect(dates.count == 8 && dates[1] == projection.expiration)
        let days = dates.map { projection.projected(at: $0, zone: HomeFixture.zone) }
        #expect(days.allSatisfy { $0?.content.watching == watching })
        #expect(days.map { $0?.content.releases.count } == [2, 1, 1, 0, 0, 0, 0, 0])
        #expect(days[1]?.content.civilDay == today + 1)

        // Travelling keeps the content. A clock set before publication does not.
        let rome = try #require(TimeZone(identifier: "Europe/Rome"))
        #expect(projection.projected(at: Self.date, zone: rome)?.content.watching == watching)
        #expect(projection.projected(at: Self.date.addingTimeInterval(-1), zone: HomeFixture.zone) == nil)
    }

    @Test func dateFormatReachesTheWidgetAndOlderFilesStillOpen() async throws {
        let home = try await store(try AppDatabase.makeDatabase(inMemory: true)).homeSnapshot()
        let projection = WidgetProjection(home: home, publishedAt: Self.date, dateFormat: .yearMonthDay)
        #expect(projection.projected(at: Self.date, zone: HomeFixture.zone)?.content.dateFormat == .yearMonthDay)
        #expect(projection.content != WidgetProjection(home: home, publishedAt: Self.date).content)

        var older = projection
        older.content.dateFormat = nil
        let data = try JSONEncoder().encode(older)
        #expect(!String(decoding: data, as: UTF8.self).contains("dateFormat"))
        #expect(try JSONDecoder().decode(WidgetProjection.self, from: data) == older)
    }

    @Test func atomicFileRejectsInvalidAndIgnoresInterruptedStaging() async throws {
        try await withDatabaseLocation { dbURL in
            let store = store(try AppDatabase.makeDatabase(inMemory: true))
            let home = try await store.homeSnapshot()
            let projection = WidgetProjection(home: home, publishedAt: Self.date)
            let file = WidgetProjectionFile(url: dbURL.appendingPathExtension("widget"))
            #expect(file.read() == nil)
            try file.publish(projection)
            try Data("interrupted".utf8).write(to: file.stagingURL)
            #expect(file.read() == projection)
            try file.cleanInterruptedPublication()
            #expect(!FileManager.default.fileExists(atPath: file.stagingURL.path))

            try await withThrowingTaskGroup(of: Bool.self) { tasks in
                for _ in 0..<4 {
                    tasks.addTask { (0..<20).allSatisfy { _ in file.read() == projection } }
                }
                for _ in 0..<20 { try file.publish(projection) }
                for try await valid in tasks { #expect(valid) }
            }
            var invalid = projection
            invalid.version = 2
            try JSONEncoder().encode(invalid).write(to: file.url)
            #expect(file.read() == nil)
            try Data("corrupt".utf8).write(to: file.url)
            #expect(file.read() == nil)
            try Data(count: WidgetProjectionFile.byteLimit + 1).write(to: file.url)
            #expect(file.read() == nil)
            try file.invalidate()
            try file.invalidate()
        }
    }

    @Test func restoreInvalidatesAndStalePublicationCannotReturn() async throws {
        try await withDatabaseLocation { dbURL in
            let file = WidgetProjectionFile(url: dbURL.appendingPathExtension("widget"))
            let database = try AppDatabase.makeDatabase(at: dbURL)
            try await HomeFixture.seed(database)
            let store = store(database)
            _ = try await store.setLanguage(.italian)
            let publisher = WidgetPublication(file: file, reload: {})
            let before = try await store.homeSnapshot()
            await publisher.publish(before, store: store)
            let route = try #require(file.read()?.content.watching?.target)
            let link = WidgetRoute(generation: before.restoreGeneration, target: route)
            #expect(WidgetRoute(link.url) == link)
            #expect(try await store.widgetDestination(link) != nil)

            let input = Data(BackupOperationalRestoreTests.sampleV4BackupJSON(title: "Synthetic restore").utf8)
            let restore = BackupRestoreService(database: database, invalidateProjection: publisher.invalidateProjection)
            let plan = try await restore.prepareImport(data: input)
            let result = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            #expect(result.didCommitDatabaseChanges)
            #expect(file.read() == nil)
            await publisher.publish(before, store: store)
            #expect(file.read() == nil)
            #expect(try await store.widgetDestination(link) == nil)

            try database.close()
            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            let restarted = self.store(reopened)
            let fresh = try await restarted.homeSnapshot()
            await publisher.publish(fresh, store: restarted)
            #expect(file.read()?.generation == fresh.restoreGeneration)
            #expect(file.read()?.content.language == "it")
            #expect(file.read()?.content.watching == nil)
        }
    }

    @Test func failedRestoreRebuildsRetainedStateAndArtworkIsBounded() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await HomeFixture.seed(database)
            let store = store(database)
            let home = try await store.homeSnapshot()
            let file = WidgetProjectionFile(url: dbURL.appendingPathExtension("widget"))
            var projection = WidgetProjection(home: home, publishedAt: Self.date)
            projection.content.watching?.posterJPEG = Data(count: WidgetProjection.artworkLimit + 1)
            #expect(throws: CocoaError.self) { try file.publish(projection) }
            #expect(file.read() == nil)
            let publisher = WidgetPublication(file: file, reload: {})
            await publisher.publish(home, store: store)
            #expect(file.read() != nil)

            let input = Data(BackupOperationalRestoreTests.sampleV4BackupJSON(title: "Synthetic restore").utf8)
            let restore = BackupRestoreService(database: database, invalidateProjection: {
                try publisher.invalidateProjection()
                throw CocoaError(.fileWriteUnknown)
            })
            let plan = try await restore.prepareImport(data: input)
            await #expect(throws: BackupRestoreFailure.self) {
                try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            }
            #expect(file.read() == nil)
            let retained = try await store.homeSnapshot()
            #expect(retained.watching.entries.first?.title == home.watching.entries.first?.title)
            #expect(retained.mutationRevision == home.mutationRevision)
            await publisher.publish(retained, store: store)
            #expect(file.read()?.content.watching?.title == "Northbound")
            #expect(file.read()?.generation == retained.restoreGeneration)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func activationRestartsFailedAppAndWidgetObservationsOnce() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            let peer = try DatabaseQueue(path: url.path)
            defer { try? peer.close() }
            let store = store(database)
            let file = WidgetProjectionFile(url: url.appendingPathExtension("widget"))
            let reloads = AsyncStream<Void>.makeStream()
            var count = 0
            let publisher = WidgetPublication(file: file, reload: {
                count += 1
                reloads.continuation.yield()
            }, pause: {})
            let app = ObservationRestart(), widget = ObservationRestart()
            try await peer.write { try $0.execute(sql: "ALTER TABLE portable_preferences RENAME TO unavailable") }
            await app.run {
                do {
                    for try await _ in store.observePortablePreferences() { Issue.record("Expected read failure"); break }
                } catch { }
            }
            await widget.run { await publisher.observe(store) }
            try await peer.write { try $0.execute(sql: "ALTER TABLE unavailable RENAME TO portable_preferences") }
            for _ in 0..<4 { app.activate(); widget.activate() }
            #expect(app.attempt == 1 && widget.attempt == 1)
            let languages = AsyncStream<PortablePreferences.Language>.makeStream()
            let preferences = Task {
                await app.run {
                    do {
                        for try await value in store.observePortablePreferences() { languages.continuation.yield(value.language) }
                    } catch { if !Task.isCancelled { Issue.record(error) } }
                }
            }
            let publication = Task { await widget.run { await publisher.observe(store) } }
            defer { preferences.cancel(); publication.cancel() }
            var updates = languages.stream.makeAsyncIterator()
            var timelines = reloads.stream.makeAsyncIterator()
            #expect(await updates.next() == .english)
            _ = await timelines.next()
            for _ in 0..<4 { app.activate(); widget.activate() }
            #expect(app.attempt == 1 && widget.attempt == 1)
            _ = try await store.setLanguage(.italian)
            #expect(await updates.next() == .italian)
            _ = await timelines.next()
            #expect(file.read()?.content.language == "it")
            #expect(count == 2)
            preferences.cancel()
            publication.cancel()
            await preferences.value
            await publication.value
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func invalidationReloadsAndFailedPublicationRetriesCurrentSnapshot() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(inMemory: true)
            let store = store(db)
            let directory = url.appendingPathExtension("cache")
            let file = WidgetProjectionFile(url: directory.appending(path: "widget"))
            let reloads = AsyncStream<Void>.makeStream()
            let publisher = WidgetPublication(file: file, reload: { reloads.continuation.yield() }, pause: {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            })
            var iterator = reloads.stream.makeAsyncIterator()
            try publisher.invalidateProjection()
            _ = await iterator.next()
            #expect(file.read() == nil)
            await publisher.publish(try await store.homeSnapshot(request: .widget), store: store)
            _ = await iterator.next()
            #expect(file.read()?.content.language == "en")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func relaunchRepeatsTheReloadLostWhenTheAppClosed() async throws {
        try await withDatabaseLocation { url in
            let database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            try await HomeFixture.seed(database)
            let store = store(database)
            let file = WidgetProjectionFile(url: url.appendingPathExtension("widget"))
            let home = try await store.homeSnapshot(request: .widget)

            let closed = WidgetPublication(file: file, reload: { Issue.record("The app closed before the reload") },
                                           pause: { throw CancellationError() })
            await closed.publish(home, store: store)
            let written = try #require(file.read())

            let reloads = AsyncStream<Void>.makeStream()
            var count = 0
            let relaunched = WidgetPublication(file: file, reload: {
                count += 1
                reloads.continuation.yield()
            }, pause: {})
            for _ in 0..<3 { await relaunched.publish(home, store: store) }
            var iterator = reloads.stream.makeAsyncIterator()
            _ = await iterator.next()
            #expect(count == 1)
            #expect(file.read()?.publishedAt == written.publishedAt)
        }
    }

    @Test func reloadRequestsCoalesce() async {
        let file = WidgetProjectionFile(url: URL.temporaryDirectory.appendingPathComponent("unused-widget-fixture"))
        let events = AsyncStream<Void>.makeStream()
        var reloadCount = 0
        let publisher = WidgetPublication(file: file, reload: {
            reloadCount += 1
            events.continuation.yield(())
        }, pause: {})
        for _ in 0..<20 { publisher.requestReload() }
        var iterator = events.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(reloadCount == 1)
        publisher.requestReload()
        _ = await iterator.next()
        #expect(reloadCount == 2)
        events.continuation.finish()
    }

    @Test func exactEpisodeRouteAndDuplicateCallbacksDoNotTrack() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seed(database)
        let store = store(database)
        let home = try await store.homeSnapshot()
        let projection = WidgetProjection(home: home, publishedAt: Self.date)
        let next = try #require(projection.content.watching)
        let route = WidgetRoute(generation: projection.generation, target: next.target)
        let inbox = ReleaseNotificationInbox()
        inbox.receive(widgetURL: route.url)
        inbox.receive(widgetURL: route.url)
        let tap = try #require(inbox.next)
        #expect(tap.widgetURL == route.url)

        let destination = try #require(try await store.widgetDestination(route))
        if case .episode(_, let episode, _, _, _) = destination.0 {
            #expect(episode.identifier.canonical.string == next.target.episodeID.map(String.init))
        } else {
            Issue.record("Expected an exact episode destination.")
        }
        inbox.consume(tap)
        #expect(inbox.next == nil)
        inbox.receive(widgetURL: URL(string: "bingee-widget://open/v1/0/tmdb/movie/0")!)
        #expect(inbox.next?.widgetURL == WidgetRoute.home)
        #expect(try await store.homeSnapshot() == home)

        let wrongParent = WidgetRoute(generation: route.generation,
                                      target: .init(kind: .series, mediaID: 2, episodeID: next.target.episodeID))
        #expect(try await store.widgetDestination(wrongParent) == nil)
    }
}
