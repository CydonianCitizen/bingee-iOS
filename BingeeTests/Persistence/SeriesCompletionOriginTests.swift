import Foundation
import os
import Testing
@testable import Bingee

/// D-10: only the viewings recorded with a completion can remove it, and a restored completion has none.
struct SeriesCompletionOriginTests {
    private func series(_ id: String) -> MediaReference {
        MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: id)!)
    }

    private func episode(_ id: String) -> EpisodeReference {
        EpisodeReference(identifier: ExternalIdentifier(provider: .tmdb, literal: id)!)
    }

    @Test(arguments: [false, true])
    func restoredCompletionStaysUntilRemovedExplicitly(wholeSeason: Bool) async throws {
        try await withDatabaseLocation { url in
            let show = series("42"), watched = episode("302")
            var database = try AppDatabase.makeDatabase(at: url)
            defer { try? database.close() }
            func store() -> PersonalTrackingStore {
                PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { .gmt })
            }
            func exported() async throws -> BackupV4Series {
                let data = try await BackupExportService(database: database, clock: { HomeFixture.now }).testExport().data
                return try #require(try BackupV4Decoder.decode(data: data).series.first { $0.tmdbId == 42 })
            }
            let restore = BackupRestoreService(database: database)
            let plan = try await restore.prepareImport(
                data: Data(contentsOf: ConformanceHarnessSupport.fixture("valid-lists-v4.json")))
            _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            let original = try #require(try await store().seriesCompletion(for: show))
            #expect(original.watchedDate?.iso8601 == "2025-03-02")

            if wholeSeason {
                let seasons = try #require(try await store().mediaDetailsSnapshot(for: show)).seasons
                let season = try #require(seasons.first { $0.seasonNumber.value == 1 })
                #expect(try await store().markSeasonUnwatched(reference: season.reference) == 1)
            } else {
                #expect(try await store().markEpisodeUnwatched(reference: watched))
            }
            #expect(try await store().seriesCompletion(for: show) == original)

            // Neither a later mark nor its Undo gives an origin to a completion that has none.
            let undo = try #require(try await store().markEpisodeWatched(reference: watched).undoToken)
            _ = try await store().undoEpisodeMark(undo)
            #expect(try await store().episodeViewing(for: watched) == nil)
            _ = try await store().markEpisodeWatched(reference: watched)
            #expect(try await store().markEpisodeUnwatched(reference: watched))

            try database.close()
            database = try AppDatabase.makeDatabase(at: url)
            #expect(try await store().seriesCompletion(for: show) == original)
            #expect(try await exported().completedAt == original.completedAt)
            #expect(try await exported().watchedDate == original.watchedDate)

            #expect(try await store().removeSeriesCompletion(for: show))
            let revision = try await database.coordinationState().revision
            #expect(try await !store().removeSeriesCompletion(for: show))
            #expect(try await database.coordinationState().revision == revision)
            let export = try await exported()
            #expect(export.completedAt == nil && export.watchedDate == nil)
            #expect(export.watchedEpisodes.map(\.tmdbId) == [301])
        }
    }

    @Test func editedViewingDatesNeverChangeTheOrigin() async throws {
        let clock = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let f = try MetadataRefreshM43Tests.Fixture(clock: { clock.withLock { $0 } }) { path, request in
            let numbers = 1...min(2, request)
            guard path.hasSuffix("/season/1") else {
                return (200, #"{"id":500,"name":"Synthetic","seasons":[{"id":51,"season_number":1,"episode_count":\#(numbers.count)}]}"#)
            }
            let episodes = numbers.map {
                #"{"id":\#(510 + $0),"season_number":1,"episode_number":\#($0),"name":"Synthetic","air_date":"2025-01-01"}"#
            }
            return (200, #"{"id":51,"season_number":1,"episodes":[\#(episodes.joined(separator: ","))]}"#)
        }
        let show = series("500"), first = episode("511"), later = episode("512")
        func reload() async throws {
            try await f.refresh.refresh(show, force: true)
            try await f.refresh.refresh(show, season: SeasonNumber(1)!, force: true)
        }
        try await reload()
        _ = try await f.store.addToLibrary(reference: show)
        let produced = try await f.store.markEpisodeWatched(reference: first).viewing
        let original = try #require(try await f.store.seriesCompletion(for: show))

        // The day after, a new episode arrives. Its viewing moves before the completion.
        clock.withLock { $0 = $0.adding(seconds: 86_400)! }
        try await reload()
        let added = try await f.store.markEpisodeWatched(reference: later).viewing
        _ = try await f.store.editEpisodeWatchedDate(
            for: later, expectedWatchedAt: added.watchedAt, to: HomeFixture.day.adding(days: -1)!)
        #expect(try await f.store.markEpisodeUnwatched(reference: later))
        #expect(try await f.store.seriesCompletion(for: show) == original)

        // The viewing that completed the series still removes the completion after moving past it.
        _ = try await f.store.editEpisodeWatchedDate(
            for: first, expectedWatchedAt: produced.watchedAt, to: HomeFixture.day.adding(days: 1)!)
        #expect(try await f.store.markEpisodeUnwatched(reference: first))
        #expect(try await f.store.seriesCompletion(for: show) == nil)

        // A new completion has its own origin, which now includes the later episode.
        _ = try await f.store.markEpisodeWatched(reference: later)
        _ = try await f.store.markEpisodeWatched(reference: first)
        #expect(try await f.store.seriesCompletion(for: show) != nil)
        #expect(try await f.store.markEpisodeUnwatched(reference: later))
        #expect(try await f.store.seriesCompletion(for: show) == nil)
    }
}
