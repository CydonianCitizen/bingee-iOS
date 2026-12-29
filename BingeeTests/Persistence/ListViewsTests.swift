import Foundation
import GRDB
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct ListViewsTests {
    @Test func insertionGapsConvertToFinalPositions() {
        #expect(listDestination(from: [0], to: 3, count: 3)?.to == 2)
        #expect(listDestination(from: [2], to: 0, count: 3)?.to == 0)
        #expect(listDestination(from: [1], to: 2, count: 3) == nil)
        #expect(listDestination(from: [1], to: 1, count: 3) == nil)
        #expect(listDestination(from: [0], to: 4, count: 3) == nil)
        #expect(listDestination(from: [0, 1], to: 3, count: 3) == nil)
    }

    @Test func editingUsesCurrentRevisionButDetectsRenamesDeletionAndRestore() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let name = try #require(CustomListName("Synthetic"))
        let initial = try await store.customLists().fence
        let id = try await store.createList(name: name, expecting: initial)
        let draft = try await store.listNameForEdit(id, generation: initial.generation)
        _ = try await store.createList(name: name, expecting: draft.fence)
        let fresh = try await store.listNameForEdit(id, generation: initial.generation)
        #expect(fresh.value == draft.value && fresh.revision != draft.revision)
        let other = try #require(CustomListName("Changed"))
        try await store.renameList(id, name: other, expecting: fresh.fence)
        let conflict = try await store.listNameForEdit(id, generation: initial.generation)
        #expect(conflict.value == other)
        try await store.deleteList(id, expecting: conflict.fence)
        await #expect(throws: CustomListError.listNotFound) {
            _ = try await store.listNameForEdit(id, generation: initial.generation)
        }
        await #expect(throws: PersistenceError.staleGeneration) {
            _ = try await store.listNameForEdit(nil, generation: initial.generation + 1)
        }
    }

    @Test func recentListsAndCoversFollowEditsButStayOutOfBackups() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let name = try #require(CustomListName("Synthetic"))
        let a = try await store.createList(name: name, expecting: store.customLists().fence)
        let b = try await store.createList(name: name, expecting: store.customLists().fence)
        var dashboard = store.observeDashboard().makeAsyncIterator()
        let empty = try #require(await dashboard.next())
        #expect(empty.lists.map(\.id) == [b, a])
        #expect(empty.lists.allSatisfy { $0.cover.isEmpty })

        for index in 1...5 {
            let ref = try testMediaRef(index == 2 ? .tvSeries : .movie, Int64(index))
            let aliases = try #require(MediaAliases([ref]))
            let poster = index == 2 ? nil : ExactText("https://image.tmdb.org/t/p/w342/synthetic-\(index).jpg")
            let item = try #require(MediaItem.PortableMetadata(
                aliases: aliases, title: ExactText("Title \(index)"), posterURL: poster
            ))
            try await store.addListItem(a, metadata: item, expecting: store.customLists().fence)
            let next = try #require(await dashboard.next())
            #expect(next.lists.map(\.id) == [a, b])
            let cover = next.lists[0].cover
            #expect(cover.count == (index < 4 ? 1 : 4))
            #expect(cover.first?.url?.string.hasSuffix("synthetic-1.jpg") == true)
            if index >= 4 {
                #expect(cover.map { $0.title.string } == ["Title 1", "Title 2", "Title 3", "Title 4"])
                #expect(cover[1].kind == .tvSeries && cover[1].url == nil)
            }
        }

        let renamed = try #require(CustomListName("Renamed"))
        try await store.renameList(b, name: renamed, expecting: store.customLists().fence)
        let changed = try #require(await dashboard.next())
        #expect(changed.lists.map(\.id) == [b, a])
        var detail = store.observeList(a).makeAsyncIterator()
        let snapshot = try #require(await detail.next())
        let last = try #require(snapshot.value?.items.last)
        try await store.moveListItem(a, media: last.id, to: 0, expecting: snapshot.fence)
        let reordered = try #require(await dashboard.next())
        #expect(reordered.lists.map(\.id) == [a, b])
        #expect(reordered.lists[0].cover.map { $0.title.string } == ["Title 5", "Title 1", "Title 2", "Title 3"])
        let manual = try await db.read { try PersonalTrackingStore.listSummaries($0, today: HomeFixture.day) }
        #expect(manual == reordered.lists)

        let data = try await BackupExportService(database: db, clock: { HomeFixture.now }).testExport().data
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(BackupPreviewPresenter.displayVersion == 1)
        #expect(json["schemaVersion"] as? Int == 4)
        let lists = try #require(json["lists"] as? [[String: Any]])
        #expect(lists.allSatisfy { Set($0.keys) == ["id", "name", "items"] })
        #expect(!String(decoding: data, as: UTF8.self).contains("synthetic-"))
        let restore = BackupRestoreService(database: db)
        let plan = try await restore.prepareImport(data: data)
        _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let restored = try await db.read { try PersonalTrackingStore.listSummaries($0, recentLimit: 7, today: HomeFixture.day) }
        #expect(restored.map(\.id) == [a, b])
        #expect(restored[0].cover.map(\.title) == manual[0].cover.map(\.title))
        #expect(restored[0].cover.allSatisfy { $0.url == nil })
    }

    @Test func existingListsMigrateInManualOrderAndRecencySurvivesReopening() async throws {
        try await withDatabaseLocation { url in
            let queue = try DatabaseQueue(path: url.path)
            try AppDatabase.migrator.migrate(queue, upTo: PortableSchema.listsMigration)
            try await queue.write { db in
                for index in 0..<9 {
                    try db.execute(sql: "INSERT INTO custom_lists VALUES (?, ?, ?)",
                                   arguments: [CustomListID.generate().rawValue, Data("List \(index)".utf8), index])
                }
            }
            try queue.close()
            let database = try AppDatabase.makeDatabase(at: url)
            let store = PersonalTrackingStore(database: database)
            let original = try await store.customLists()
            #expect(original.lists.map { $0.name.text.string } == (0..<9).map { "List \($0)" })
            let last = try #require(original.lists.last)
            try await store.renameList(last.id, name: #require(CustomListName("New")), expecting: original.fence)
            try database.close()
            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            let recent = try await reopened.read { try PersonalTrackingStore.listSummaries($0, recentLimit: 7, today: HomeFixture.day) }
            #expect(recent.count == 7)
            #expect(recent.first?.id == last.id)
            #expect(recent.dropFirst().map(\.id) == original.lists.prefix(6).map(\.id))
            let manual = try await reopened.read { try PersonalTrackingStore.listSummaries($0, today: HomeFixture.day) }
            #expect(manual.map(\.id) == original.lists.map(\.id))
        }
    }

    @Test func completionPercentGivesEveryTitleTheSameWeight() {
        func percent(_ titles: (Int, Int)?...) -> Int? {
            CollectionProjectionPolicy.completionPercent(of: titles.map { title in
                title.flatMap { ProgressFraction(watched: $0.0, total: $0.1) }
            })
        }
        #expect(CollectionProjectionPolicy.completionPercent(of: []) == nil)
        #expect(percent((0, 1), nil) == 0)
        #expect(percent((1, 1), nil) == 50)
        #expect(percent((1, 1), (3, 3)) == 100)
        #expect(percent((1, 1), (999, 1000)) == 99)
        #expect(percent((1, 1), (0, 1), (0, 1)) == 33)
        #expect(percent((29, 100)) == 29)
    }

    @Test func listPercentFollowsMoviesEpisodesAndTheCurrentDay() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        try await HomeFixture.seed(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        try await HomeFixture.seedLists(store)
        var lists = store.observeLists().makeAsyncIterator()
        let initial = try #require(await lists.next())
        // Classics: two series at 2/4 and 1/4, two movies not watched.
        #expect(initial.value.map { $0.name.text.string } == ["Cinema", "Travel", "Comedy", "Classics"])
        #expect(initial.value.map(\.percent) == [0, nil, 0, 18])

        let classics = try #require(initial.value.last)
        var detail = store.observeList(classics.id).makeAsyncIterator()
        let contents = try #require(await detail.next()?.value)
        #expect(contents.percent == 18)
        #expect(contents.items.map { $0.progress?.watched } == [2, 0, 1, 0])
        #expect(contents.items.map { $0.posterURL?.string } == [1, 3, 2, 4].map {
            "https://image.tmdb.org/t/p/w342/print\($0).png"
        })

        _ = try await store.markMovieWatched(reference: testMediaRef(.movie, 3))
        let watched = try #require(await lists.next())
        #expect(watched.value.map(\.percent) == [100, nil, 0, 43])
        #expect(try #require(await detail.next()?.value).percent == 43)

        // The day before, the last episode of each series wasn't out yet.
        let yesterday = try #require(CivilDate(epochDay: HomeFixture.day.epochDay - 1))
        let earlier = try await db.read { try PersonalTrackingStore.listSummaries($0, recentLimit: 1, today: yesterday) }
        #expect(earlier.map(\.percent) == [50])
    }

    @Test func pickerAndDetailsStayInSyncWithoutFollowing() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let name = try #require(CustomListName("Serate 🍿"))
        let a = try await store.createList(name: name, expecting: store.customLists().fence)
        let b = try await store.createList(name: name, expecting: store.customLists().fence)
        let movie = MediaReference(kind: .movie, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: "42")))
        let alias = MediaReference(kind: .movie, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: "7")))
        let series = MediaReference(kind: .tvSeries, identifier: movie.identifier)
        let movieAliases = try #require(MediaAliases([movie, alias], primary: movie))
        let seriesAliases = try #require(MediaAliases([series]))
        let film = try #require(MediaItem.PortableMetadata(aliases: movieAliases, title: ExactText("Film"), releaseYear: 2020))
        let tv = try #require(MediaItem.PortableMetadata(aliases: seriesAliases, title: ExactText("Serie"),
                                                       releaseDate: CivilDate(iso8601: "2024-02-29")))
        var picker = store.observeLists(for: alias).makeAsyncIterator()
        let empty = try #require(await picker.next())
        #expect(empty.value.map(\.id) == [a, b])
        #expect(empty.value.allSatisfy { $0.count == 0 && $0.member == nil })
        try await store.addListItem(a, metadata: film, expecting: empty.fence)
        let selected = try #require(await picker.next())
        let movieID = try #require(selected.value.first?.member)
        #expect(selected.value.last?.member == nil)
        try await store.addListItem(a, metadata: tv, expecting: selected.fence)
        var details = store.observeList(a).makeAsyncIterator()
        let both = try #require(await details.next())
        let items = try #require(both.value?.items)
        #expect(items.map(\.reference) == [movie, series])
        #expect(items.map(\.year) == [2020, 2024])
        #expect(items.first?.id == movieID)
        #expect(try await store.membership(for: movie) == nil)
        #expect(try await store.membership(for: series) == nil)
        try await store.moveListItem(a, media: movieID, to: 1, expecting: both.fence)
        let reordered = try #require(await details.next())
        #expect(reordered.value?.items.map(\.reference) == [series, movie])
        await #expect(throws: PersistenceError.staleRevision) {
            try await store.removeListItem(a, media: movieID, expecting: both.fence)
        }
        try await store.removeListItem(a, media: movieID, expecting: reordered.fence)
        let removed = try #require(await details.next())
        #expect(removed.value?.items.map(\.reference) == [series])
        try await store.deleteList(a, expecting: removed.fence)
        let deleted = try #require(await details.next())
        #expect(deleted.value == nil)
    }
}
