import CryptoKit
import Foundation
import GRDB
import os
import Testing
@testable import Bingee

struct CollectionsAndContinueWatchingM23Tests {
    // MARK: - Deterministic Test Clock & TimeZone

    private final class MutableClock: Sendable {
        private let state: OSAllocatedUnfairLock<PortableInstant>

        init(_ initial: PortableInstant) {
            state = OSAllocatedUnfairLock(initialState: initial)
        }

        func now() -> PortableInstant {
            state.withLock { $0 }
        }

        func set(_ next: PortableInstant) {
            state.withLock { $0 = next }
        }
    }

    private final class MutableTimeZone: Sendable {
        private let state: OSAllocatedUnfairLock<TimeZone>

        init(_ initial: TimeZone) {
            state = OSAllocatedUnfairLock(initialState: initial)
        }

        func current() -> TimeZone {
            state.withLock { $0 }
        }

        func set(_ next: TimeZone) {
            state.withLock { $0 = next }
        }
    }

    // MARK: - 1. Collection Membership, Co-Membership, Out-of-Library Favorites, Abandon/Resume & ID Collisions

    @Test func collectionMembershipCoMembershipOutOfLibraryFavoritesAbandonResumeAndSharedExternalIDs() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00Z")
            let t2 = try instant("2026-06-10T11:00:00Z")
            let t3 = try instant("2026-06-10T12:00:00Z")
            let t4 = try instant("2026-06-10T13:00:00Z")
            let t5 = try instant("2026-06-10T14:00:00Z")
            let t6 = try instant("2026-06-10T15:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            // Movie and series sharing the exact same TMDB ID ("777") stay completely independent.
            let movieShared = try mediaRef(.movie, "777")
            let seriesShared = try mediaRef(.tvSeries, "777")
            let movieWatchLater = try mediaRef(.movie, "701")
            let movieOutOfLibFav = try mediaRef(.movie, "702")
            let seriesOutOfLibFav = try mediaRef(.tvSeries, "703")
            let seriesOutOfLibHistorical = try mediaRef(.tvSeries, "704")
            let seriesWatchLater = try mediaRef(.tvSeries, "705")
            let seriesCompletedThenAbandoned = try mediaRef(.tvSeries, "706")
            let seriesHistoricalOnlyPartial = try mediaRef(.tvSeries, "707")

            // Add library members at distinct instants.
            _ = try await store.addToLibrary(metadata: try makeMeta([movieShared], title: "Shared Work Movie"))
            _ = try await store.markMovieWatched(reference: movieShared)
            _ = try await store.addFavorite(reference: movieShared)

            clock.set(t2)
            _ = try await store.addToLibrary(metadata: try makeMeta([seriesShared], title: "Shared Work Series"))
            _ = try await store.addFavorite(reference: seriesShared)

            clock.set(t3)
            _ = try await store.addToLibrary(metadata: try makeMeta([movieWatchLater], title: "Queued Movie"))
            _ = try await store.addFavorite(reference: movieWatchLater)

            clock.set(t4)
            _ = try await store.addToLibrary(metadata: try makeMeta([seriesWatchLater], title: "Queued Series"))
            _ = try await store.addToLibrary(metadata: try makeMeta([seriesCompletedThenAbandoned], title: "Done Then Dropped"))
            _ = try await store.addFavorite(reference: seriesCompletedThenAbandoned)

            clock.set(t5)
            _ = try await store.addToLibrary(metadata: try makeMeta([seriesHistoricalOnlyPartial], title: "Historical Completion Partial"))

            // Out-of-library favorites and out-of-library tracked series.
            clock.set(t6)
            _ = try await store.addFavorite(metadata: try makeMeta([movieOutOfLibFav], title: "Off-Library Fav Movie"))
            _ = try await store.markMovieWatched(reference: movieOutOfLibFav)
            _ = try await store.addFavorite(metadata: try makeMeta([seriesOutOfLibFav], title: "Off-Library Fav Series"))

            let sShared = try seasonRef("7771")
            let epShared1 = try episodeRef("77711")
            let epShared2 = try episodeRef("77712")
            let sDone = try seasonRef("7061")
            let epDone1 = try episodeRef("70611")
            let sHist = try seasonRef("7071")
            let epHist1 = try episodeRef("70711")
            let sOut = try seasonRef("7041")
            let epOut1 = try episodeRef("70411")

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try makeMeta([seriesOutOfLibHistorical], title: "Out of Library Completed"))
                _ = try insertSeason(db, ref: sShared, series: seriesShared, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: epShared1, season: sShared, number: 1, title: "E1", airDate: try civilDate(2026, 1, 1))
                _ = try insertEpisode(db, ref: epShared2, season: sShared, number: 2, title: "E2", airDate: try civilDate(2026, 1, 8))

                _ = try insertSeason(db, ref: sDone, series: seriesCompletedThenAbandoned, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: epDone1, season: sDone, number: 1, title: "Only Ep", airDate: try civilDate(2026, 1, 1))

                // Partial coverage (declared 3, stored 1) with an existing historical series_completion row:
                // historical completion MUST NOT independently place it into Watched!
                _ = try insertSeason(db, ref: sHist, series: seriesHistoricalOnlyPartial, number: 1, declaredCount: 3)
                _ = try insertEpisode(db, ref: epHist1, season: sHist, number: 1, title: "Partial E1", airDate: try civilDate(2026, 1, 1))
                if let histID = try PortableStore.resolveMedia(db, reference: seriesHistoricalOnlyPartial) {
                    try PortableStore.insertMediaFacts(
                        db,
                        id: histID,
                        facts: .init(seriesCompletion: SeriesCompletion(completedAt: t2, watchedDate: nil))
                    )
                }

