import Foundation
import GRDB
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct DetailsAndCollectionsM33Tests {
    @Test func dashboardWatchTimePercentagesRoundOnlyOnce() {
        let activity = ViewingActivity(movies: .init(minutes: 15), episodes: .init(minutes: 105))
        let shares = activity.watchTimePercentages
        #expect(shares.movies == 13)
        #expect(shares.series == 87)
        #expect(shares.movies + shares.series == 100)
        #expect(ViewingActivity().watchTimePercentages == (0, 0))
        #expect(ViewingActivity(movies: .init(minutes: 15)).watchTimePercentages == (100, 0))
        #expect(ViewingActivity(episodes: .init(minutes: 105)).watchTimePercentages == (0, 100))
    }

    @MainActor
    @Test func detailBackdropHeightClearsNavigationSafeAreaAcrossLayouts() {
        let layouts: [(CGSize, CGFloat)] = [
            (CGSize(width: 414, height: 896), 92),  // iPhone 11 portrait
            (CGSize(width: 896, height: 414), 44),  // iPhone landscape
            (CGSize(width: 402, height: 874), 106), // Dynamic Island portrait
            (CGSize(width: 375, height: 667), 64),  // iPhone SE portrait
            (CGSize(width: 834, height: 1194), 74)  // iPad portrait
        ]
        for (size, safeTop) in layouts {
            let posterWidth = min(size.width * 0.28, 180)
            let overlap = posterWidth * 0.75
            let height = MediaDetailsView<Int>.backdropHeight(
                viewportSize: size,
                safeAreaTop: safeTop,
                overlap: overlap
            )
            #expect(height - overlap >= safeTop + 16, "Header overlapped safe area for \(size)")
        }
    }

    private func makeRef(_ kind: MediaKind, _ id: String) throws -> MediaReference {
        let identifier = try #require(ExternalIdentifier(provider: .tmdb, literal: id))
        return MediaReference(kind: kind, identifier: identifier)
    }

    private func makeEpisodeRef(_ id: String) throws -> EpisodeReference {
        EpisodeReference(identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: id)))
    }

    private func makeSeasonRef(_ id: String) throws -> SeasonReference {
        SeasonReference(identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: id)))
    }

    @Test func offlineMovieAndSeriesDetailsReusePortableFallbackWithoutFabrication() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        // Zero credentials required for offline Details.
        let isolatedService = "com.cydoniancitizen.bingee.test.m33.\(UUID().uuidString)"
        let credentials = DefaultCredentialRepository(
            tokenStore: KeychainTokenStore(service: isolatedService, account: "token")
        )
        #expect(try credentials.readToken() == nil)

        // Movie Details
        let movieRef = try makeRef(.movie, "5")
        let movieDetails = try #require(try await store.mediaDetailsSnapshot(for: movieRef))
        #expect(movieDetails.metadata.title.string == "The Glass Observatory")
        #expect(movieDetails.metadata.originalTitle?.string == "L'osservatorio di vetro")
        #expect(movieDetails.metadata.overview?.string.contains("acoustic engineer") == true)
        #expect(movieDetails.metadata.genres.map(\.name.string) == ["Science Fiction", "Drama"])
        #expect(movieDetails.metadata.runtime?.value == 118)
        #expect(movieDetails.metadata.releaseDate == CivilDate(year: 2026, month: 10, day: 12))
        #expect(movieDetails.isInLibrary && movieDetails.isFavorite)
        #expect(movieDetails.facts.rating?.value == 9)
        #expect(movieDetails.facts.movieViewing?.watchedDate == CivilDate(year: 2026, month: 12, day: 5))
        #expect(movieDetails.trackingStatus == .watched)
        #expect(movieDetails.backdropURL == nil)
        #expect(movieDetails.productionStatus == nil)

        // Series Details resolved via secondary alias (91 -> canonical 1 "Northbound")
        let aliasRef = try makeRef(.tvSeries, "91")
        let seriesDetails = try #require(try await store.mediaDetailsSnapshot(for: aliasRef))
        #expect(seriesDetails.primaryReference == (try makeRef(.tvSeries, "1")))
        #expect(seriesDetails.metadata.title.string == "Northbound")
        #expect(seriesDetails.metadata.originalTitle?.string == "Verso Nord")
        #expect(seriesDetails.trackingStatus == .watching)
        #expect(seriesDetails.seasons.map(\.seasonNumber.value) == [1, 2, 0]) // Regular ascending, Specials last
        #expect(seriesDetails.seasons[0].summary.coverageStatus == .complete)
        #expect(seriesDetails.seasons[1].summary.coverageStatus == .partial)
        #expect(seriesDetails.seasons[2].isSpecial)
        // The unwatched S1 E3 carries over to S2. Future S1 E4 and specials never add to the prefix.
        let prefixes = seriesDetails.seasons.map { season in
            season.episodes.map { seriesDetails.markPreviousEligibleCount(before: $0) }
        }
        #expect(prefixes == [[0, 0, 0, 1], [1], [0]])
        #expect(seriesDetails.nextEligibleEpisode?.reference == (try makeEpisodeRef("1003")))

        // Minimal metadata title never fabricates missing fields.
        let minimalRef = try makeRef(.tvSeries, "3")
        let minimalDetails = try #require(try await store.mediaDetailsSnapshot(for: minimalRef))
        #expect(minimalDetails.metadata.originalTitle == nil)
        #expect(minimalDetails.metadata.overview == nil)
        #expect(minimalDetails.metadata.genres.isEmpty)
        #expect(minimalDetails.isAbandoned)
        #expect(minimalDetails.trackingStatus == .abandoned)

        // Unknown title returns nil cleanly.
        let missing = try await store.mediaDetailsSnapshot(for: try makeRef(.movie, "99999"))
        #expect(missing == nil)
    }

    @Test func membershipFavoritesRatingsAndMovieViewingDateMutations() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        let movieRef = try makeRef(.movie, "6") // Paper Satellites (in library, unwatched, unrated, not favorite)
        var stream = store.observeMediaDetails(for: movieRef).makeAsyncIterator()
        let initial = try #require((try await stream.next())?.value)
        #expect(initial.isInLibrary && !initial.isFavorite && initial.facts.rating == nil && initial.facts.movieViewing == nil)
        #expect(initial.trackingStatus == .watchLater)

        // Favorite independently + Rate + Edit rating + Remove rating
        _ = try await store.toggleFavorite(reference: movieRef, expecting: initial.writeFence)
        let afterFav = try #require((try await stream.next())?.value)
        #expect(afterFav.isFavorite)

        let rating7 = try await store.setRating(7, for: movieRef, expecting: afterFav.writeFence)
        let afterRate7 = try #require((try await stream.next())?.value)
        #expect(afterRate7.facts.rating?.value == 7)

        let rating10 = try await store.setRating(10, for: movieRef, expecting: afterRate7.writeFence)
        #expect(rating10.ratedAt == rating7.ratedAt)
        let afterRate10 = try #require((try await stream.next())?.value)
        #expect(afterRate10.facts.rating?.value == 10)

        // Mark watched + set manual date via CivilDatePickerBridge + clear manual date (retains watchedAt) + unwatch
        let chosenDate = try #require(CivilDate(year: 2026, month: 12, day: 1))
        let pickerDate = try #require(CivilDatePickerBridge.date(from: chosenDate))
        #expect(CivilDatePickerBridge.civilDate(from: pickerDate) == chosenDate)

        let viewed = try await store.setMovieWatchedDate(.custom(chosenDate), for: movieRef, expecting: afterRate10.writeFence)
        #expect(viewed.watchedDate == chosenDate)
        let afterWatched = try #require((try await stream.next())?.value)
        #expect(afterWatched.trackingStatus == .watched)
        #expect(afterWatched.facts.movieViewing?.watchedDate == chosenDate)

        let cleared = try await store.clearMovieWatchedDate(for: movieRef, expecting: afterWatched.writeFence)
        #expect(cleared?.watchedDate == nil)
        #expect(cleared?.watchedAt == viewed.watchedAt)
        let afterClearDate = try #require((try await stream.next())?.value)
        #expect(afterClearDate.facts.movieViewing != nil)
        #expect(afterClearDate.facts.movieViewing?.watchedDate == nil)

        // Remove from library preserves rating, favorite, and movie viewing!
        _ = try await store.removeFromLibrary(reference: movieRef, expecting: afterClearDate.writeFence)
        let afterRemoveLib = try #require((try await stream.next())?.value)
        #expect(!afterRemoveLib.isInLibrary)
        #expect(afterRemoveLib.trackingStatus == nil)
        #expect(afterRemoveLib.isFavorite)
        #expect(afterRemoveLib.facts.rating?.value == 10)
        #expect(afterRemoveLib.facts.movieViewing != nil)

        _ = try await store.removeRating(for: movieRef, expecting: afterRemoveLib.writeFence)
        let afterUnrate = try #require((try await stream.next())?.value)
        #expect(afterUnrate.facts.rating == nil)

        _ = try await store.markMovieUnwatched(for: movieRef, expecting: afterUnrate.writeFence)
        let afterUnwatch = try #require((try await stream.next())?.value)
        #expect(afterUnwatch.facts.movieViewing == nil)
    }

    @Test func seasonBulkActionsFutureEpisodesSpecialsAndEpisodeDateEditing() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let now = OSAllocatedUnfairLock(initialState: HomeFixture.now)
        let store = PersonalTrackingStore(
            database: database,
            clock: { now.withLock { $0 } },
            timeZone: { HomeFixture.zone }
        )
        try await HomeFixture.seedM33(database)

        let seriesRef = try makeRef(.tvSeries, "1")
        let season1Ref = try makeSeasonRef("101")
        let ep3Ref = try makeEpisodeRef("1003") // The Crossing (aired 2026-12-13, unwatched)
        let ep4Ref = try makeEpisodeRef("1004") // First Snow (future 2026-12-20, unwatched)
        let specialRef = try makeEpisodeRef("3001") // Special E1 (aired 2026-11-01, unwatched)

        let details = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        let ep4 = try #require(details.seasons[0].episodes.first { $0.reference == ep4Ref })
        #expect(ep4.isFuture && !ep4.isTrackable)
        #expect(details.markPreviousEligibleCount(before: ep4) == 1) // Only S1 E3 is unwatched + trackable before S1 E4

        // Future episode cannot be marked watched.
        await #expect(throws: PersonalTrackingError.futureEpisodeNotTrackable(
            airDate: CivilDate(year: 2026, month: 12, day: 20)!,
            today: HomeFixture.day
        )) {
            _ = try await store.markEpisodeWatched(reference: ep4Ref, expecting: details.writeFence)
        }

        // Special episode can be marked watched independently without creating series_completion or altering regular progress.
        let specialMark = try await store.markEpisodeWatched(reference: specialRef, expecting: details.writeFence)
        #expect(specialMark.didInsert)
        let afterSpecial = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(afterSpecial.seriesProgress?.watchedSpecialEpisodeCount == 1)
        #expect(afterSpecial.facts.seriesCompletion == nil)
        #expect(afterSpecial.nextEligibleEpisode?.reference == ep3Ref)

        // Episode Details projection for S1 E3: verify previous count = 0 (E1 & E2 already watched), mark watched, edit date via compare-and-update.
        var epStream = store.observeEpisodeDetails(series: seriesRef, episode: ep3Ref).makeAsyncIterator()
        let epSnap0 = try #require((try await epStream.next())?.value)
        #expect(epSnap0.previousEligibleRegularCount == 0)
        #expect(!epSnap0.episode.isWatched)

        let ep3Mark = try await store.markEpisodeWatched(reference: ep3Ref, expecting: epSnap0.writeFence)
        let epSnap1 = try #require((try await epStream.next())?.value)
        #expect(epSnap1.episode.isWatched)

        let targetEditDate = try #require(CivilDate(year: 2026, month: 12, day: 13))
        let edited = try await store.editEpisodeWatchedDate(
            for: ep3Ref,
            expectedWatchedAt: ep3Mark.viewing.watchedAt,
            to: targetEditDate,
            expecting: epSnap1.writeFence
        )
        #expect(edited.watchedAt.civilDate(in: HomeFixture.zone) == targetEditDate)
        #expect(edited.watchedAt.nanoseconds == ep3Mark.viewing.watchedAt.nanoseconds)
        let epSnap2 = try #require((try await epStream.next())?.value)
        #expect(epSnap2.episode.viewing == edited)

        // Stale expectedWatchedAt is rejected by compare-and-update!
        await #expect(throws: PersonalTrackingError.staleEpisodeWatchedInstant(
            expected: ep3Mark.viewing.watchedAt,
            actual: edited.watchedAt
        )) {
            _ = try await store.editEpisodeWatchedDate(
                for: ep3Ref,
                expectedWatchedAt: ep3Mark.viewing.watchedAt,
                to: HomeFixture.day
            )
        }

        // Bulk unwatch Season 1 -> then Mark Previous before S1 E3 marks S1 E1 & S1 E2 (excluding S1 E3 and Specials).
        let beforeUnwatch = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        let unwatchedCount = try await store.markSeasonUnwatched(reference: season1Ref, expecting: beforeUnwatch.writeFence)
        #expect(unwatchedCount == 3)
        let afterSeasonUnwatch = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(afterSeasonUnwatch.seriesProgress?.watchedRegularEpisodeCount == 0)
        #expect(afterSeasonUnwatch.seriesProgress?.watchedSpecialEpisodeCount == 1) // Specials untouched!
        #expect(afterSeasonUnwatch.trackingStatus == .watchLater)

        let ep3Target = try #require(afterSeasonUnwatch.seasons[0].episodes.first { $0.reference == ep3Ref })
        #expect(afterSeasonUnwatch.markPreviousEligibleCount(before: ep3Target) == 2)
        let markPrev = try await store.markPreviousEpisodesWatched(before: ep3Ref, expecting: afterSeasonUnwatch.writeFence)
        #expect(markPrev.markedCount == 2)

        // Mark season watched skips future S1 E4 and marks only eligible S1 E3.
        let beforeBulkWatch = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        let bulkWatch = try await store.markSeasonWatched(reference: season1Ref, expecting: beforeBulkWatch.writeFence)
        #expect(bulkWatch.markedCount == 1)
        #expect(bulkWatch.markedEpisodes == [ep3Ref])

        // Advance civil day past 2026-12-20 and refreshProjections() -> S1 E4 becomes trackable & nextEligibleEpisode!
        var detailsStream = store.observeMediaDetails(for: seriesRef).makeAsyncIterator()
        let beforeRollover = try #require((try await detailsStream.next())?.value)
        #expect(beforeRollover.nextEligibleEpisode == nil)

        let dec21 = CivilDate(year: 2026, month: 12, day: 21)!
        now.withLock { $0 = PortableInstant(epochSeconds: dec21.epochDay * 86_400 + 43_200, nanoseconds: 0)! }
        store.refreshProjections()
        let afterRollover = try #require((try await detailsStream.next())?.value)
        #expect(afterRollover.evaluatedOn == dec21)
        #expect(afterRollover.nextEligibleEpisode?.reference == ep4Ref)
        #expect(afterRollover.mutationRevision == beforeRollover.mutationRevision)
    }

    @Test func spoilerProtectionPolicyAndAccessibilityNeverLeakHiddenContent() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database, hideSpoilers: true)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        let seriesRef = try makeRef(.tvSeries, "1")
        let details = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(details.hideEpisodeSpoilers)

        let ep1Watched = details.seasons[0].episodes[0]   // Departure (watched)
        let ep3Unwatched = details.seasons[0].episodes[2] // The Crossing (unwatched, next eligible)
        let ep4Future = details.seasons[0].episodes[3]    // First Snow (unwatched future)
        let specialUnwatched = details.seasons[2].episodes[0] // Behind the Compass (unwatched special)

        // Watched episode keeps title, overview, still, and VoiceOver title visible.
        #expect(!EpisodeSpoilerPolicy.shouldHideDetails(hideEpisodeSpoilers: true, isWatched: ep1Watched.isWatched))
        #expect(EpisodeSpoilerPolicy.visibleTitle(rawTitle: ep1Watched.title, hideEpisodeSpoilers: true, isWatched: true) == "Departure")
        #expect(EpisodeSpoilerPolicy.visibleOverview(rawOverview: ep1Watched.overview, hideEpisodeSpoilers: true, isWatched: true)?.contains("northern sound") == true)
        #expect(!EpisodeSpoilerPolicy.shouldHideStill(hideEpisodeSpoilers: true, isWatched: true))
        let watchedA11y = EpisodeSpoilerPolicy.accessibleEpisodeLabel(
            seasonNumber: ep1Watched.seasonNumber,
            episodeNumber: ep1Watched.episodeNumber,
            rawTitle: ep1Watched.title,
            isWatched: true,
            isFuture: false,
            hideEpisodeSpoilers: true,
            airDateText: "Dec 10",
            hiddenSpoilerLabel: "Spoiler hidden",
            watchedStatusLabel: "Watched",
            unwatchedStatusLabel: "Not watched",
            upcomingStatusLabel: "Upcoming"
        )
        #expect(watchedA11y.contains("Departure"))

        // Unwatched regular, future, and special episodes hide title, overview, still, and VoiceOver label!
        for hiddenEp in [ep3Unwatched, ep4Future, specialUnwatched] {
            #expect(EpisodeSpoilerPolicy.shouldHideDetails(hideEpisodeSpoilers: true, isWatched: hiddenEp.isWatched))
            #expect(EpisodeSpoilerPolicy.visibleTitle(rawTitle: hiddenEp.title, hideEpisodeSpoilers: true, isWatched: false) == nil)
            #expect(EpisodeSpoilerPolicy.visibleOverview(rawOverview: hiddenEp.overview, hideEpisodeSpoilers: true, isWatched: false) == nil)
            #expect(EpisodeSpoilerPolicy.shouldHideStill(hideEpisodeSpoilers: true, isWatched: false))

            let a11y = EpisodeSpoilerPolicy.accessibleEpisodeLabel(
                seasonNumber: hiddenEp.seasonNumber,
                episodeNumber: hiddenEp.episodeNumber,
                rawTitle: hiddenEp.title,
                isWatched: false,
                isFuture: hiddenEp.isFuture,
                hideEpisodeSpoilers: true,
                airDateText: nil,
                hiddenSpoilerLabel: "Spoiler hidden",
                watchedStatusLabel: "Watched",
                unwatchedStatusLabel: "Not watched",
                upcomingStatusLabel: "Upcoming"
            )
            #expect(!a11y.contains(hiddenEp.title.string))
            #expect(a11y.contains("Spoiler hidden"))
        }

        // Episode Details observation reveals hidden content once marked watched.
        var epStream = store.observeEpisodeDetails(series: seriesRef, episode: ep3Unwatched.reference).makeAsyncIterator()
        let beforeMark = try #require((try await epStream.next())?.value)
        #expect(EpisodeSpoilerPolicy.shouldHideDetails(hideEpisodeSpoilers: beforeMark.hideEpisodeSpoilers, isWatched: beforeMark.episode.isWatched))
        _ = try await store.markEpisodeWatched(reference: ep3Unwatched.reference, expecting: beforeMark.writeFence)
        let afterMark = try #require((try await epStream.next())?.value)
        #expect(!EpisodeSpoilerPolicy.shouldHideDetails(hideEpisodeSpoilers: afterMark.hideEpisodeSpoilers, isWatched: afterMark.episode.isWatched))
        #expect(EpisodeSpoilerPolicy.visibleTitle(rawTitle: afterMark.episode.title, hideEpisodeSpoilers: afterMark.hideEpisodeSpoilers, isWatched: afterMark.episode.isWatched) == "The Crossing")
    }

    @Test func abandonmentResumeAndHistoricalCompletionEditing() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        // Abandonment & Resume (Iron Lantern)
        let ironRef = try makeRef(.tvSeries, "3")
        let ironInitial = try #require(try await store.mediaDetailsSnapshot(for: ironRef))
        #expect(ironInitial.isAbandoned && ironInitial.trackingStatus == .abandoned)

        _ = try await store.resumeSeries(reference: ironRef, expecting: ironInitial.writeFence)
        let ironResumed = try #require(try await store.mediaDetailsSnapshot(for: ironRef))
        #expect(!ironResumed.isAbandoned && ironResumed.trackingStatus == .watching)
        #expect(ironResumed.seriesProgress?.watchedRegularEpisodeCount == 1)

        _ = try await store.abandonSeries(reference: ironRef, expecting: ironResumed.writeFence)
        let ironReAbandoned = try #require(try await store.mediaDetailsSnapshot(for: ironRef))
        #expect(ironReAbandoned.isAbandoned && ironReAbandoned.trackingStatus == .abandoned)

        // Historical completion & manual date edit/clear (After the Tide)
        let tideRef = try makeRef(.tvSeries, "2")
        let tideInitial = try #require(try await store.mediaDetailsSnapshot(for: tideRef))
        #expect(tideInitial.facts.seriesCompletion?.watchedDate == CivilDate(year: 2026, month: 12, day: 10))
        #expect(SeriesCompletionWording(productionStatus: tideInitial.productionStatus) == .neutral)

        let newDate = try #require(CivilDate(year: 2026, month: 12, day: 12))
        _ = try await store.setSeriesCompletionDate(.custom(newDate), for: tideRef, expecting: tideInitial.writeFence)
        let tideEdited = try #require(try await store.mediaDetailsSnapshot(for: tideRef))
        #expect(tideEdited.facts.seriesCompletion?.watchedDate == newDate)

        _ = try await store.clearSeriesCompletionDate(for: tideRef, expecting: tideEdited.writeFence)
        let tideCleared = try #require(try await store.mediaDetailsSnapshot(for: tideRef))
        #expect(tideCleared.facts.seriesCompletion != nil)
        #expect(tideCleared.facts.seriesCompletion?.watchedDate == nil)

        // Incomplete series rejects manual completion date save.
        let northboundRef = try makeRef(.tvSeries, "1")
        await #expect(throws: PersonalTrackingError.seriesCompletionNotFound(northboundRef)) {
            _ = try await store.setSeriesCompletionDate(.today, for: northboundRef)
        }
    }

    @Test func dashboardMatchesFullProjectionAcrossTiesAndMembershipChanges() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        try await HomeFixture.seedM33(db)
        let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        try await db.write { conn in
            // Synthetic ties spanning more than one batch, with unknown favorite dates.
            try conn.execute(sql: """
                WITH RECURSIVE seq(i) AS (VALUES(100) UNION ALL SELECT i+1 FROM seq WHERE i<249)
                INSERT INTO media(id,kind,title)
                SELECT i,'SERIES',CAST(CASE WHEN i%2=0 THEN 'alpha' ELSE 'Alpha' END AS BLOB) FROM seq;
                INSERT INTO media_aliases(source,kind,external_id,media_id,is_alias)
                SELECT 'TMDB',kind,id,id,0 FROM media WHERE id>=100;
                INSERT INTO library_membership SELECT id,0,0 FROM media WHERE id>=100;
                INSERT INTO favorites SELECT id,NULL,NULL FROM media WHERE id>=100;
                INSERT INTO seasons(id,media_id,external_id,position,declared_count)
                SELECT id,id,id+1000,1,2 FROM media WHERE id>=100;
                INSERT INTO episodes(id,season_id,external_id,position,title)
                SELECT id,id,id+10000,1,X'41' FROM seasons WHERE id>=100;
                INSERT INTO episode_viewing SELECT id,0,0 FROM episodes WHERE id>=100;
                """)
        }
        var updates = store.observeDashboard().makeAsyncIterator()
        for step in 0...1 {
            if step == 1 { _ = try await store.removeFromLibrary(reference: makeRef(.tvSeries, "2")) }
            let value = try #require(await updates.next())
            let full = try await store.collectionsSnapshot().dashboardPreview()
            let statistics = try await store.viewingStatistics()
            #expect(value.counts == full.counts)
            #expect(value.generation == full.restoreGeneration && value.revision == full.mutationRevision)
            #expect(value.lifetime == statistics.lifetime && value.completedSeries == statistics.completedSeries)
            #expect(value.watching.map(\.id) == full.watching.map(\.id))
            #expect(value.favorites.map(\.id) == full.favorites.map(\.id))
        }
    }

    @Test func dashboardPreviewsCollectionsFiltersSortingDisplayModesAndOutOfLibraryFavorites() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        // 1. Dashboard preview counts & out-of-library Favorite preservation
        var dashStream = store.observeCollectionsDashboardPreview(limit: CollectionsDashboardPreview.defaultLimit).makeAsyncIterator()
        let dashboard = try #require(try await dashStream.next())
        #expect(dashboard.counts.watching == 1)
        #expect(dashboard.counts.watchLater == 2)
        #expect(dashboard.counts.watched == 2)
        #expect(dashboard.counts.favorites == 3)
        #expect(dashboard.counts.abandoned == 1)
        #expect(dashboard.watching.map(\.title.string) == ["Northbound"])
        #expect(dashboard.favorites.map(\.title.string) == ["Midnight Harbor", "The Glass Observatory", "Northbound"])
        #expect(dashboard.favorites[0].isInLibrary == false)
        #expect(dashboard.favorites[0].trackingStatus == nil)

        // 2. Collection filters (media kind, local title & original title search) & sorting
        var screenStream = store.observeCollectionScreen().makeAsyncIterator()
        let screen0 = try #require(try await screenStream.next())

        let favMovies = screen0.collections.items(
            in: .favorites,
            filter: CollectionFilter(mediaFilter: .moviesOnly, searchQuery: "", sort: .titleAscending)
        )
        #expect(favMovies.map(\.title.string) == ["Midnight Harbor", "The Glass Observatory"])

        let searchByOriginalTitle = screen0.collections.items(
            in: .favorites,
            filter: CollectionFilter(mediaFilter: .all, searchQuery: "mezzanotte", sort: .recentlyAddedDescending)
        )
        #expect(searchByOriginalTitle.map(\.title.string) == ["Midnight Harbor"])

        let sortedByRating = screen0.collections.items(
            in: .watched,
            filter: CollectionFilter(mediaFilter: .all, searchQuery: "", sort: .ratingDescending)
        )
        #expect(sortedByRating.map(\.title.string) == ["The Glass Observatory", "After the Tide"])

        // 3. Six portable display modes mapping & persistence (no 7th slot for Watching/Abandoned!)
        #expect(!CollectionDisplayModePolicy.supportsMediaFilter(for: .watching))
        #expect(!CollectionDisplayModePolicy.supportsMediaFilter(for: .abandoned))
        #expect(CollectionDisplayModePolicy.supportsMediaFilter(for: .watchLater))
        #expect(CollectionDisplayModePolicy.supportsMediaFilter(for: .watched))
        #expect(CollectionDisplayModePolicy.supportsMediaFilter(for: .favorites))
        #expect(CollectionDisplayModePolicy.portableSlots(for: .watching, mediaFilter: .all).isEmpty)
        #expect(CollectionDisplayModePolicy.portableSlots(for: .abandoned, mediaFilter: .all).isEmpty)
        #expect(CollectionDisplayModePolicy.portableSlots(for: .watched, mediaFilter: .moviesOnly) == [.watchedMovies])
        #expect(CollectionDisplayModePolicy.portableSlots(for: .watched, mediaFilter: .seriesOnly) == [.watchedTvSeries])

        _ = try await store.setCollectionDisplayMode(.grid, for: .watchedMovies, expecting: screen0.writeFence)
        let screen1 = try #require(try await screenStream.next())
        #expect(screen1.displayModes.watchedMovies == .grid)
        #expect(screen1.displayModes.watchedTvSeries == .list)
        #expect(CollectionDisplayModePolicy.effectiveDisplayMode(
            for: .watched, mediaFilter: .moviesOnly, portableModes: screen1.displayModes, ephemeralMode: .list
        ) == .grid)
        #expect(CollectionDisplayModePolicy.effectiveDisplayMode(
            for: .watched, mediaFilter: .seriesOnly, portableModes: screen1.displayModes, ephemeralMode: .grid
        ) == .list)

        // Updating `.all` updates both collection slots atomically in one transaction.
        let allSlots = CollectionDisplayModePolicy.portableSlots(for: .favorites, mediaFilter: .all)
        _ = try await store.setCollectionDisplayModes(allSlots.map { ($0, .grid) }, expecting: screen1.writeFence)
        let screen2 = try #require(try await screenStream.next())
        #expect(screen2.displayModes.favoritesMovies == .grid)
        #expect(screen2.displayModes.favoritesTvSeries == .grid)
    }

    @Test func sameIDsAfterReplaceResetEditsInEitherArrivalOrder() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let series = try makeRef(.tvSeries, "1")
        let episode = try makeEpisodeRef("1003")
        var media = store.observeMediaDetails(for: series).makeAsyncIterator()
        var episodes = store.observeEpisodeDetails(series: series, episode: episode).makeAsyncIterator()
        var collection = store.observeCollectionScreen().makeAsyncIterator()
        let oldMedia = try #require(try await media.next())
        let oldEpisode = try #require(try await episodes.next())
        let oldCollection = try #require(try await collection.next())
        try await database.replace { _ in }
        let directMedia = try await store.mediaDetailsState(for: series)
        let directEpisode = try await store.episodeDetailsState(series: series, episode: episode)
        let directCollection = try await store.collectionScreenSnapshot()
        var observedMedia = try #require(try await media.next())
        if observedMedia.generation < directMedia.generation {
            let lateAdmission = directMedia.fence.accepts(observedMedia.fence) { Issue.record("Late admission reset edits") }
            #expect(!lateAdmission)
            observedMedia = try #require(try await media.next())
        }
        var observedEpisode = try #require(try await episodes.next())
        if observedEpisode.generation < directEpisode.generation {
            let lateAdmission = directEpisode.fence.accepts(observedEpisode.fence) { Issue.record("Late admission reset edits") }
            #expect(!lateAdmission)
            observedEpisode = try #require(try await episodes.next())
        }
        var observedCollection = try #require(try await collection.next())
        if observedCollection.restoreGeneration < directCollection.restoreGeneration {
            let lateAdmission = directCollection.writeFence.accepts(observedCollection.writeFence) { Issue.record("Late admission reset edits") }
            #expect(!lateAdmission)
            observedCollection = try #require(try await collection.next())
        }
        #expect(directMedia.value != nil && directEpisode.value != nil)
        for (old, direct, observed) in [
            (oldMedia.fence, directMedia.fence, observedMedia.fence),
            (oldEpisode.fence, directEpisode.fence, observedEpisode.fence),
            (oldCollection.writeFence, directCollection.writeFence, observedCollection.writeFence)
        ] {
            for order in [[direct, observed], [observed, direct]] {
                var current = old
                var resets = 0
                for next in order {
                    let accepted = current.accepts(next) { resets += 1 }
                    #expect(accepted)
                    current = next
                }
                let stale = current.accepts(old) { resets += 1 }
                #expect(!stale)
                let newer = WriteFence(generation: current.generation, language: nil, revision: (current.revision ?? 0) + 1)
                let accepted = current.accepts(newer) { resets += 1 }
                #expect(accepted && resets == 1)
            }
        }
        await #expect(throws: PersistenceError.staleGeneration) {
            _ = try await store.markEpisodeWatched(reference: episode, expecting: oldEpisode.fence)
        }
    }

    @Test func staleActionsRestoreInvalidationAndNavigationResetAcrossTabs() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        try await HomeFixture.seedM33(database)
        let store = PersonalTrackingStore(
            database: database,
            clock: { HomeFixture.now },
            timeZone: { HomeFixture.zone }
        )

        let movieRef = try makeRef(.movie, "5")
        let initial = try #require(try await store.mediaDetailsSnapshot(for: movieRef))

        // Intervening mutation advances revision -> stale WriteFence from initial snapshot is rejected!
        _ = try await store.setRating(8, for: movieRef, expecting: initial.writeFence)
        await #expect(throws: PersistenceError.staleRevision) {
            _ = try await store.toggleFavorite(reference: movieRef, expecting: initial.writeFence)
        }

        // Failed / rolled-back restore advances generation -> stale fence rejected & data survives.
        let freshBeforeRollback = try #require(try await store.mediaDetailsSnapshot(for: movieRef))
        struct SimulatedFailure: Error {}
        await #expect(throws: SimulatedFailure.self) {
            try await database.replace { _ in throw SimulatedFailure() }
        }
        await #expect(throws: PersistenceError.staleGeneration) {
            _ = try await store.removeRating(for: movieRef, expecting: freshBeforeRollback.writeFence)
        }
        let afterRollback = try #require(try await store.mediaDetailsSnapshot(for: movieRef))
        #expect(afterRollback.facts.rating?.value == 8)

        // Navigation paths stay independent across Home & Personal tabs and reset completely on restore.
        var nav = ShellNavigation()
        nav.receive(afterRollback.restoreGeneration)
        nav.home = [.title(movieRef, "The Glass Observatory")]
        nav.tab = .personal
        nav.personal = [
            .collection(.favorites),
            .title(movieRef, "The Glass Observatory"),
            .history,
            .statistics
        ]
        #expect(nav.home.count == 1 && nav.personal.count == 4 && nav.search.isEmpty)

        // Successful replace clears database and advances generation -> observation emits nil and nav resets.
        var detailsStream = store.observeMediaDetails(for: movieRef).makeAsyncIterator()
        _ = try await detailsStream.next()
        try await database.replace { db in
            try PortableStore.clearPortableAndTechnicalTables(db)
        }
        var sawClearedSnapshot = false
        while let emitted = try await detailsStream.next() {
            if emitted.value == nil {
                sawClearedSnapshot = true
                break
            }
        }
        #expect(sawClearedSnapshot)

        let coords = try await database.coordinationState()
        nav.receive(coords.generation)
        #expect(nav.home.isEmpty && nav.personal.isEmpty && nav.search.isEmpty && nav.tab == .home)
    }

    @Test func sharedCoordinateOrderingHandlesRevisionsGenerationsEqualityAndNilTransitions() async throws {
        // Direct coordinate comparison: older, equal, newer across same and different generations.
        #expect(!PersonalTrackingStore.isCoordinateAtLeast((1, 99), (2, 0)))
        #expect(!PersonalTrackingStore.isCoordinateAtLeast((2, 3), (2, 4)))
        #expect(PersonalTrackingStore.isCoordinateAtLeast((2, 4), (2, 4)))
        #expect(PersonalTrackingStore.isCoordinateAtLeast((2, 5), (2, 4)))
        #expect(PersonalTrackingStore.isCoordinateAtLeast((3, 0), (2, 99)))

        // Snapshot emission preserves local equality and both nil transitions in FencedValue<String?>.
        let initial = FencedValue<String?>(value: nil, generation: 2, revision: 1)
        let same = FencedValue<String?>(value: nil, generation: 2, revision: 1)
        let olderRev = FencedValue<String?>(value: "old", generation: 2, revision: 0)
        let olderGen = FencedValue<String?>(value: "old", generation: 1, revision: 99)
        let nilToSomeSameCoords = FencedValue<String?>(value: "loaded", generation: 2, revision: 1)
        let nilToSomeNewerRev = FencedValue<String?>(value: "loaded", generation: 2, revision: 2)
        let someToNilNewerGen = FencedValue<String?>(value: nil, generation: 4, revision: 0)
        let coords: (FencedValue<String?>) -> (generation: Int64, revision: Int64) = { ($0.generation, $0.revision) }

        #expect(PersonalTrackingStore.shouldEmit(initial, after: nil, coordinates: coords))
        #expect(!PersonalTrackingStore.shouldEmit(same, after: initial, coordinates: coords))
        #expect(!PersonalTrackingStore.shouldEmit(olderRev, after: initial, coordinates: coords))
        #expect(!PersonalTrackingStore.shouldEmit(olderGen, after: initial, coordinates: coords))
        #expect(PersonalTrackingStore.shouldEmit(nilToSomeSameCoords, after: initial, coordinates: coords))
        #expect(PersonalTrackingStore.shouldEmit(nilToSomeNewerRev, after: initial, coordinates: coords))
        #expect(PersonalTrackingStore.shouldEmit(someToNilNewerGen, after: nilToSomeNewerRev, coordinates: coords))
        #expect(!PersonalTrackingStore.shouldEmit(nilToSomeNewerRev, after: someToNilNewerGen, coordinates: coords))
        #expect(nilToSomeNewerRev.precedes(someToNilNewerGen))
        #expect(!someToNilNewerGen.precedes(someToNilNewerGen))

        // Live observation verifies nil -> some -> nil across generation/revision updates.
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let store = PersonalTrackingStore(database: database, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
        let ref = try makeRef(.movie, "550")
        var stream = store.observeMediaDetails(for: ref).makeAsyncIterator()
        let first = try #require(try await stream.next())
        #expect(first.value == nil)

        let aliases = try #require(MediaAliases([ref]))
        let metadata = try #require(MediaItem.PortableMetadata(
            aliases: aliases,
            title: ExactText("Observed Title")
        ))
        _ = try await store.addToLibrary(metadata: metadata)
        let loaded = try #require(try await stream.next())
        #expect(loaded.value?.metadata.title.string == "Observed Title")
        #expect(!loaded.precedes(first))

        try await database.replace { db in
            try PortableStore.clearPortableAndTechnicalTables(db)
        }
        var cleared: FencedValue<MediaDetailsSnapshot?>?
        while let next = try await stream.next() {
            if next.value == nil && next.generation > loaded.generation {
                cleared = next
                break
            }
        }
        #expect(cleared?.value == nil)
    }
}
