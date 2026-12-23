import Foundation
import GRDB
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(2)))
struct InsightsM53Tests {
    @Test func watchedCohortAndCommittedChanges() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        try await HomeFixture.seedM33(db)
        try await db.write { conn in
            try conn.execute(sql: """
                DELETE FROM library_membership WHERE media_id IN (1,5);
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB','MOVIE',1,5,1);
                UPDATE ratings SET rated_s=0,updated_s=1;
                INSERT INTO episode_viewing VALUES (31,0,0);
                """)
        }
        var updates = store.observeViewing(dashboard: true).makeAsyncIterator()
        let initial = try #require(await updates.next())
        #expect(initial.dashboard?.mutationRevision == initial.revision)
        #expect(initial.dashboard?.restoreGeneration == initial.generation)
        #expect(initial.ratings.counts == [0,0,0,0,0,0,0,1,2,0])
        #expect(initial.ratings.relative == [0,0,0,0,0,0,0,0.5,1,0])
        #expect(initial.ratings.formattedAverage(Locale(identifier: "en_US")) == "8.7")
        // Tied timestamps sort by primary ID. The movie's alias 1 must not displace its primary 5.
        let shelf = initial.ratings.shelf(9).map(\.id)
        #expect(shelf.map(\.kind) == [.tvSeries, .movie])
        #expect(shelf.map { $0.identifier.canonical.string } == ["1", "5"])
        #expect(try await store.allRatedStatistics().titles.count == 4)
        let movie = try #require(shelf.first { $0.kind == .movie })
        let series = try #require(shelf.first { $0.kind == .tvSeries })
        _ = try await store.setRating(8, for: series)
        let edited = try #require(await updates.next())
        #expect(edited.ratings.shelf(8).first?.id == series)
        _ = try await store.removeRating(for: series)
        let removed = try #require(await updates.next())
        #expect(removed.ratings.titles.count == 2)
        _ = try await store.setRating(9, for: series)
        let restored = try #require(await updates.next())
        #expect(restored.ratings.shelf(9).first?.id == series)
        _ = try await store.markMovieUnwatched(for: movie)
        let unwatched = try #require(await updates.next())
        #expect(unwatched.ratings.shelf(9).map(\.id) == [series])
        #expect(unwatched.taste[.movies] == nil)
        for id in ["1001", "1002"] {
            let ref = EpisodeReference(identifier: ExternalIdentifier(provider: .tmdb, literal: id)!)
            _ = try await store.markEpisodeUnwatched(reference: ref)
            let result = try #require(await updates.next())
            #expect(result.ratings.shelf(9).count == (id == "1001" ? 1 : 0))
        }
        #expect(try await store.allRatedStatistics().titles.count == 4)
    }

    @Test func canonicalLabelsScopesAndEnrichment() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        try await HomeFixture.seedM33(db)
        try await HomeFixture.seedViewing(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        var updates = store.observeViewing(year: 2025).makeAsyncIterator()
        let before = try #require(await updates.next())
        try await db.write { conn in
            try conn.execute(sql: """
                INSERT INTO media_genres VALUES
                    (1,3,CAST('Dramma' AS BLOB),'TMDB',18),
                    (1,4,CAST('Drama' AS BLOB),'TMDB',3),
                    (1,5,CAST('Legacy' AS BLOB),NULL,NULL);
                UPDATE media SET title=CAST('Updated' AS BLOB) WHERE id=1;
                """)
        }
        let after = try #require(await updates.next())
        #expect(after.revision > before.revision)
        #expect(after.ratings.shelf(9).contains { $0.title == "Updated" })
        let ranking = try #require(after.taste[.all])
        #expect(ranking.genres.map(\.id.id) == [18,3,12,35,80,878,9648,10751])
        #expect(ranking.genres.prefix(2).map(\.name) == ["Drama","Drama"])
        #expect(ranking.genres.first?.count == 4)
        #expect(ranking.visible(expanded: false).count == 4)
        #expect(ranking.visible(expanded: true).count == 8)
        #expect(ranking.radar == [1,0.25,0.25,0.25,0.25,0.25])
        #expect(after.taste[.movies]?.preview.map(\.id.id) == [18,12,35])
        #expect(after.taste[.series]?.preview.map(\.id.id) == [18,3,80])
        #expect(after.lifetime == before.lifetime && after.completedSeries == before.completedSeries)
        #expect(after.year == 2025 && after.months == before.months)
    }

    @Test func providerNamespaces() {
        let keys = [ExternalProvider.tmdb, .imdb].map { GenreIdentity(provider: $0, id: 18)! }
        let ranking = TasteRanking(Dictionary(uniqueKeysWithValues: keys.map {
            ($0, RankedGenre(id: $0, name: "Drama", count: 1))
        }))
        #expect(ranking.genres.map(\.id.provider) == [.imdb, .tmdb])
        #expect(ranking.radar.isEmpty)
    }
}
