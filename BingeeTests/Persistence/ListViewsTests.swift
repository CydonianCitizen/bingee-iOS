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