                // Out-of-library series with full completion must NOT appear in any tracking collection.
                _ = try insertSeason(db, ref: sOut, series: seriesOutOfLibHistorical, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: epOut1, season: sOut, number: 1, title: "Out E1", airDate: try civilDate(2026, 1, 1))
            }

            _ = try await store.markEpisodeWatched(reference: epShared1)
            _ = try await store.markEpisodeWatched(reference: epDone1)
            _ = try await store.markEpisodeWatched(reference: epHist1)
            _ = try await store.markEpisodeWatched(reference: epOut1)

            // Before abandonment: seriesCompletedThenAbandoned is in Watched AND Favorites.
            let beforeAbandon = try await store.collectionsSnapshot()
            #expect(beforeAbandon.watching.map(\.primaryReference) == [seriesHistoricalOnlyPartial, seriesShared])
            #expect(beforeAbandon.watchLater.map(\.primaryReference) == [seriesWatchLater, movieWatchLater])
            #expect(beforeAbandon.watched.map(\.primaryReference) == [seriesCompletedThenAbandoned, movieShared])
            #expect(beforeAbandon.abandoned.isEmpty)
            #expect(Set(beforeAbandon.favorites.map(\.primaryReference)) == Set([
                movieShared, seriesShared, movieWatchLater, seriesCompletedThenAbandoned, movieOutOfLibFav, seriesOutOfLibFav
            ]))

            // Out-of-library completed series appears in ZERO collections.
            let allProjectedRefs = Set(
                (beforeAbandon.watching + beforeAbandon.watchLater + beforeAbandon.watched
                 + beforeAbandon.favorites + beforeAbandon.abandoned).map(\.primaryReference)
            )
            #expect(!allProjectedRefs.contains(seriesOutOfLibHistorical))

            // Out-of-library favorites have nil trackingStatus and isInLibrary == false.
            let offMovieItem = try #require(beforeAbandon.favorites.first { $0.primaryReference == movieOutOfLibFav })
            #expect(offMovieItem.trackingStatus == nil)
            #expect(offMovieItem.isInLibrary == false)
            #expect(offMovieItem.isFavorite == true)
            #expect(offMovieItem.progressFraction == ProgressFraction(watched: 1, total: 1))

            // Partial series with historical completion stays Watching with nil progressFraction (not Watched!).
            let histItem = try #require(beforeAbandon.watching.first { $0.primaryReference == seriesHistoricalOnlyPartial })
            #expect(histItem.trackingStatus == .watching)
            #expect(histItem.seriesProgress?.historicalCompletion == nil) // reconciled away on explicit epHist1 mark
            #expect(histItem.progressFraction == nil)

            // Re-insert historical series_completion directly (simulating provider metadata change after prior completion)
            // and verify historical completion still does NOT place partial series in Watched!
            try await db.write { db in
                let histID = try #require(try PortableStore.resolveMedia(db, reference: seriesHistoricalOnlyPartial))
                try PortableStore.insertMediaFacts(
                    db,
                    id: histID,
                    facts: .init(seriesCompletion: SeriesCompletion(completedAt: t2, watchedDate: nil))
                )
            }
            let withHistorical = try await store.collectionsSnapshot()
            #expect(withHistorical.watching.contains { $0.primaryReference == seriesHistoricalOnlyPartial })
            #expect(!withHistorical.watched.contains { $0.primaryReference == seriesHistoricalOnlyPartial })
            let histItem2 = try #require(withHistorical.watching.first { $0.primaryReference == seriesHistoricalOnlyPartial })
            #expect(histItem2.seriesProgress?.historicalCompletion?.completedAt == t2)

            // Abandon completed series -> moves out of Watched into Abandoned while staying in Favorites.
            #expect(try await store.abandonSeries(reference: seriesCompletedThenAbandoned) == true)
            let afterAbandon = try await store.collectionsSnapshot()
            #expect(afterAbandon.abandoned.map(\.primaryReference) == [seriesCompletedThenAbandoned])
            #expect(!afterAbandon.watched.contains { $0.primaryReference == seriesCompletedThenAbandoned })
            #expect(afterAbandon.favorites.contains { $0.primaryReference == seriesCompletedThenAbandoned })
            #expect(afterAbandon.abandoned.first?.seriesProgress?.historicalCompletion != nil)

            // Resume -> returns to Watched and leaves Abandoned, preserving Favorites and completion.
            #expect(try await store.resumeSeries(reference: seriesCompletedThenAbandoned) == true)
            let afterResume = try await store.collectionsSnapshot()
            #expect(afterResume.abandoned.isEmpty)
            #expect(afterResume.watched.contains { $0.primaryReference == seriesCompletedThenAbandoned })
            #expect(afterResume.favorites.contains { $0.primaryReference == seriesCompletedThenAbandoned })
        }
    }

    // MARK: - 2. Partial Coverage, Known-Empty Seasons, Progress Fractions, Future Episodes & Civil-Day Rollover

    @Test func partialCoverageKnownEmptyProgressFractionsAndCivilDayRolloverWithoutDatabaseWrite() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let day1 = try instant("2026-06-15T23:59:59Z")
            let day2 = try instant("2026-06-16T00:00:00Z")
            let clock = MutableClock(day1)
            let tz = MutableTimeZone(TimeZone(secondsFromGMT: 0)!)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: tz.current)

            let sFullKnownEmpty = try mediaRef(.tvSeries, "801")
            let sPartial = try mediaRef(.tvSeries, "802")
            let sUnverifiedEmpty = try mediaRef(.tvSeries, "803")
            let sAllFuture = try mediaRef(.tvSeries, "804")
            let sNoMetadata = try mediaRef(.tvSeries, "805")
            let sRollover = try mediaRef(.tvSeries, "806")

            let epRoll1 = try episodeRef("80611")
            let epFull1 = try episodeRef("80111")
            let epPart1 = try episodeRef("80211")

            try await db.write { db in
                for (ref, title) in [
                    (sFullKnownEmpty, "Known Empty S2"),
                    (sPartial, "Partial Coverage"),
                    (sUnverifiedEmpty, "Unverified Empty"),
                    (sAllFuture, "All Future"),
                    (sNoMetadata, "No Seasons Yet"),
                    (sRollover, "Midnight Rollover")
                ] {
                    let id = try PortableStore.insertMedia(db, metadata: try makeMeta([ref], title: title))
                    try PortableStore.insertMediaFacts(db, id: id, facts: .init(membership: LibraryMembership(addedAt: day1)))
                }

                // 801: S1 complete (1/1 watched), S2 explicit known-empty (0, isKnownEmpty=true) -> 1/1 Watched.
                let s801_1 = try seasonRef("8011")
                let s801_2 = try seasonRef("8012")
                _ = try insertSeason(db, ref: s801_1, series: sFullKnownEmpty, number: 1, declaredCount: 1)
                _ = try insertSeason(db, ref: s801_2, series: sFullKnownEmpty, number: 2, declaredCount: 0, isKnownEmpty: true)
                _ = try insertEpisode(db, ref: epFull1, season: s801_1, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))

                // 802: S1 declared 5, stored 1, watched 1 -> partial, Watching, progressFraction == nil.
                let s802_1 = try seasonRef("8021")
                _ = try insertSeason(db, ref: s802_1, series: sPartial, number: 1, declaredCount: 5)
                _ = try insertEpisode(db, ref: epPart1, season: s802_1, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))

                // 803: S1 declared 0, isKnownEmpty=false -> unknown coverage, progressFraction == nil.
                let s803_1 = try seasonRef("8031")
                _ = try insertSeason(db, ref: s803_1, series: sUnverifiedEmpty, number: 1, declaredCount: 0, isKnownEmpty: false)

                // 804: S1 declared 1, stored 1, airDate tomorrow -> complete coverage, 0 trackable -> progressFraction == nil.
                let s804_1 = try seasonRef("8041")
                _ = try insertSeason(db, ref: s804_1, series: sAllFuture, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: try episodeRef("80411"), season: s804_1, number: 1, title: "Future E1", airDate: try civilDate(2026, 6, 16))

                // 806: S1 declared 2, E1 aired (watched), E2 airs 2026-06-16 (tomorrow on day1, today on day2).
                let s806_1 = try seasonRef("8061")
                _ = try insertSeason(db, ref: s806_1, series: sRollover, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: epRoll1, season: s806_1, number: 1, title: "Aired E1", airDate: try civilDate(2026, 6, 10))
                _ = try insertEpisode(db, ref: try episodeRef("80612"), season: s806_1, number: 2, title: "Airs June 16", airDate: try civilDate(2026, 6, 16))
            }

            _ = try await store.markEpisodeWatched(reference: epFull1)
            _ = try await store.markEpisodeWatched(reference: epPart1)
            _ = try await store.markEpisodeWatched(reference: epRoll1)

            // Observe collections and Continue Watching across civil-day rollover with ZERO DB mutations.
            var colObs: RefreshableObservation<CollectionsSnapshot>.Iterator? = store.observeCollections().makeAsyncIterator()
            var cwObs: RefreshableObservation<ContinueWatchingSnapshot>.Iterator? = store.observeContinueWatching().makeAsyncIterator()
            defer {
                colObs = nil
                cwObs = nil
            }

            let snapDay1 = try #require(try await colObs?.next())
            let cwDay1 = try #require(try await cwObs?.next())
            #expect(snapDay1.evaluatedOn == (try civilDate(2026, 6, 15)))
            #expect(Set(snapDay1.watched.map(\.primaryReference)) == Set([sFullKnownEmpty, sRollover]))
            #expect(snapDay1.watching.map(\.primaryReference) == [sPartial])
            #expect(Set(snapDay1.watchLater.map(\.primaryReference)) == Set([sUnverifiedEmpty, sAllFuture, sNoMetadata]))
            #expect(cwDay1.entries.isEmpty) // sPartial has 0 unwatched trackable; sRollover is Watched on day1.

            // Verify progressFraction semantics on day1.
            #expect(snapDay1.watched.first { $0.primaryReference == sFullKnownEmpty }?.progressFraction == ProgressFraction(watched: 1, total: 1))
            #expect(snapDay1.watched.first { $0.primaryReference == sRollover }?.progressFraction == ProgressFraction(watched: 1, total: 1))
            #expect(snapDay1.watching.first { $0.primaryReference == sPartial }?.progressFraction == nil)
            #expect(snapDay1.watchLater.first { $0.primaryReference == sUnverifiedEmpty }?.progressFraction == nil)
            #expect(snapDay1.watchLater.first { $0.primaryReference == sAllFuture }?.progressFraction == nil)
            #expect(snapDay1.watchLater.first { $0.primaryReference == sNoMetadata }?.progressFraction == nil)

            // Advance clock across midnight (NO DB write!) and trigger deterministic refresh boundary.
            let revBeforeRollover = try await db.coordinationState().revision
            clock.set(day2)
            store.refreshProjections()

            let snapDay2 = try #require(try await colObs?.next())
            let cwDay2 = try #require(try await cwObs?.next())
            #expect(try await db.coordinationState().revision == revBeforeRollover)
            #expect(snapDay2.evaluatedOn == (try civilDate(2026, 6, 16)))
            #expect(snapDay2.watched.map(\.primaryReference) == [sFullKnownEmpty])
            #expect(Set(snapDay2.watching.map(\.primaryReference)) == Set([sPartial, sRollover]))
            #expect(snapDay2.watching.first { $0.primaryReference == sRollover }?.progressFraction == ProgressFraction(watched: 1, total: 2))
            #expect(snapDay2.watchLater.first { $0.primaryReference == sAllFuture }?.progressFraction == ProgressFraction(watched: 0, total: 1))
            // Historical series_completion on sRollover remains preserved across passive day rollover.
            #expect(snapDay2.watching.first { $0.primaryReference == sRollover }?.seriesProgress?.historicalCompletion != nil)
            // sRollover enters Continue Watching on day2 targeting ep 80612!
            #expect(cwDay2.entries.map(\.seriesReference) == [sRollover])
            #expect(cwDay2.entries.first?.nextEpisode.reference == (try episodeRef("80612")))

            // Timezone change (back to UTC-5 at 00:00:00Z -> still 2026-06-15 locally) rolls back projection deterministically.
            tz.set(TimeZone(secondsFromGMT: -5 * 3600)!)
            store.refreshProjections()
            let snapTzBack = try #require(try await colObs?.next())
            let cwTzBack = try #require(try await cwObs?.next())
            #expect(snapTzBack.evaluatedOn == (try civilDate(2026, 6, 15)))
            #expect(Set(snapTzBack.watched.map(\.primaryReference)) == Set([sFullKnownEmpty, sRollover]))
            #expect(cwTzBack.entries.isEmpty)
        }
    }

    // MARK: - 3. Filtering (Media Kind, Title & OriginalTitle, Unicode Case-Insensitive), All 4 Sorts, Ties & Dashboard Limit

    @Test func filteringUnicodeSearchAllFourSortsMissingRatingsAndTimestampsAndDashboardPreviewLimit() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tPreEpoch = try instant("1969-12-31T23:59:59.999999999Z")
            let tWhole = try instant("2026-06-10T12:00:00Z")
            let tFrac = try instant("2026-06-10T12:00:00.000000001Z")
            let tNewest = try instant("2026-06-12T08:00:00Z")
            let clock = MutableClock(tNewest)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let mCafe = try mediaRef(.movie, "901")
            let sTokyo = try mediaRef(.tvSeries, "902")
            let mAlphaUpper = try mediaRef(.movie, "903")
            let mAlphaLower = try mediaRef(.movie, "904")
            let sHalfA = try mediaRef(.tvSeries, "905")
            let sHalfB = try mediaRef(.tvSeries, "906")
            let sPartialUnknown = try mediaRef(.tvSeries, "907")
            let mUnratedUnknownFav = try mediaRef(.movie, "908")
            let sEqualTitleTie1 = try mediaRef(.tvSeries, "909")
            let sEqualTitleTie2 = try mediaRef(.tvSeries, "910")

            try await db.write { db in
                func addTitle(
                    _ ref: MediaReference,
                    title: String,
                    originalTitle: String? = nil,
                    addedAt: PortableInstant,
                    favAddedAt: PortableInstant?? = nil,
                    rating: Int32? = nil,
                    watchedMovie: Bool = false
                ) throws {
                    let meta = try makeMeta([ref], title: title, originalTitle: originalTitle)
                    let id = try PortableStore.insertMedia(db, metadata: meta)
                    let fav: Favorite? = favAddedAt.map { Favorite(addedAt: $0) }
                    let r: PersonalRating? = rating.flatMap { PersonalRating(value: $0, ratedAt: addedAt, updatedAt: addedAt) }
                    let mv: MovieViewing? = watchedMovie ? MovieViewing(watchedAt: addedAt) : nil
                    try PortableStore.insertMediaFacts(db, id: id, facts: .init(
                        membership: LibraryMembership(addedAt: addedAt),
                        favorite: fav,
                        rating: r,
                        movieViewing: mv
                    ))
                }

                // Note NFC/NFD, eszett, CJK, emoji, and case-folded collisions.
                try addTitle(mCafe, title: "Café Étoile", originalTitle: "Große Straße", addedAt: tWhole, favAddedAt: .some(tFrac), rating: 9, watchedMovie: true)
                try addTitle(sTokyo, title: "Orbit 🎬", originalTitle: "東京ストーリー", addedAt: tFrac, favAddedAt: .some(tWhole), rating: 9)
                try addTitle(mAlphaUpper, title: "Alpha", originalTitle: nil, addedAt: tPreEpoch, favAddedAt: .some(nil), rating: 5, watchedMovie: false)
                try addTitle(mAlphaLower, title: "alpha", originalTitle: "Original Beta", addedAt: tPreEpoch, favAddedAt: .some(nil), rating: 5, watchedMovie: false)
                try addTitle(sHalfA, title: "Delta 1/2", addedAt: tWhole, favAddedAt: .some(tPreEpoch), rating: 7)
                try addTitle(sHalfB, title: "Charlie 2/4", addedAt: tWhole, favAddedAt: .some(tNewest), rating: 7)
                try addTitle(sPartialUnknown, title: "Partial Unknown", addedAt: tWhole, favAddedAt: .some(nil), rating: nil)
                try addTitle(mUnratedUnknownFav, title: "Zeta Unrated", addedAt: tNewest, favAddedAt: .some(nil), rating: nil, watchedMovie: false)
                try addTitle(sEqualTitleTie1, title: "Same", addedAt: tWhole, favAddedAt: .some(tWhole), rating: 8)
                try addTitle(sEqualTitleTie2, title: "Same", addedAt: tWhole, favAddedAt: .some(tWhole), rating: 8)

                // sTokyo: 3/4 watched (0.75)
                let s902 = try seasonRef("9021")
                _ = try insertSeason(db, ref: s902, series: sTokyo, number: 1, declaredCount: 4)
                for i in Int32(1)...4 {
                    let epID = try insertEpisode(db, ref: try episodeRef("9021\(i)"), season: s902, number: i, title: "E\(i)", airDate: try civilDate(2026, 1, i))
                    if i <= 3 { try PortableStore.insertEpisodeViewing(db, id: epID, viewing: EpisodeViewing(watchedAt: tWhole)) }
                }
                // sHalfA: 1/2 watched (0.5)
                let s905 = try seasonRef("9051")
                _ = try insertSeason(db, ref: s905, series: sHalfA, number: 1, declaredCount: 2)
                let ep9051 = try insertEpisode(db, ref: try episodeRef("90511"), season: s905, number: 1, title: "E1", airDate: try civilDate(2026, 1, 1))
                _ = try insertEpisode(db, ref: try episodeRef("90512"), season: s905, number: 2, title: "E2", airDate: try civilDate(2026, 1, 2))
                try PortableStore.insertEpisodeViewing(db, id: ep9051, viewing: EpisodeViewing(watchedAt: tWhole))
                // sHalfB: 2/4 watched (0.5 — exact rational tie with sHalfA!)
                let s906 = try seasonRef("9061")
                _ = try insertSeason(db, ref: s906, series: sHalfB, number: 1, declaredCount: 4)
                for i in Int32(1)...4 {
                    let epID = try insertEpisode(db, ref: try episodeRef("9061\(i)"), season: s906, number: i, title: "E\(i)", airDate: try civilDate(2026, 1, i))
                    if i <= 2 { try PortableStore.insertEpisodeViewing(db, id: epID, viewing: EpisodeViewing(watchedAt: tWhole)) }
                }
                // sPartialUnknown: declared 5, stored 1, watched 1 -> nil progressFraction
                let s907 = try seasonRef("9071")
                _ = try insertSeason(db, ref: s907, series: sPartialUnknown, number: 1, declaredCount: 5)
                let ep9071 = try insertEpisode(db, ref: try episodeRef("90711"), season: s907, number: 1, title: "E1", airDate: try civilDate(2026, 1, 1))
                try PortableStore.insertEpisodeViewing(db, id: ep9071, viewing: EpisodeViewing(watchedAt: tWhole))
            }

            let snapshot = try await store.collectionsSnapshot()

            // 1. Favorites default ordering: known newest first (exact nanos!), then unknown, case-folded title, exact title, primaryReference.
            // Known: sHalfB (tNewest) -> mCafe (tFrac) -> sTokyo (tWhole, "Orbit") vs sEqualTitleTie1/2 (tWhole, "Same" 909 < 910) -> sHalfA (tPreEpoch)
            // Unknown: mAlphaUpper ("Alpha" < "alpha" scalar) -> mAlphaLower ("alpha") -> sPartialUnknown ("Partial Unknown") -> mUnratedUnknownFav ("Zeta Unrated")
            #expect(snapshot.favorites.map(\.primaryReference) == [
                sHalfB, mCafe, sTokyo, sEqualTitleTie1, sEqualTitleTie2, sHalfA,
                mAlphaUpper, mAlphaLower, sPartialUnknown, mUnratedUnknownFav
            ])

            // 2. Dashboard preview limit == 7, counts reflect full total == 10!
            let preview = snapshot.dashboardPreview()
            #expect(preview.limit == 7)
            #expect(preview.counts.favorites == 10)
            #expect(preview.favorites.count == 7)
            #expect(preview.favorites.map(\.primaryReference) == Array(snapshot.favorites.prefix(7)).map(\.primaryReference))

            // 3. Media-type filters.
            let favMovies = snapshot.items(in: .favorites, filter: CollectionFilter(mediaFilter: .moviesOnly))
            #expect(favMovies.allSatisfy { $0.kind == .movie })
            #expect(favMovies.count == 4)
            let favSeries = snapshot.items(in: .favorites, filter: CollectionFilter(mediaFilter: .seriesOnly))
            #expect(favSeries.allSatisfy { $0.kind == .tvSeries })
            #expect(favSeries.count == 6)

            // 4. Case-insensitive & Unicode search across title AND originalTitle (including NFD, eszett, CJK, emoji, whitespace trim).
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "  cafe\u{0301}  ")).map(\.primaryReference) == [mCafe])
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "STRASSE")).map(\.primaryReference) == [mCafe])
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "東京")).map(\.primaryReference) == [sTokyo])
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "🎬")).map(\.primaryReference) == [sTokyo])
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "original BETA")).map(\.primaryReference) == [mAlphaLower])
            #expect(snapshot.items(in: .favorites, filter: CollectionFilter(searchQuery: "   ")).count == 10)

            // 5. Title ascending with exact-title & qualified-identity tie-breakers.
            let byTitle = snapshot.items(in: .favorites, filter: CollectionFilter(sort: .titleAscending))
            #expect(byTitle.map(\.primaryReference) == [
                mAlphaUpper, mAlphaLower, mCafe, sHalfB, sHalfA, sTokyo, sPartialUnknown,
                sEqualTitleTie1, sEqualTitleTie2, mUnratedUnknownFav
            ])

            // 6. Rating descending, unrated last, deterministic ties.
            let byRating = snapshot.items(in: .favorites, filter: CollectionFilter(sort: .ratingDescending))
            #expect(byRating.map(\.primaryReference) == [
                mCafe, sTokyo, sEqualTitleTie1, sEqualTitleTie2, sHalfB, sHalfA,
                mAlphaUpper, mAlphaLower, sPartialUnknown, mUnratedUnknownFav
            ])

            // 7. Progress fraction descending (exact rationals: 1/1 -> 3/4 -> 2/4 == 1/2 -> 0/1 -> nil last!).
            // Note sHalfB ("Charlie 2/4") ties rationally with sHalfA ("Delta 1/2"), so title tie-breaker puts Charlie before Delta!
            // Unwatched movies (0/1) sort before unknown-progress series (sPartialUnknown, sEqualTitleTie1/2 which have no seasons)!
            let byProgress = snapshot.items(in: .favorites, filter: CollectionFilter(sort: .progressDescending))
            #expect(byProgress.map(\.primaryReference) == [
                mCafe,              // 1/1
                sTokyo,             // 3/4
                sHalfB,             // 2/4 (0.5, "Charlie 2/4")
                sHalfA,             // 1/2 (0.5, "Delta 1/2")
                mAlphaUpper,        // 0/1 ("Alpha")
                mAlphaLower,        // 0/1 ("alpha")
                mUnratedUnknownFav, // 0/1 ("Zeta Unrated")
                sPartialUnknown,    // nil ("Partial Unknown")
                sEqualTitleTie1,    // nil ("Same", 909)
                sEqualTitleTie2     // nil ("Same", 910)
            ])
        }
    }

    // MARK: - 4. Persisted Six Collection Display Modes, Reopen, Observation, No-Op Revision & v1/v2/v3 Backup Round-Trip

    @Test func collectionDisplayModesIndependentPersistenceObservationNoOpAndBackupRoundTrip() async throws {
        try await withDatabaseLocation { url in
            let exportClock = try instant("2026-06-15T12:00:00Z")
            let db1 = try AppDatabase.makeDatabase(at: url)
            let store1 = PersonalTrackingStore(database: db1, clock: { exportClock }, timeZone: { TimeZone(secondsFromGMT: 0)! })

            // Seed non-default unrelated portable preferences to ensure display mode updates preserve them.
            let baselinePrefs = PortablePreferences(
                theme: .dark,
                language: .italian,
                hideEpisodeSpoilers: true,
                displayModes: PortablePreferences.DisplayModes(),
                notificationLeadDays: .seven,
                notifyMovieReleases: false,
                notifySeasonPremieres: true,
                notifyEpisodeAirings: false
            )
            try await db1.write { db in
                try PortableStore.setPreferences(db, baselinePrefs)
            }

            var modeObs: AsyncValueObservation<PortablePreferences.DisplayModes>.Iterator? =
                store1.observeCollectionDisplayModes().makeAsyncIterator()
            let initialModes = try #require(try await modeObs?.next())
            #expect(initialModes == PortablePreferences.DisplayModes())

            // Independently toggle every single one of the 6 display modes.
            let targetModes: [(PortablePreferences.CollectionDisplayPreference, PortablePreferences.DisplayMode)] = [
                (.watchedMovies, .grid),
                (.watchedTvSeries, .grid),
                (.watchLaterMovies, .grid),
                (.watchLaterTvSeries, .grid),
                (.favoritesMovies, .grid),
                (.favoritesTvSeries, .grid)
            ]

            for (pref, mode) in targetModes {
                let revBefore = try await db1.coordinationState().revision
                let updated = try await store1.setCollectionDisplayMode(mode, for: pref)
                #expect(updated[pref] == mode)
                #expect(try await db1.coordinationState().revision == revBefore + 1)
                let observed = try #require(try await modeObs?.next())
                #expect(observed == updated)

                // No-op repeat MUST NOT bump revision!
                let revAfterChange = try await db1.coordinationState().revision
                let repeated = try await store1.setCollectionDisplayMode(mode, for: pref)
                #expect(repeated == updated)
                #expect(try await db1.coordinationState().revision == revAfterChange)
            }

            // Flip three back to .list to create an asymmetric 6-mode configuration.
            _ = try await store1.setCollectionDisplayMode(.list, for: .watchedTvSeries)
            _ = try await modeObs?.next()
            _ = try await store1.setCollectionDisplayMode(.list, for: .watchLaterMovies)
            _ = try await modeObs?.next()
            _ = try await store1.setCollectionDisplayMode(.list, for: .favoritesMovies)
            _ = try await modeObs?.next()

            let expectedModes = PortablePreferences.DisplayModes(
                watchedMovies: .grid,
                watchedTvSeries: .list,
                watchLaterMovies: .list,
                watchLaterTvSeries: .grid,
                favoritesMovies: .list,
                favoritesTvSeries: .grid
            )
            let prefsBeforeClose = try await store1.portablePreferences()
            #expect(prefsBeforeClose == baselinePrefs.updating(displayModes: expectedModes))

            // Close observation and reopen DB from disk to verify persistence.
            modeObs = nil
            try db1.close()

            let db2 = try AppDatabase.makeDatabase(at: url)
            defer { try? db2.close() }
            let store2 = PersonalTrackingStore(database: db2, clock: { exportClock }, timeZone: { TimeZone(secondsFromGMT: 0)! })
            #expect(try await store2.portablePreferences() == baselinePrefs.updating(displayModes: expectedModes))

            // Verify rollback when portable_preferences UPDATE fails.
            try await db2.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER test_abort_pref_update BEFORE UPDATE ON portable_preferences
                    BEGIN SELECT RAISE(ABORT, 'injected pref failure'); END;
                    """)
            }
            let revBeforeFail = try await db2.coordinationState().revision
            await #expect(throws: (any Error).self) {
                _ = try await store2.setCollectionDisplayMode(.grid, for: .watchedTvSeries)
            }
            #expect(try await db2.coordinationState().revision == revBeforeFail)
            #expect(try await store2.collectionDisplayModes() == expectedModes)
            try await db2.write { db in
                try db.execute(sql: "DROP TRIGGER test_abort_pref_update")
            }

            // Add tracking facts and verify canonical v3 export -> restore -> re-export byte identity.
            let movieRef = try mediaRef(.movie, "1201")
            let seriesRef = try mediaRef(.tvSeries, "1202")
            let s1Ref = try seasonRef("12021")
            let ep1Ref = try episodeRef("120211")
            let ep2Ref = try episodeRef("120212")
            _ = try await store2.addToLibrary(metadata: try makeMeta([movieRef], title: "Mode Test Movie", originalTitle: "Orig Mode Movie"))
            _ = try await store2.addFavorite(reference: movieRef)
            _ = try await store2.addToLibrary(metadata: try makeMeta([seriesRef], title: "Mode Test Series"))
            try await db2.write { db in
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: ep1Ref, season: s1Ref, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: ep2Ref, season: s1Ref, number: 2, title: "E2", airDate: try civilDate(2026, 6, 2))
            }
            _ = try await store2.markEpisodeWatched(reference: ep1Ref)

            let originExporter = BackupExportService(database: db2, clock: { exportClock })
            let originExport = try await originExporter.exportCanonicalV3()
            let originFileURL = url.deletingLastPathComponent().appendingPathComponent("m23-origin-v3.json")
            try originExport.data.write(to: originFileURL, options: .atomic)

            try await withDatabaseLocation { restoredURL in
                let restoredDB = try AppDatabase.makeDatabase(at: restoredURL)
                defer { try? restoredDB.close() }
                let restoreService = BackupRestoreService(
                    database: restoredDB,
                    clock: { exportClock },
                    timeZone: { TimeZone(secondsFromGMT: 0)! }
                )
                let plan = try await restoreService.prepareImport(from: originFileURL)
                let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
                let restoreOutcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
                #expect(restoreOutcome.didCommitDatabaseChanges)

                let restoredStore = PersonalTrackingStore(database: restoredDB, clock: { exportClock }, timeZone: { TimeZone(secondsFromGMT: 0)! })
                #expect(try await restoredStore.portablePreferences() == baselinePrefs.updating(displayModes: expectedModes))
                let restoredCW = try await restoredStore.continueWatchingSnapshot()
                #expect(restoredCW.entries.map(\.seriesReference) == [seriesRef])
                #expect(restoredCW.entries.first?.nextEpisode.reference == ep2Ref)

                let restoredExporter = BackupExportService(database: restoredDB, clock: { exportClock })
                let reExport = try await restoredExporter.exportCanonicalV3()
                #expect(reExport.data == originExport.data)

                if let exportDir = ProcessInfo.processInfo.environment["BINGEE_M23_COMPARE_EXPORT_DIR"], !exportDir.isEmpty {
                    let dirURL = URL(fileURLWithPath: exportDir, isDirectory: true)
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    try originExport.data.write(to: dirURL.appendingPathComponent("m23-origin-v3.json"), options: .atomic)
                    try reExport.data.write(to: dirURL.appendingPathComponent("m23-restored-v3.json"), options: .atomic)
                }

                // Verify legacy v1 and v2 backup restores default all 6 display modes to LIST.
                let root = try ConformanceHarnessSupport.repositoryRoot()
                for legacyFixture in [
                    "ios-bootstrap-v2/backup/fixtures/valid-minimal.json",
                    "ios-bootstrap-v2/backup/fixtures/valid-v2-parity.json"
                ] {
                    let legacyURL = root.appendingPathComponent(legacyFixture)
                    let legacyPlan = try await restoreService.prepareImport(from: legacyURL)
                    let legacyConfirmation: BackupRestoreConfirmation
                    if legacyPlan.preview.exportEligibility.isExportable {
                        legacyConfirmation = .confirmReplaceAllPortableData(for: legacyPlan)
                    } else {
                        legacyConfirmation = .confirmReplaceAllPortableDataAllowingImportOnly(
                            for: legacyPlan,
                            acknowledgingReasons: legacyPlan.preview.exportEligibility.blockingReasons
                        )
                    }
                    let legacyOutcome = try await restoreService.applyRestore(plan: legacyPlan, confirmation: legacyConfirmation)
                    #expect(legacyOutcome.didCommitDatabaseChanges)
                    #expect(try await restoredStore.collectionDisplayModes() == PortablePreferences.DisplayModes())
                }
            }
        }
    }

    // MARK: - 5. Continue Watching: Gaps, Season Boundaries, Specials, Exact R-01 Ordering, Ties & Exclusions

    @Test func continueWatchingGapsSeasonBoundariesSpecialsExactNanosecondsPositionalTiesAndExclusions() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let todayInstant = try instant("2026-06-15T12:00:00Z")
            let tPreEpoch = try instant("1969-12-31T23:59:59.999999999Z")
            let tWhole = try instant("2026-06-10T12:00:00Z")
            let tMillis = try instant("2026-06-10T12:00:00.125Z")
            let tMicros = try instant("2026-06-10T12:00:00.125001Z")
            let tNanos = try instant("2026-06-10T12:00:00.125001009Z")
            let tSpecialNewer = try instant("2026-06-15T11:59:59.999999999Z")

            let store = PersonalTrackingStore(database: db, clock: { todayInstant }, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let sGap = try mediaRef(.tvSeries, "1501")
            let sBoundary = try mediaRef(.tvSeries, "1502")
            let sTiePos = try mediaRef(.tvSeries, "1503")
            let sTitleTieA = try mediaRef(.tvSeries, "1504")
            let sTitleTieB = try mediaRef(.tvSeries, "1505")
            let sFutureOnlyWatched = try mediaRef(.tvSeries, "1506")
            let sSpecialOnlyWatched = try mediaRef(.tvSeries, "1507")
            let sCaughtUpPartial = try mediaRef(.tvSeries, "1508")
            let sCompletedWithSpecialUnwatched = try mediaRef(.tvSeries, "1509")
            let sAbandoned = try mediaRef(.tvSeries, "1510")
            let sWatchLater = try mediaRef(.tvSeries, "1511")
            let mMovie = try mediaRef(.movie, "1512")

            try await db.write { db in
                func insertLib(_ ref: MediaReference, title: String, abandoned: Bool = false) throws {
                    let id = try PortableStore.insertMedia(db, metadata: try makeMeta([ref], title: title))
                    try PortableStore.insertMediaFacts(db, id: id, facts: .init(
                        membership: LibraryMembership(addedAt: tWhole),
                        isAbandoned: abandoned
                    ))
                }

                try insertLib(sGap, title: "Gap Series")
                try insertLib(sBoundary, title: "Boundary Series")
                try insertLib(sTiePos, title: "Equal Timestamp Tie")
                try insertLib(sTitleTieA, title: "Same Watch Time")
                try insertLib(sTitleTieB, title: "Same Watch Time")
                try insertLib(sFutureOnlyWatched, title: "Future Watched Only")
                try insertLib(sSpecialOnlyWatched, title: "Special Watched Only")
                try insertLib(sCaughtUpPartial, title: "Partial Caught Up")
                try insertLib(sCompletedWithSpecialUnwatched, title: "Completed Regular Unwatched Special")
                try insertLib(sAbandoned, title: "Abandoned Active", abandoned: true)
                try insertLib(sWatchLater, title: "Watch Later Series")
                try insertLib(mMovie, title: "Excluded Movie")

                // 1501 Gap Series: S0E1 watched at tSpecialNewer (must be ignored!), S1E1 unwatched, S1E2 watched at tWhole, S1E3 watched at tNanos.
                // Expected: next = S1E1, lastWatched = S1E3 (tNanos > tWhole, ignoring S0E1).
                let s1501_0 = try seasonRef("15010")
                let s1501_1 = try seasonRef("15011")
                _ = try insertSeason(db, ref: s1501_0, series: sGap, number: 0, declaredCount: 1)
                _ = try insertSeason(db, ref: s1501_1, series: sGap, number: 1, declaredCount: 3)
                let ep150101 = try insertEpisode(db, ref: try episodeRef("150101"), season: s1501_0, number: 1, title: "Special", airDate: try civilDate(2026, 1, 1))
                _ = try insertEpisode(db, ref: try episodeRef("150111"), season: s1501_1, number: 1, title: "S1E1 Unwatched", airDate: try civilDate(2026, 1, 2))
                let ep150112 = try insertEpisode(db, ref: try episodeRef("150112"), season: s1501_1, number: 2, title: "S1E2 Whole", airDate: try civilDate(2026, 1, 3))
                let ep150113 = try insertEpisode(db, ref: try episodeRef("150113"), season: s1501_1, number: 3, title: "S1E3 Nanos", airDate: try civilDate(2026, 1, 4))
                try PortableStore.insertEpisodeViewing(db, id: ep150101, viewing: EpisodeViewing(watchedAt: tSpecialNewer))
                try PortableStore.insertEpisodeViewing(db, id: ep150112, viewing: EpisodeViewing(watchedAt: tWhole))
                try PortableStore.insertEpisodeViewing(db, id: ep150113, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1502 Boundary Series: S1E1 watched at tMicros, S2E1 unwatched (aired), S2E2 future.
                let s1502_1 = try seasonRef("15021")
                let s1502_2 = try seasonRef("15022")
                _ = try insertSeason(db, ref: s1502_1, series: sBoundary, number: 1, declaredCount: 1)
                _ = try insertSeason(db, ref: s1502_2, series: sBoundary, number: 2, declaredCount: 2)
                let ep150211 = try insertEpisode(db, ref: try episodeRef("150211"), season: s1502_1, number: 1, title: "S1E1", airDate: try civilDate(2026, 1, 1))
                _ = try insertEpisode(db, ref: try episodeRef("150221"), season: s1502_2, number: 1, title: "S2E1 Next", airDate: try civilDate(2026, 6, 15))
                _ = try insertEpisode(db, ref: try episodeRef("150222"), season: s1502_2, number: 2, title: "S2E2 Future", airDate: try civilDate(2026, 6, 20))
                try PortableStore.insertEpisodeViewing(db, id: ep150211, viewing: EpisodeViewing(watchedAt: tMicros))

                // 1503 Equal Timestamp Tie: S1E1, S1E2, S2E1 all watched at tMillis; S2E2 unwatched -> lastWatched MUST be S2E1!
                let s1503_1 = try seasonRef("15031")
                let s1503_2 = try seasonRef("15032")
                _ = try insertSeason(db, ref: s1503_1, series: sTiePos, number: 1, declaredCount: 2)
                _ = try insertSeason(db, ref: s1503_2, series: sTiePos, number: 2, declaredCount: 2)
                let ep150311 = try insertEpisode(db, ref: try episodeRef("150311"), season: s1503_1, number: 1, title: "S1E1", airDate: nil)
                let ep150312 = try insertEpisode(db, ref: try episodeRef("150312"), season: s1503_1, number: 2, title: "S1E2", airDate: nil)
                let ep150321 = try insertEpisode(db, ref: try episodeRef("150321"), season: s1503_2, number: 1, title: "S2E1 Highest Pos", airDate: nil)
                _ = try insertEpisode(db, ref: try episodeRef("150322"), season: s1503_2, number: 2, title: "S2E2 Next", airDate: nil)
                try PortableStore.insertEpisodeViewing(db, id: ep150311, viewing: EpisodeViewing(watchedAt: tMillis))
                try PortableStore.insertEpisodeViewing(db, id: ep150312, viewing: EpisodeViewing(watchedAt: tMillis))
                try PortableStore.insertEpisodeViewing(db, id: ep150321, viewing: EpisodeViewing(watchedAt: tMillis))

                // 1504 & 1505: Same pre-epoch watched timestamp and identical title -> tie-break by qualified primaryReference ("1504" < "1505").
                for (ref, sStr, e1Str, e2Str) in [
                    (sTitleTieA, "15041", "150411", "150412"),
                    (sTitleTieB, "15051", "150511", "150512")
                ] {
                    let sR = try seasonRef(sStr)
                    _ = try insertSeason(db, ref: sR, series: ref, number: 1, declaredCount: 2)
                    let e1 = try insertEpisode(db, ref: try episodeRef(e1Str), season: sR, number: 1, title: "E1", airDate: try civilDate(1969, 12, 1))
                    _ = try insertEpisode(db, ref: try episodeRef(e2Str), season: sR, number: 2, title: "E2", airDate: try civilDate(1969, 12, 8))
                    try PortableStore.insertEpisodeViewing(db, id: e1, viewing: EpisodeViewing(watchedAt: tPreEpoch))
                }

                // 1506: Only watched episode was moved to the future -> excluded from CW (0 watched trackable).
                let s1506_1 = try seasonRef("15061")
                _ = try insertSeason(db, ref: s1506_1, series: sFutureOnlyWatched, number: 1, declaredCount: 2)
                let ep150611 = try insertEpisode(db, ref: try episodeRef("150611"), season: s1506_1, number: 1, title: "Future Watched", airDate: try civilDate(2026, 7, 1))
                _ = try insertEpisode(db, ref: try episodeRef("150612"), season: s1506_1, number: 2, title: "Aired Unwatched", airDate: try civilDate(2026, 6, 1))
                try PortableStore.insertEpisodeViewing(db, id: ep150611, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1507: Only special watched -> Watch Later, excluded.
                let s1507_0 = try seasonRef("15070")
                let s1507_1 = try seasonRef("15071")
                _ = try insertSeason(db, ref: s1507_0, series: sSpecialOnlyWatched, number: 0, declaredCount: 1)
                _ = try insertSeason(db, ref: s1507_1, series: sSpecialOnlyWatched, number: 1, declaredCount: 1)
                let ep150701 = try insertEpisode(db, ref: try episodeRef("150701"), season: s1507_0, number: 1, title: "Special", airDate: nil)
                _ = try insertEpisode(db, ref: try episodeRef("150711"), season: s1507_1, number: 1, title: "Reg", airDate: nil)
                try PortableStore.insertEpisodeViewing(db, id: ep150701, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1508: Partial caught up -> no unwatched eligible regular episode -> excluded.
                let s1508_1 = try seasonRef("15081")
                _ = try insertSeason(db, ref: s1508_1, series: sCaughtUpPartial, number: 1, declaredCount: 5)
                let ep150811 = try insertEpisode(db, ref: try episodeRef("150811"), season: s1508_1, number: 1, title: "E1", airDate: nil)
                try PortableStore.insertEpisodeViewing(db, id: ep150811, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1509: Completed regular + unwatched special -> excluded.
                let s1509_0 = try seasonRef("15090")
                let s1509_1 = try seasonRef("15091")
                _ = try insertSeason(db, ref: s1509_0, series: sCompletedWithSpecialUnwatched, number: 0, declaredCount: 1)
                _ = try insertSeason(db, ref: s1509_1, series: sCompletedWithSpecialUnwatched, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: try episodeRef("150901"), season: s1509_0, number: 1, title: "Unwatched Special", airDate: nil)
                let ep150911 = try insertEpisode(db, ref: try episodeRef("150911"), season: s1509_1, number: 1, title: "E1", airDate: nil)
                try PortableStore.insertEpisodeViewing(db, id: ep150911, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1510: Abandoned mid-watch -> excluded.
                let s1510_1 = try seasonRef("15101")
                _ = try insertSeason(db, ref: s1510_1, series: sAbandoned, number: 1, declaredCount: 2)
                let ep151011 = try insertEpisode(db, ref: try episodeRef("151011"), season: s1510_1, number: 1, title: "E1", airDate: nil)
                _ = try insertEpisode(db, ref: try episodeRef("151012"), season: s1510_1, number: 2, title: "E2", airDate: nil)
                try PortableStore.insertEpisodeViewing(db, id: ep151011, viewing: EpisodeViewing(watchedAt: tNanos))

                // 1511: Watch Later -> excluded.
                let s1511_1 = try seasonRef("15111")
                _ = try insertSeason(db, ref: s1511_1, series: sWatchLater, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: try episodeRef("151111"), season: s1511_1, number: 1, title: "E1", airDate: nil)
            }

            let cw = try await store.continueWatchingSnapshot()
            // Exact R-01 descending instant order:
            // sGap (tNanos) -> sBoundary (tMicros) -> sTiePos (tMillis) -> sTitleTieA (tPreEpoch, "1504") -> sTitleTieB (tPreEpoch, "1505")
            #expect(cw.entries.map(\.seriesReference) == [sGap, sBoundary, sTiePos, sTitleTieA, sTitleTieB])

            // Verify gap entry (next = S1E1 before lastWatched = S1E3, ignoring S0E1!).
            let gapEntry = cw.entries[0]
            #expect(gapEntry.nextEpisode.reference == (try episodeRef("150111")))
            #expect(gapEntry.nextEpisode.seasonReference == (try seasonRef("15011")))
            #expect(gapEntry.nextEpisode.seasonNumber == SeasonNumber(1))
            #expect(gapEntry.nextEpisode.episodeNumber == EpisodeNumber(1))
            #expect(gapEntry.lastWatched.episode.reference == (try episodeRef("150113")))
            #expect(gapEntry.lastWatched.watchedAt == tNanos)

            // Verify season boundary entry (next = S2E1, excluding future S2E2 from progress denominator).
            let boundaryEntry = cw.entries[1]
            #expect(boundaryEntry.nextEpisode.reference == (try episodeRef("150221")))
            #expect(boundaryEntry.nextEpisode.seasonReference == (try seasonRef("15022")))
            #expect(boundaryEntry.nextEpisode.seasonNumber == SeasonNumber(2))
            #expect(boundaryEntry.nextEpisode.episodeNumber == EpisodeNumber(1))
            #expect(boundaryEntry.progressFraction == ProgressFraction(watched: 1, total: 2))

            // Verify equal-timestamp positional tie-breaker selects S2E1 (highest regular position).
            let tieEntry = cw.entries[2]
            #expect(tieEntry.lastWatched.episode.reference == (try episodeRef("150321")))
            #expect(tieEntry.lastWatched.episode.seasonNumber == SeasonNumber(2))
            #expect(tieEntry.lastWatched.episode.episodeNumber == EpisodeNumber(1))
            #expect(tieEntry.nextEpisode.reference == (try episodeRef("150322")))
        }
    }

    // MARK: - 6. Atomic Mark-Next, Concurrency, Stale Targets, Restore Fencing, Conditional Undo & Completion Rollback

    @Test func atomicMarkNextConcurrencyStaleTargetsRestoreFencingConditionalUndoAndRollback() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-15T10:00:00Z")
            let t2 = try instant("2026-06-15T11:00:00.250Z")
            let t3 = try instant("2026-06-15T12:00:00.500Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "2001")
            let s1Ref = try seasonRef("20011")
            let ep1Ref = try episodeRef("200111")
            let ep2Ref = try episodeRef("200112")
            let ep3Ref = try episodeRef("200113")
            let unrelatedMovie = try mediaRef(.movie, "2002")

            try await db.write { db in
                let sID = try PortableStore.insertMedia(db, metadata: try makeMeta([seriesRef], title: "Atomic Mark-Next Series"))
                try PortableStore.insertMediaFacts(db, id: sID, facts: .init(
                    membership: LibraryMembership(addedAt: t1),
                    favorite: Favorite(addedAt: t1),
                    rating: PersonalRating(value: 9, ratedAt: t1, updatedAt: t1)
                ))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 3)
                let e1 = try insertEpisode(db, ref: ep1Ref, season: s1Ref, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: ep2Ref, season: s1Ref, number: 2, title: "E2", airDate: try civilDate(2026, 6, 2))
                _ = try insertEpisode(db, ref: ep3Ref, season: s1Ref, number: 3, title: "E3", airDate: try civilDate(2026, 6, 3))
                try PortableStore.insertEpisodeViewing(db, id: e1, viewing: EpisodeViewing(watchedAt: t1))

                let mID = try PortableStore.insertMedia(db, metadata: try makeMeta([unrelatedMovie], title: "Unrelated Movie"))
                try PortableStore.insertMediaFacts(db, id: mID, facts: .init(
                    membership: LibraryMembership(addedAt: t1),
                    rating: PersonalRating(value: 8, ratedAt: t1, updatedAt: t1)
                ))
            }

            // 1. Concurrent mark-next attempts on the exact same ContinueWatchingEntry:
            //    exactly ONE marks E2 and receives an Undo token; the other is rejected and NEVER marks E3!
            clock.set(t2)
            let snap1 = try await store.continueWatchingSnapshot()
            let entryE2 = try #require(snap1.entries.first)
            #expect(entryE2.nextEpisode.reference == ep2Ref)

            async let attemptA = store.markNextEpisodeWatched(for: entryE2)
            async let attemptB = store.markNextEpisodeWatched(for: entryE2)
            let outcomes = try await [attemptA, attemptB]
            let markedResults = outcomes.compactMap { outcome -> EpisodeMarkResult? in
                if case .marked(let res) = outcome { return res }
                return nil
            }
            let rejectedReasons = outcomes.compactMap { outcome -> ContinueWatchingMarkNextRejection? in
                if case .rejected(let reason) = outcome { return reason }
                return nil
            }
            #expect(markedResults.count == 1)
            #expect(rejectedReasons.count == 1)
            #expect(rejectedReasons[0] == .targetEpisodeMismatch(expected: ep2Ref, actual: ep3Ref))
            #expect(try await store.episodeViewing(for: ep2Ref) == EpisodeViewing(watchedAt: t2))
            #expect(try await store.episodeViewing(for: ep3Ref) == nil)

            // 2. Valid Undo immediately reverses E2 and restores E2 as next episode without touching unrelated facts.
            let tokenE2 = try #require(markedResults[0].undoToken)
            #expect(try await store.undoEpisodeMark(tokenE2) == .undone(episode: ep2Ref, removedWatchedAt: t2))
            #expect(try await store.episodeViewing(for: ep2Ref) == nil)
            #expect(try await store.rating(for: seriesRef)?.value == 9)
            #expect(try await store.favorite(for: seriesRef) == Favorite(addedAt: t1))
            #expect(try await store.rating(for: unrelatedMovie)?.value == 8)

            // 3. Stale target after conflicting progress mutation (unmarking E1 shifts next or drops from CW).
            let snapBeforeConflict = try await store.continueWatchingSnapshot()
            let staleEntryE2 = try #require(snapBeforeConflict.entries.first)
            _ = try await store.markEpisodeUnwatched(reference: ep1Ref)
            let revAfterUnmark = try await db.coordinationState().revision
            let staleUnmarkOutcome = try await store.markNextEpisodeWatched(for: staleEntryE2)
            #expect(staleUnmarkOutcome == .rejected(.seriesNotEligible))
            #expect(try await store.episodeViewing(for: ep2Ref) == nil)
            #expect(try await db.coordinationState().revision == revAfterUnmark)

            // Re-watch E1, test metadata change (E2 airDate moved to future -> E3 becomes current next -> E2 mark-next rejected!).
            _ = try await store.markEpisodeWatched(reference: ep1Ref)
            let snapBeforeMeta = try await store.continueWatchingSnapshot()
            let metaEntryE2 = try #require(snapBeforeMeta.entries.first)
            let futureAir = try civilDate(2026, 7, 1)
            try await db.write { db in
                try db.execute(
                    sql: "UPDATE episodes SET air_day = ? WHERE source = 'TMDB' AND external_id = 200112",
                    arguments: [futureAir.epochDay]
                )
            }
            let revAfterMeta = try await db.coordinationState().revision
            let metaOutcome = try await store.markNextEpisodeWatched(for: metaEntryE2)
            #expect(metaOutcome == .rejected(.targetEpisodeMismatch(expected: ep2Ref, actual: ep3Ref)))
            #expect(try await store.episodeViewing(for: ep2Ref) == nil)
            #expect(try await store.episodeViewing(for: ep3Ref) == nil)
            #expect(try await db.coordinationState().revision == revAfterMeta)

            // Restore E2 airDate back to aired; test strict requireExactRevision after unrelated mutation.
            let pastAir = try civilDate(2026, 6, 2)
            try await db.write { db in
                try db.execute(
                    sql: "UPDATE episodes SET air_day = ? WHERE source = 'TMDB' AND external_id = 200112",
                    arguments: [pastAir.epochDay]
                )
            }
            let snapStrict = try await store.continueWatchingSnapshot()
            let strictEntry = try #require(snapStrict.entries.first)
            _ = try await store.setRating(10, for: unrelatedMovie)
            let currentRev = try await db.coordinationState().revision
            let strictOutcome = try await store.markNextEpisodeWatched(for: strictEntry, requireExactRevision: true)
            #expect(strictOutcome == .rejected(.staleMutationRevision(expected: strictEntry.snapshotRevision, actual: currentRev)))
            #expect(try await store.episodeViewing(for: ep2Ref) == nil)

            // 4. Mark E2, then edit E2 watched date -> Undo MUST be rejected and edited record preserved!
            let snapForEdit = try await store.continueWatchingSnapshot()
            let editEntry = try #require(snapForEdit.entries.first)
            let markE2 = try await store.markNextEpisodeWatched(for: editEntry)
            guard case .marked(let markE2Res) = markE2, let editUndoToken = markE2Res.undoToken else {
                Issue.record("Expected mark-next to succeed for E2")
                return
            }
            let edited = try await store.editEpisodeWatchedDate(
                for: ep2Ref,
                expectedWatchedAt: markE2Res.viewing.watchedAt,
                to: try civilDate(2026, 6, 14)
            )
            let undoAfterEdit = try await store.undoEpisodeMark(editUndoToken)
            if case .rejected(.staleMutationRevision) = undoAfterEdit {
                // expected
            } else {
                Issue.record("Expected staleMutationRevision, got \(undoAfterEdit)")
            }
            #expect(try await store.episodeViewing(for: ep2Ref) == edited)

            // 5. Final episode completion reconciliation + rollback on failure + valid Undo reverses completion!
            clock.set(t3)
            let snapFinal = try await store.continueWatchingSnapshot()
            let entryE3 = try #require(snapFinal.entries.first)
            #expect(entryE3.nextEpisode.reference == ep3Ref)

            // Inject failure during series_completion INSERT -> atomic rollback of episode_viewing & revision.
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER test_abort_cw_completion BEFORE INSERT ON series_completion
                    BEGIN SELECT RAISE(ABORT, 'injected completion failure'); END;
                    """)
            }
            let revBeforeAbort = try await db.coordinationState().revision
            await #expect(throws: (any Error).self) {
                _ = try await store.markNextEpisodeWatched(for: entryE3)
            }
            #expect(try await store.episodeViewing(for: ep3Ref) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)
            #expect(try await db.coordinationState().revision == revBeforeAbort)
            try await db.write { db in
                try db.execute(sql: "DROP TRIGGER test_abort_cw_completion")
            }

            // Now execute mark-next on final episode E3 -> completes series atomically!
            let completeOutcome = try await store.markNextEpisodeWatched(for: entryE3)
            guard case .marked(let completeRes) = completeOutcome, let completeToken = completeRes.undoToken else {
                Issue.record("Expected final mark-next to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t3, watchedDate: nil))
            #expect(try await store.continueWatchingSnapshot().entries.isEmpty)
            #expect(try await store.collectionsSnapshot().watched.map(\.primaryReference) == [seriesRef])

            // Valid Undo reverses BOTH episode_viewing AND series_completion atomically!
            #expect(try await store.undoEpisodeMark(completeToken) == .undone(episode: ep3Ref, removedWatchedAt: t3))
            #expect(try await store.episodeViewing(for: ep3Ref) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)
            #expect(try await store.continueWatchingSnapshot().entries.map(\.nextEpisode.reference) == [ep3Ref])
            #expect(try await store.collectionsSnapshot().watching.map(\.primaryReference) == [seriesRef])

            // 6. Failed/rolled-back restore AND successful restore both invalidate stale mark-next & Undo tokens!
            let snapBeforeRestore = try await store.continueWatchingSnapshot()
            let preRestoreEntry = try #require(snapBeforeRestore.entries.first)
            let failedReplace = await db.replaceDetailed { _, _ in
                throw PersonalTrackingError.invalidMetadata
            }
            if case .failure(.rolledBackAfterAdmission(_, let newGen)) = failedReplace {
                let outcomeAfterFailedRestore = try await store.markNextEpisodeWatched(for: preRestoreEntry)
                #expect(outcomeAfterFailedRestore == .rejected(.staleRestoreGeneration(
                    expected: preRestoreEntry.snapshotGeneration,
                    actual: newGen
                )))
            } else {
                Issue.record("Expected rolledBackAfterAdmission")
            }

            // Now capture fresh snapshot, mark E3, run a real BackupRestoreService replace, and verify Undo is rejected.
            let freshSnap = try await store.continueWatchingSnapshot()
            let freshEntry = try #require(freshSnap.entries.first)
            let preReplaceMark = try await store.markNextEpisodeWatched(for: freshEntry)
            guard case .marked(let preReplaceRes) = preReplaceMark, let preReplaceToken = preReplaceRes.undoToken else {
                Issue.record("Expected mark-next before restore to succeed")
                return
            }

            let exporter = BackupExportService(database: db, clock: { t3 })
            let exported = try await exporter.exportCanonicalV3()
            let exportURL = url.deletingLastPathComponent().appendingPathComponent("cw-undo-restore-snapshot.json")
            try exported.data.write(to: exportURL, options: .atomic)
            let restorer = BackupRestoreService(database: db, clock: { t3 }, timeZone: { TimeZone(secondsFromGMT: 0)! })
            let plan = try await restorer.prepareImport(from: exportURL)
            let conf = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
            let restoreOutcome = try await restorer.applyRestore(plan: plan, confirmation: conf)
            #expect(restoreOutcome.didCommitDatabaseChanges)

            let genAfterRestore = try await db.coordinationState().generation
            #expect(try await store.undoEpisodeMark(preReplaceToken) == .rejected(.staleRestoreGeneration(
                expected: preReplaceToken.restoreGeneration,
                actual: genAfterRestore
            )))
            // Restored episode viewing for E3 survives rejected Undo!
            #expect(try await store.episodeViewing(for: ep3Ref) == EpisodeViewing(watchedAt: t3))
        }
    }

    // MARK: - 7. Coherent Committed Observations (Collections, Preview, Continue Watching)

    @Test func coherentCommittedObservationsSuppressRolledBackWritesAndTrackMutations() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-15T10:00:00Z")
            let t2 = try instant("2026-06-15T11:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "3001")
            let s1Ref = try seasonRef("30011")
            let ep1Ref = try episodeRef("300111")
            let ep2Ref = try episodeRef("300112")
            let epFutureRef = try episodeRef("300113")

            var colObs: RefreshableObservation<CollectionsSnapshot>.Iterator? = store.observeCollections().makeAsyncIterator()
            var previewObs: RefreshableObservation<CollectionsDashboardPreview>.Iterator? =
                store.observeCollectionsDashboardPreview().makeAsyncIterator()
            var cwObs: RefreshableObservation<ContinueWatchingSnapshot>.Iterator? =
                store.observeContinueWatching().makeAsyncIterator()
            defer {
                colObs = nil
                previewObs = nil
                cwObs = nil
            }

            let initCol = try #require(try await colObs?.next())
            let initPreview = try #require(try await previewObs?.next())
            let initCW = try #require(try await cwObs?.next())
            #expect(initCol.counts == CollectionCounts(watching: 0, watchLater: 0, watched: 0, favorites: 0, abandoned: 0))
            #expect(initPreview.counts == initCol.counts)
            #expect(initCW.entries.isEmpty)

            // Add series + seasons/episodes atomically -> Watch Later.
            try await db.write { db in
                let id = try PortableStore.insertMedia(db, metadata: try makeMeta([seriesRef], title: "Observed Series"))
                try PortableStore.insertMediaFacts(db, id: id, facts: .init(membership: LibraryMembership(addedAt: t1)))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 3)
                _ = try insertEpisode(db, ref: ep1Ref, season: s1Ref, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: ep2Ref, season: s1Ref, number: 2, title: "E2", airDate: try civilDate(2026, 6, 2))
                _ = try insertEpisode(db, ref: epFutureRef, season: s1Ref, number: 3, title: "E3 Future", airDate: try civilDate(2026, 7, 1))
            }

            let afterAdd = try #require(try await colObs?.next())
            let afterAddPreview = try #require(try await previewObs?.next())
            _ = try await cwObs?.next() // revision incremented; still empty
            #expect(afterAdd.watchLater.map(\.primaryReference) == [seriesRef])
            #expect(afterAddPreview.counts.watchLater == 1)

            // Failed future-episode mark MUST NOT emit; subsequent valid mark E1 moves Watch Later -> Watching & enters CW!
            await #expect(throws: PersonalTrackingError.futureEpisodeNotTrackable(
                airDate: try civilDate(2026, 7, 1),
                today: try civilDate(2026, 6, 15)
            )) {
                _ = try await store.markEpisodeWatched(reference: epFutureRef)
            }

            clock.set(t2)
            _ = try await store.markEpisodeWatched(reference: ep1Ref)
            let afterMark1 = try #require(try await colObs?.next())
            let afterMark1Preview = try #require(try await previewObs?.next())
            let afterMark1CW = try #require(try await cwObs?.next())
            #expect(afterMark1.watching.map(\.primaryReference) == [seriesRef])
            #expect(afterMark1.watchLater.isEmpty)
            #expect(afterMark1Preview.watching.map(\.primaryReference) == [seriesRef])
            #expect(afterMark1CW.entries.map(\.seriesReference) == [seriesRef])
            #expect(afterMark1CW.entries.first?.nextEpisode.reference == ep2Ref)
            #expect(afterMark1.restoreGeneration == afterMark1CW.restoreGeneration)
            #expect(afterMark1.mutationRevision == afterMark1CW.mutationRevision)
        }
    }

    // MARK: - 8. Deterministic CONF-G/H Fixture Verification (M2.3 Fixture & Immutable parity-projection.json)

    @Test func deterministicConfGHFixturesAndImmutableParityProjectionMatchExpectedOracle() async throws {
        let root = try ConformanceHarnessSupport.repositoryRoot()

        // A. Verify immutable ios-bootstrap-v2 valid-v3-parity.json against parity-projection.json (R-01 oracle!).
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let parityClock = try instant("2026-06-02T12:00:00Z")
            let rome = try #require(TimeZone(identifier: "Europe/Rome"))
            let parityURL = root.appendingPathComponent("ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json")
            let restorer = BackupRestoreService(database: db, clock: { parityClock }, timeZone: { rome })
            let plan = try await restorer.prepareImport(from: parityURL)
            let conf = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
            let restoreOutcome = try await restorer.applyRestore(plan: plan, confirmation: conf)
            #expect(restoreOutcome.didCommitDatabaseChanges)

            let store = PersonalTrackingStore(database: db, clock: { parityClock }, timeZone: { rome })
            let cw = try await store.continueWatchingSnapshot()
            // parity-projection.json: series TMDB:1399 ("Orbite"), latest = 112 (R-01 exact nanos), next = 113.
            #expect(cw.entries.count == 1)
            let entry = try #require(cw.entries.first)
            #expect(entry.seriesReference == (try mediaRef(.tvSeries, "1399")))
            #expect(entry.lastWatched.episode.reference == (try episodeRef("112")))
            #expect(entry.nextEpisode.reference == (try episodeRef("113")))
            #expect(entry.nextEpisode.seasonNumber == SeasonNumber(1))
            #expect(entry.nextEpisode.episodeNumber == EpisodeNumber(3))

            // Verify collections on valid-v3-parity.json:
            // Library members: SERIES:1399 (Watching) and SERIES:1401 (Abandoned).
            // Favorites: MOVIE:1399 (out-of-library favorite!).
            // SERIES:1400 is out-of-library completed -> excluded from all collections!
            let cols = try await store.collectionsSnapshot()
            #expect(cols.watching.map(\.primaryReference) == [try mediaRef(.tvSeries, "1399")])
            #expect(cols.abandoned.map(\.primaryReference) == [try mediaRef(.tvSeries, "1401")])
            #expect(cols.favorites.map(\.primaryReference) == [try mediaRef(.movie, "1399")])
            #expect(cols.watchLater.isEmpty)
            #expect(cols.watched.isEmpty)
        }

        // B. Verify new deterministic M2.3 CONF-G/H prep fixture against its independent JSON oracle.
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let fixtureURL = root.appendingPathComponent("BingeeTests/Fixtures/M23/m23-collections-continue-watching-v3.json")
            let expectedBytes = try Data(contentsOf: root.appendingPathComponent("BingeeTests/Fixtures/M23/m23-collections-continue-watching-expected.json"))
            let expected = try JSONDecoder().decode(M23ExpectedOracle.self, from: expectedBytes)

            let day1Clock = try instant(expected.snapshots[0].clock)
            let clock = MutableClock(day1Clock)
            let restorer = BackupRestoreService(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })
            let plan = try await restorer.prepareImport(from: fixtureURL)
            let conf = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
            let restoreOutcome = try await restorer.applyRestore(plan: plan, confirmation: conf)
            #expect(restoreOutcome.didCommitDatabaseChanges)

            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            for expectedSnap in expected.snapshots {
                clock.set(try instant(expectedSnap.clock))
                let cols = try await store.collectionsSnapshot()
                #expect(cols.evaluatedOn.iso8601 == expectedSnap.evaluatedOn)
                #expect(cols.watching.map(Self.refKey) == expectedSnap.collections.watching)
                #expect(cols.watchLater.map(Self.refKey) == expectedSnap.collections.watchLater)
                #expect(cols.watched.map(Self.refKey) == expectedSnap.collections.watched)
                #expect(cols.favorites.map(Self.refKey) == expectedSnap.collections.favorites)
                #expect(cols.abandoned.map(Self.refKey) == expectedSnap.collections.abandoned)

                let allItems = cols.watching + cols.watchLater + cols.watched + cols.favorites + cols.abandoned
                var itemByKey: [String: CollectionItem] = [:]
                for item in allItems {
                    itemByKey[Self.refKey(item)] = item
                }
                for (key, expectedFrac) in expectedSnap.progressFractions {
                    let item = try #require(itemByKey[key])
                    if let expectedFrac {
                        #expect(item.progressFraction == ProgressFraction(watched: expectedFrac.watched, total: expectedFrac.total))
                    } else {
                        #expect(item.progressFraction == nil)
                    }
                }

                let cw = try await store.continueWatchingSnapshot()
                #expect(cw.entries.count == expectedSnap.continueWatching.count)
                for (actual, exp) in zip(cw.entries, expectedSnap.continueWatching) {
                    #expect(actual.seriesReference.identifier.canonical.string == exp.seriesExternalId)
                    #expect(actual.nextEpisode.reference.identifier.canonical.string == exp.nextEpisodeExternalId)
                    #expect(actual.nextEpisode.seasonNumber.value == exp.nextSeasonNumber)
                    #expect(actual.nextEpisode.episodeNumber.value == exp.nextEpisodeNumber)
                    #expect(actual.lastWatched.episode.reference.identifier.canonical.string == exp.lastWatchedEpisodeExternalId)
                    #expect(actual.lastWatched.watchedAt.iso8601 == exp.lastWatchedAt)
                }

                if let expModes = expectedSnap.displayModes {
                    let modes = try await store.collectionDisplayModes()
                    #expect(modes.watchedMovies.rawValue == expModes.watchedMovies)
                    #expect(modes.watchedTvSeries.rawValue == expModes.watchedTvSeries)
                    #expect(modes.watchLaterMovies.rawValue == expModes.watchLaterMovies)
                    #expect(modes.watchLaterTvSeries.rawValue == expModes.watchLaterTvSeries)
                    #expect(modes.favoritesMovies.rawValue == expModes.favoritesMovies)
                    #expect(modes.favoritesTvSeries.rawValue == expModes.favoritesTvSeries)
                }
            }
        }
    }

    // MARK: - 9. Large-Library Projection Measurement & EXPLAIN QUERY PLAN Evidence

    @Test func largeLibraryProjectionMeasurementsAndExplainQueryPlanEvidence() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let baseInstant = try instant("2026-06-15T12:00:00Z")
            let airedDay = try civilDate(2026, 6, 1)
            let futureDay = try civilDate(2026, 7, 1)

            // Populate representative large library:
            // - 200 library movies (100 watched, 100 watchLater; 40 favorites)
            // - 300 library series x 4 seasons x 10 episodes = 12,000 episodes:
            //   - 120 Watching (mid-progress, eligible for Continue Watching)
            //   - 60 Watched (complete)
            //   - 60 Watch Later (0 watched)
            //   - 30 Abandoned (mid-progress)
            //   - 30 Partial-coverage Watching (caught up on stored rows, excluded from CW)
            // - 100 disposable cache-only media rows (must NOT be scanned by candidate queries!)
            try await db.write { db in
                let insertMedia = try db.makeStatement(sql: """
                    INSERT INTO media (kind, title, original_title, overview, poster_url, release_day, runtime_minutes)
                    VALUES (?, ?, ?, NULL, NULL, ?, ?)
                    """)
                let insertAlias = try db.makeStatement(sql: """
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', ?, ?, ?, 0)
                    """)
                let insertLib = try db.makeStatement(sql: """
                    INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, ?, 0)
                    """)
                let insertFav = try db.makeStatement(sql: """
                    INSERT INTO favorites (media_id, added_s, added_ns) VALUES (?, ?, 0)
                    """)
                let insertRating = try db.makeStatement(sql: """
                    INSERT INTO ratings (media_id, value, rated_s, rated_ns, updated_s, updated_ns) VALUES (?, ?, ?, 0, ?, 0)
                    """)
                let insertMovieView = try db.makeStatement(sql: """
                    INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, 0, NULL)
                    """)
                let insertAbandoned = try db.makeStatement(sql: """
                    INSERT INTO abandoned_series (media_id) VALUES (?)
                    """)
                let insertSeasonStmt = try db.makeStatement(sql: """
                    INSERT INTO seasons (media_id, source, external_id, position, declared_count, is_known_empty)
                    VALUES (?, 'TMDB', ?, ?, ?, 0)
                    """)
                let insertEpisodeStmt = try db.makeStatement(sql: """
                    INSERT INTO episodes (season_id, source, external_id, position, title, air_day)
                    VALUES (?, 'TMDB', ?, ?, ?, ?)
                    """)
                let insertEpView = try db.makeStatement(sql: """
                    INSERT INTO episode_viewing (episode_id, watched_s, watched_ns) VALUES (?, ?, ?)
                    """)

                for i in 1...200 {
                    let title = Data("Movie Title \(i)".utf8)
                    let orig = Data("Original Movie \(i)".utf8)
                    try insertMedia.execute(arguments: ["MOVIE", title, orig, airedDay.epochDay, 100])
                    let mediaID = db.lastInsertedRowID
                    try insertAlias.execute(arguments: ["MOVIE", Int64(10_000 + i), mediaID])
                    try insertLib.execute(arguments: [mediaID, baseInstant.epochSeconds - Int64(i)])
                    if i <= 100 {
                        try insertMovieView.execute(arguments: [mediaID, baseInstant.epochSeconds - Int64(i)])
                    }
                    if i <= 40 {
                        try insertFav.execute(arguments: [mediaID, baseInstant.epochSeconds - Int64(i)])
                    }
                    if i % 2 == 0 {
                        let ratingVal = Int32((i % 10) + 1)
                        try insertRating.execute(arguments: [mediaID, ratingVal, baseInstant.epochSeconds, baseInstant.epochSeconds])
                    }
                }

                var nextSeasonExt: Int64 = 500_000
                var nextEpExt: Int64 = 1_000_000
                for i in 1...300 {
                    let title = Data("Series Title \(i)".utf8)
                    let orig = Data("Original Series \(i)".utf8)
                    try insertMedia.execute(arguments: ["SERIES", title, orig, airedDay.epochDay, nil])
                    let mediaID = db.lastInsertedRowID
                    try insertAlias.execute(arguments: ["SERIES", Int64(20_000 + i), mediaID])
                    try insertLib.execute(arguments: [mediaID, baseInstant.epochSeconds - Int64(i)])
                    if i <= 60 {
                        try insertFav.execute(arguments: [mediaID, baseInstant.epochSeconds - Int64(i)])
                    }
                    let isAbandoned = i > 240 && i <= 270
                    if isAbandoned {
                        try insertAbandoned.execute(arguments: [mediaID])
                    }
                    let isPartial = i > 270
                    for sNum in Int32(1)...4 {
                        nextSeasonExt += 1
                        let declared: Int32 = isPartial ? 12 : 10
                        try insertSeasonStmt.execute(arguments: [mediaID, nextSeasonExt, sNum, declared])
                        let seasonID = db.lastInsertedRowID
                        for epNum in Int32(1)...10 {
                            nextEpExt += 1
                            let air: Int64 = (sNum == 4 && epNum == 10 && i <= 120) ? futureDay.epochDay : airedDay.epochDay
                            try insertEpisodeStmt.execute(arguments: [
                                seasonID, nextEpExt, epNum, Data("S\(sNum)E\(epNum)".utf8), air
                            ])
                            let epID = db.lastInsertedRowID

                            let shouldWatch: Bool
                            if i <= 120 {
                                // Watching & Continue Watching eligible (first 2 seasons watched, S3-S4 unwatched).
                                shouldWatch = sNum <= 2
                            } else if i <= 180 {
                                // Watched complete.
                                shouldWatch = true
                            } else if i <= 240 {
                                // Watch Later.
                                shouldWatch = false
                            } else if i <= 270 {
                                // Abandoned mid-watch.
                                shouldWatch = sNum == 1
                            } else {
                                // Partial caught up (all 10 stored episodes watched, declared 12 -> Watching, not CW).
                                shouldWatch = true
                            }
                            if shouldWatch {
                                try insertEpView.execute(arguments: [
                                    epID,
                                    baseInstant.epochSeconds - Int64(i * 100) + Int64(sNum * 10 + epNum),
                                    Int32((i * 1_000) % 1_000_000_000)
                                ])
                            }
                        }
                    }
                }

                // 100 disposable cache-only media rows outside library and favorites.
                for i in 1...100 {
                    try insertMedia.execute(arguments: ["MOVIE", Data("Cache Only \(i)".utf8), nil, airedDay.epochDay, 90])
                    let mediaID = db.lastInsertedRowID
                    try insertAlias.execute(arguments: ["MOVIE", Int64(90_000 + i), mediaID])
                }
            }

            // Capture EXPLAIN QUERY PLAN for every set-based projection query.
            let day = airedDay.epochDay
            let queryPlans: [(name: String, details: [String])] = try await db.read { db in
                let queries: [(String, String, StatementArguments)] = [
                    ("collectionCandidates", PersonalTrackingStore.ProjectionSQL.collectionCandidates, []),
                    ("collectionSeriesSeasons", PersonalTrackingStore.ProjectionSQL.collectionSeriesSeasons, [day, day, day, day]),
                    ("continueWatchingSeriesHeaders", PersonalTrackingStore.ProjectionSQL.continueWatchingSeriesHeaders, []),
                    ("continueWatchingSeriesSeasons", PersonalTrackingStore.ProjectionSQL.continueWatchingSeriesSeasons, [day, day, day, day]),
                    ("continueWatchingNextEpisodes", PersonalTrackingStore.ProjectionSQL.continueWatchingNextEpisodes, [day]),
                    ("continueWatchingLastWatchedEpisodes", PersonalTrackingStore.ProjectionSQL.continueWatchingLastWatchedEpisodes, [day])
                ]
                return try queries.map { name, sql, args in
                    let details = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: args)
                        .map { $0["detail"] as String }
                    return (name, details)
                }
            }

            // Verify every query uses indexed SEARCH on media/seasons/episodes/episode_viewing/media_aliases
            // (never a full SCAN media or SCAN episodes).
            for (name, details) in queryPlans {
                let joined = details.joined(separator: " | ")
                #expect(!joined.contains("SCAN media "), "Unexpected full media scan in \(name): \(joined)")
                #expect(!joined.contains("SCAN m "), "Unexpected full media alias scan in \(name): \(joined)")
                #expect(!joined.contains("SCAN s "), "Unexpected full seasons scan in \(name): \(joined)")
                #expect(!joined.contains("SCAN e "), "Unexpected full episodes scan in \(name): \(joined)")
                print("[M2.3 EXPLAIN] \(name): \(joined)")
            }

            let store = PersonalTrackingStore(database: db, clock: { baseInstant }, timeZone: { TimeZone(secondsFromGMT: 0)! })
            let clockMonotonic = ContinuousClock()

            let tColStart = clockMonotonic.now
            let cols = try await store.collectionsSnapshot()
            let tColElapsed = tColStart.duration(to: clockMonotonic.now)

            let tFilterStart = clockMonotonic.now
            let filtered = cols.items(
                in: .watching,
                filter: CollectionFilter(mediaFilter: .seriesOnly, searchQuery: "series title 1", sort: .progressDescending)
            )
            let tFilterElapsed = tFilterStart.duration(to: clockMonotonic.now)

            let tCWStart = clockMonotonic.now
            let cw = try await store.continueWatchingSnapshot()
            let tCWElapsed = tCWStart.duration(to: clockMonotonic.now)

            #expect(cols.counts == CollectionCounts(
                watching: 150,   // 120 active + 30 partial
                watchLater: 160, // 100 movies + 60 series
                watched: 160,    // 100 movies + 60 series
                favorites: 100,  // 40 movies + 60 series
                abandoned: 30
            ))
            #expect(cols.dashboardPreview().watching.count == 7)
            #expect(cw.entries.count == 120)
            #expect(!filtered.isEmpty)

            print("[M2.3 PERF] 500 lib titles / 12,000 eps / 100 cache-only: collections=\(tColElapsed), filter+sort=\(tFilterElapsed), continueWatching=\(tCWElapsed)")
        }
    }

    // MARK: - Helpers & Oracle Decoders

    private struct M23ExpectedOracle: Decodable {
        struct Fraction: Decodable {
            let watched: Int
            let total: Int
        }
        struct Collections: Decodable {
            let watching: [String]
            let watchLater: [String]
            let watched: [String]
            let favorites: [String]
            let abandoned: [String]
        }
        struct CWItem: Decodable {
            let seriesExternalId: String
            let nextEpisodeExternalId: String
            let nextSeasonNumber: Int32
            let nextEpisodeNumber: Int32
            let lastWatchedEpisodeExternalId: String
            let lastWatchedAt: String
        }
        struct DisplayModes: Decodable {
            let watchedMovies: String
            let watchedTvSeries: String
            let watchLaterMovies: String
            let watchLaterTvSeries: String
            let favoritesMovies: String
            let favoritesTvSeries: String
        }
        struct Snapshot: Decodable {
            let label: String
            let clock: String
            let timeZone: String
            let evaluatedOn: String
            let collections: Collections
            let progressFractions: [String: Fraction?]
            let continueWatching: [CWItem]
            let displayModes: DisplayModes?
        }
        let snapshots: [Snapshot]
    }

    private static func refKey(_ item: CollectionItem) -> String {
        "\(item.primaryReference.kind.portableName):\(item.primaryReference.identifier.canonical.string)"
    }

    private func tmdbID(_ literal: String) throws -> ExternalIdentifier {
        try #require(ExternalIdentifier(provider: .tmdb, literal: literal))
    }

    private func mediaRef(_ kind: MediaKind, _ literal: String) throws -> MediaReference {
        MediaReference(kind: kind, identifier: try tmdbID(literal))
    }

    private func seasonRef(_ literal: String) throws -> SeasonReference {
        SeasonReference(identifier: try tmdbID(literal))
    }

    private func episodeRef(_ literal: String) throws -> EpisodeReference {
        EpisodeReference(identifier: try tmdbID(literal))
    }

    private func makeMeta(
        _ refs: [MediaReference],
        title: String,
        originalTitle: String? = nil,
        releaseDate: CivilDate? = nil
    ) throws -> MediaItem.PortableMetadata {
        let aliases = try #require(MediaAliases(refs))
        return try #require(MediaItem.PortableMetadata(
            aliases: aliases,
            title: ExactText(title),
            originalTitle: originalTitle.map(ExactText.init),
            releaseDate: releaseDate
        ))
    }

    @discardableResult
    private func insertSeason(
        _ db: Database,
        ref: SeasonReference,
        series: MediaReference,
        number: Int32,
        declaredCount: Int32?,
        isKnownEmpty: Bool = false
    ) throws -> SeasonLocalID {
        let seasonNumber = try #require(SeasonNumber(number))
        let identity = try #require(SeasonIdentity(reference: ref, series: series, number: seasonNumber))
        let coverage = declaredCount.flatMap { SeasonCoverage(declaredEpisodeCount: $0, isKnownEmpty: isKnownEmpty) }
        return try PortableStore.insertSeason(db, identity: identity, metadata: .init(), coverage: coverage)
    }

    @discardableResult
    private func insertEpisode(
        _ db: Database,
        ref: EpisodeReference,
        season: SeasonReference,
        number: Int32,
        title: String,
        airDate: CivilDate?
    ) throws -> EpisodeLocalID {
        let epNumber = try #require(EpisodeNumber(number))
        return try PortableStore.insertEpisode(
            db,
            identity: EpisodeIdentity(reference: ref, season: season, number: epNumber),
            metadata: .init(title: ExactText(title), airDate: airDate)
        )
    }

    private func civilDate(_ year: Int32, _ month: Int32, _ day: Int32) throws -> CivilDate {
        try #require(CivilDate(year: year, month: month, day: day))
    }

    private func instant(_ iso: String) throws -> PortableInstant {
        try #require(PortableInstant(iso8601: iso))
    }
}
