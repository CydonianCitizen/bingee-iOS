import CryptoKit
import Foundation
import GRDB
import os
import Testing
@testable import Bingee

struct PersonalTrackingM21Tests {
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

    // MARK: - M2.01: Membership & Favorites

    @Test func membershipAndFavoriteIdempotenceLeadingZerosAndAliases() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-01T10:00:00.123456789Z")
            let t2 = try instant("2026-06-02T11:30:00.999Z")
            let t3 = try instant("2026-06-03T12:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let refPrimary = try mediaRef(.movie, "550")
            let refLeadingZeros = try mediaRef(.movie, "000550")
            let refAlias = try mediaRef(.movie, "90550")
            #expect(refPrimary == refLeadingZeros)

            let poster = ExactText("https://image.tmdb.org/t/p/w500/poster550.jpg")
            let genre = try #require(GenreLabel(name: ExactText("Drama"), identity: GenreIdentity(provider: .tmdb, id: 18)))
            let meta = try makeMeta(
                [refPrimary, refAlias],
                title: "Synthetic Movie 550",
                originalTitle: "Synthetic Original 550",
                overview: "Offline overview",
                posterURL: poster,
                releaseDate: try civilDate(2020, 5, 15),
                runtime: RuntimeMinutes(125),
                genres: [genre]
            )

            // 1. Atomic insert of metadata + membership.
            let added = try await store.addToLibrary(metadata: meta)
            #expect(added.membership == LibraryMembership(addedAt: t1))
            #expect(try await store.membership(for: refPrimary) == LibraryMembership(addedAt: t1))
            #expect(try await store.membership(for: refLeadingZeros) == LibraryMembership(addedAt: t1))
            #expect(try await store.membership(for: refAlias) == LibraryMembership(addedAt: t1))
            let revAfterFirstAdd = try await db.coordinationState().revision

            // 2. Repeated add by reference, leading-zero ref, alias, and identical metadata preserves addedAt & revision.
            clock.set(t2)
            #expect(try await store.addToLibrary(reference: refPrimary) == LibraryMembership(addedAt: t1))
            #expect(try await store.addToLibrary(reference: refLeadingZeros) == LibraryMembership(addedAt: t1))
            #expect(try await store.addToLibrary(reference: refAlias) == LibraryMembership(addedAt: t1))
            let readded = try await store.addToLibrary(metadata: meta)
            #expect(readded.localID == added.localID)
            #expect(readded.membership == LibraryMembership(addedAt: t1))
            #expect(try await db.coordinationState().revision == revAfterFirstAdd)

            // 3. Re-add with minimal metadata preserves richer fields and local ID.
            let minimalMeta = try simpleMeta(refAlias, title: "Synthetic Movie 550")
            let readdedMinimal = try await store.addToLibrary(metadata: minimalMeta)
            #expect(readdedMinimal.localID == added.localID)
            #expect(readdedMinimal.membership == LibraryMembership(addedAt: t1))
            let persistedMeta = try await db.read { try PortableStore.media($0, id: added.localID) }
            #expect(persistedMeta == meta)

            // 4. Unsupported non-TMDB poster URL is stripped to nil on local creation.
            let badPosterRef = try mediaRef(.movie, "551")
            let badPosterMeta = try makeMeta(
                [badPosterRef],
                title: "Stripped Poster Movie",
                posterURL: ExactText("https://example.invalid/poster.jpg")
            )
            let strippedResult = try await store.addToLibrary(metadata: badPosterMeta)
            let storedBadPoster = try await db.read { try PortableStore.media($0, id: strippedResult.localID)?.posterURL }
            #expect(storedBadPoster == nil)

            // 5. Favorite idempotence, toggle, and timestamp clear.
            clock.set(t2)
            let fav1 = try await store.addFavorite(reference: refPrimary)
            #expect(fav1 == Favorite(addedAt: t2))
            let revAfterFav = try await db.coordinationState().revision

            clock.set(t3)
            #expect(try await store.addFavorite(reference: refAlias) == Favorite(addedAt: t2))
            #expect(try await db.coordinationState().revision == revAfterFav)

            // Toggle off clears favorite & timestamp.
            #expect(try await store.toggleFavorite(reference: refAlias) == nil)
            #expect(try await store.favorite(for: refPrimary) == nil)
            #expect(try await store.removeFavorite(reference: refPrimary) == false)

            // Toggle back on records new timestamp t3.
            #expect(try await store.toggleFavorite(reference: refLeadingZeros) == Favorite(addedAt: t3))
            #expect(try await store.favorite(for: refAlias) == Favorite(addedAt: t3))

            // 6. Legacy favorite with unknown (nil) timestamp survives repeated favorite-on.
            let legacyRef = try mediaRef(.tvSeries, "777")
            try await db.write { db in
                let id = try PortableStore.insertMedia(db, metadata: try simpleMeta(legacyRef, title: "Legacy Nil Favorite Series"))
                try PortableStore.insertMediaFacts(db, id: id, facts: .init(favorite: Favorite(addedAt: nil)))
            }
            let revBeforeLegacyFav = try await db.coordinationState().revision
            let legacyFav = try await store.addFavorite(reference: legacyRef)
            #expect(legacyFav == Favorite(addedAt: nil))
            #expect(try await db.coordinationState().revision == revBeforeLegacyFav)
            #expect(try await store.removeFavorite(reference: legacyRef) == true)
            #expect(try await store.addFavorite(reference: legacyRef) == Favorite(addedAt: t3))
        }
    }

    @Test func removingMembershipClearsAbandonmentAndPreservesAllPersonalFactsAndRetention() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-01T08:00:00Z")
            let t2 = try instant("2026-06-02T09:00:00.500Z")
            let store = PersonalTrackingStore(database: db, clock: { t2 }, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "800")
            let movieRef = try mediaRef(.movie, "801")
            let seasonRef = SeasonReference(identifier: try tmdbID("8001"))
            let episodeRef = EpisodeReference(identifier: try tmdbID("80001"))
            let seriesRetention = try #require(PortableStore.ImportRetention(
                sourceVersion: .v2,
                reasons: [.metadataOnly, .positiveSeriesRuntime]
            ))
            let movieRetention = try #require(PortableStore.ImportRetention(
                sourceVersion: .v2,
                reasons: [.metadataOnly]
            ))

            let (seriesID, movieID, epID): (MediaLocalID, MediaLocalID, EpisodeLocalID) = try await db.write { db in
                let sMeta = try makeMeta(
                    [seriesRef],
                    title: "Retained Series 800",
                    runtime: RuntimeMinutes(48)
                )
                let sID = try PortableStore.insertMedia(db, metadata: sMeta, retention: seriesRetention)
                try PortableStore.insertMediaFacts(db, id: sID, facts: .init(
                    membership: LibraryMembership(addedAt: t1),
                    favorite: Favorite(addedAt: t1),
                    rating: PersonalRating(value: 9, ratedAt: t1, updatedAt: t1),
                    seriesCompletion: SeriesCompletion(completedAt: t1, watchedDate: CivilDate(year: 2026, month: 5, day: 1)),
                    isAbandoned: true
                ))
                let seasonNum = try #require(SeasonNumber(1))
                let seasonIdentity = try #require(SeasonIdentity(
                    reference: seasonRef,
                    series: seriesRef,
                    number: seasonNum
                ))
                _ = try PortableStore.insertSeason(db, identity: seasonIdentity, metadata: .init(), coverage: SeasonCoverage(declaredEpisodeCount: 1))
                let epNum = try #require(EpisodeNumber(1))
                let eID = try PortableStore.insertEpisode(
                    db,
                    identity: EpisodeIdentity(reference: episodeRef, season: seasonRef, number: epNum),
                    metadata: .init(title: ExactText("Pilot"))
                )
                try PortableStore.insertEpisodeViewing(db, id: eID, viewing: EpisodeViewing(watchedAt: t1))

                let mMeta = try makeMeta(
                    [movieRef],
                    title: "Retained Movie 801",
                    releaseDate: try civilDate(2021, 4, 10),
                    runtime: RuntimeMinutes(110)
                )
                let mID = try PortableStore.insertMedia(db, metadata: mMeta, retention: movieRetention)
                try PortableStore.insertMediaFacts(db, id: mID, facts: .init(
                    membership: LibraryMembership(addedAt: t1),
                    favorite: Favorite(addedAt: t1),
                    rating: PersonalRating(value: 8, ratedAt: t1, updatedAt: t1),
                    movieViewing: MovieViewing(watchedAt: t1, watchedDate: CivilDate(year: 2026, month: 5, day: 2))
                ))
                return (sID, mID, eID)
            }

            // Remove series membership -> clears membership AND abandonment; preserves everything else.
            #expect(try await store.removeFromLibrary(reference: seriesRef) == true)
            #expect(try await store.removeFromLibrary(reference: seriesRef) == false)

            let seriesAfter = try await db.read { db in
                (
                    facts: try PortableStore.mediaFacts(db, id: seriesID),
                    metadata: try PortableStore.media(db, id: seriesID),
                    epViewing: try PortableStore.episodeViewing(db, id: epID),
                    retained: try PortableStore.retainedMedia(db).filter { $0.id == seriesID }
                )
            }
            #expect(seriesAfter.facts?.membership == nil)
            #expect(seriesAfter.facts?.isAbandoned == false)
            #expect(seriesAfter.facts?.favorite == Favorite(addedAt: t1))
            #expect(seriesAfter.facts?.rating == PersonalRating(value: 9, ratedAt: t1, updatedAt: t1))
            #expect(seriesAfter.facts?.seriesCompletion == SeriesCompletion(completedAt: t1, watchedDate: CivilDate(year: 2026, month: 5, day: 1)))
            #expect(seriesAfter.epViewing == EpisodeViewing(watchedAt: t1))
            #expect(seriesAfter.metadata?.runtime == RuntimeMinutes(48))
            #expect(seriesAfter.retained.map(\.reason) == [.metadataOnly, .positiveSeriesRuntime])

            // Re-adding retained series via metadata preserves runtime_minutes = 48 & retained_media.
            let readdedSeries = try await store.addToLibrary(metadata: try simpleMeta(seriesRef, title: "Retained Series 800 Updated"))
            #expect(readdedSeries.localID == seriesID)
            #expect(readdedSeries.membership == LibraryMembership(addedAt: t2))
            let readdedSeriesMeta = try await db.read { try PortableStore.media($0, id: seriesID) }
            #expect(readdedSeriesMeta?.runtime == RuntimeMinutes(48))
            #expect(readdedSeriesMeta?.title == ExactText("Retained Series 800 Updated"))

            // Remove movie membership -> preserves favorite, rating, movieViewing, metadata, retention.
            #expect(try await store.removeFromLibrary(reference: movieRef) == true)
            let movieAfter = try await db.read { db in
                (
                    facts: try PortableStore.mediaFacts(db, id: movieID),
                    metadata: try PortableStore.media(db, id: movieID),
                    retained: try PortableStore.retainedMedia(db).filter { $0.id == movieID }
                )
            }
            #expect(movieAfter.facts?.membership == nil)
            #expect(movieAfter.facts?.favorite == Favorite(addedAt: t1))
            #expect(movieAfter.facts?.rating == PersonalRating(value: 8, ratedAt: t1, updatedAt: t1))
            #expect(movieAfter.facts?.movieViewing == MovieViewing(watchedAt: t1, watchedDate: CivilDate(year: 2026, month: 5, day: 2)))
            #expect(movieAfter.metadata?.runtime == RuntimeMinutes(110))
            #expect(movieAfter.retained.map(\.reason) == [.metadataOnly])
        }
    }

    @Test func outOfLibraryFactsAndDomainFavoriteSorting() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tPreEpoch = try instant("1969-12-31T23:59:59.999999999Z")
            let tMidWhole = try instant("2026-06-01T12:00:00Z")
            let tMidFrac = try instant("2026-06-01T12:00:00.000000001Z")
            let clock = MutableClock(tPreEpoch)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let m1 = try mediaRef(.movie, "101")
            let m2 = try mediaRef(.movie, "102")
            let m3 = try mediaRef(.tvSeries, "103")
            let m4 = try mediaRef(.movie, "104")
            let m5 = try mediaRef(.movie, "105")

            // Out-of-library favorite + rating + movie viewing without membership.
            _ = try await store.addFavorite(metadata: try simpleMeta(m1, title: "zebra"))
            _ = try await store.setRating(7, for: m1)
            _ = try await store.markMovieWatched(reference: m1, watchedDate: .custom(try #require(CivilDate(year: 1969, month: 12, day: 31))))
            #expect(try await store.membership(for: m1) == nil)
            #expect(try await store.favorite(for: m1) == Favorite(addedAt: tPreEpoch))
            #expect(try await store.rating(for: m1) == PersonalRating(value: 7, ratedAt: tPreEpoch, updatedAt: tPreEpoch))
            #expect(try await store.movieViewing(for: m1) == MovieViewing(
                watchedAt: tPreEpoch,
                watchedDate: CivilDate(year: 1969, month: 12, day: 31)
            ))

            // Exact sub-second favorite ordering (R-01) + unknown timestamp + case-folded title tie-break (DOMAIN-LIB-002).
            clock.set(tMidWhole)
            _ = try await store.addFavorite(metadata: try simpleMeta(m2, title: "Alpha"))
            clock.set(tMidFrac)
            _ = try await store.addFavorite(metadata: try simpleMeta(m3, title: "Beta"))

            // Two unknown-timestamp favorites with case-folded tie-break ("apple" before "Banana").
            try await db.write { db in
                let id4 = try PortableStore.insertMedia(db, metadata: try simpleMeta(m4, title: "Banana"))
                try PortableStore.insertMediaFacts(db, id: id4, facts: .init(favorite: Favorite(addedAt: nil)))
                let id5 = try PortableStore.insertMedia(db, metadata: try simpleMeta(m5, title: "apple"))
                try PortableStore.insertMediaFacts(db, id: id5, facts: .init(favorite: Favorite(addedAt: nil)))
            }

            let allFavorites = try await store.favorites()
            // Expected order: m3 (tMidFrac) -> m2 (tMidWhole) -> m1 (tPreEpoch) -> m5 (nil, "apple") -> m4 (nil, "Banana").
            #expect(allFavorites.map(\.primaryReference) == [m3, m2, m1, m5, m4])
            #expect(try await store.favorites(kind: .tvSeries).map(\.primaryReference) == [m3])
            #expect(try await store.favorites(kind: .movie).map(\.primaryReference) == [m2, m1, m5, m4])
            #expect(try await store.memberships().isEmpty)
        }
    }

    @Test func movieAndSeriesWithSameTMDBIDRemainCompletelyIndependent() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00Z")
            let t2 = try instant("2026-06-11T10:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let movie = try mediaRef(.movie, "42")
            let series = try mediaRef(.tvSeries, "42")

            let movieAdded = try await store.addToLibrary(metadata: try simpleMeta(movie, title: "Collision Movie 42"))
            clock.set(t2)
            let seriesAdded = try await store.addToLibrary(metadata: try simpleMeta(series, title: "Collision Series 42"))
            #expect(movieAdded.localID != seriesAdded.localID)
            #expect(try await store.membership(for: movie) == LibraryMembership(addedAt: t1))
            #expect(try await store.membership(for: series) == LibraryMembership(addedAt: t2))

            _ = try await store.addFavorite(reference: movie)
            _ = try await store.setRating(9, for: movie)
            _ = try await store.setRating(4, for: series)
            _ = try await store.markMovieWatched(reference: movie)

            #expect(try await store.favorite(for: movie) == Favorite(addedAt: t2))
            #expect(try await store.favorite(for: series) == nil)
            #expect(try await store.rating(for: movie)?.value == 9)
            #expect(try await store.rating(for: series)?.value == 4)
            #expect(try await store.movieViewing(for: movie) == MovieViewing(watchedAt: t2, watchedDate: nil))

            // Movie tracking rejects series reference with invalidMediaKind.
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .movie, actual: .tvSeries)) {
                _ = try await store.movieViewing(for: series)
            }
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .movie, actual: .tvSeries)) {
                _ = try await store.markMovieWatched(reference: series)
            }
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .movie, actual: .tvSeries)) {
                _ = try await store.setMovieWatchedDate(.today, for: series)
            }
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .movie, actual: .tvSeries)) {
                _ = try await store.clearMovieWatchedDate(for: series)
            }
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .movie, actual: .tvSeries)) {
                _ = try await store.markMovieUnwatched(for: series)
            }

            // Removing movie membership & rating does not affect series.
            #expect(try await store.removeFromLibrary(reference: movie) == true)
            #expect(try await store.removeRating(for: movie) == true)
            #expect(try await store.membership(for: series) == LibraryMembership(addedAt: t2))
            #expect(try await store.rating(for: series)?.value == 4)
        }
    }

    // MARK: - M2.02: Personal Ratings & Clock Rollback

    @Test func ratingBoundariesTimestampPreservationNoOpAndClockRollback() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tCreate = try instant("2026-06-10T15:00:00.250000000Z")
            let tForward = try instant("2026-06-11T15:00:00.750000000Z")
            let tRollback = try instant("2026-06-09T00:00:00Z")
            let tRollback2 = try instant("2026-06-11T15:00:00.749999999Z")
            let tLater = try instant("2026-06-12T00:00:00.000000001Z")
            let clock = MutableClock(tCreate)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let ref = try mediaRef(.movie, "200")
            _ = try await store.addToLibrary(metadata: try simpleMeta(ref, title: "Rated Movie"))
            _ = try await store.addFavorite(reference: ref)

            // Reject out-of-range values before creating any rating.
            let revBeforeInvalid = try await db.coordinationState().revision
            for invalid: Int32 in [Int32.min, -1, 0, 11, Int32.max] {
                await #expect(throws: PersonalTrackingError.invalidRating(invalid)) {
                    _ = try await store.setRating(invalid, for: ref)
                }
            }
            #expect(try await store.rating(for: ref) == nil)
            #expect(try await db.coordinationState().revision == revBeforeInvalid)

            // Inclusive lower bound 1.
            let r1 = try await store.setRating(1, for: ref)
            #expect(r1 == PersonalRating(value: 1, ratedAt: tCreate, updatedAt: tCreate))
            let revAfterR1 = try await db.coordinationState().revision

            // Same value is a strict no-op (timestamps and revision unchanged even when clock moves).
            clock.set(tForward)
            let r1Again = try await store.setRating(1, for: ref)
            #expect(r1Again == r1)
            #expect(try await db.coordinationState().revision == revAfterR1)

            // Update forward to inclusive upper bound 10: preserves ratedAt, advances updatedAt.
            let r10 = try await store.setRating(10, for: ref)
            #expect(r10 == PersonalRating(value: 10, ratedAt: tCreate, updatedAt: tForward))

            // Failed invalid edit preserves prior committed state.
            let revBeforeFailedEdit = try await db.coordinationState().revision
            await #expect(throws: PersonalTrackingError.invalidRating(11)) {
                _ = try await store.setRating(11, for: ref)
            }
            #expect(try await store.rating(for: ref) == r10)
            #expect(try await db.coordinationState().revision == revBeforeFailedEdit)

            // Clock rollback earlier than ratedAt: clamps updatedAt to previous updatedAt.
            clock.set(tRollback)
            let r7 = try await store.setRating(7, for: ref)
            #expect(r7 == PersonalRating(value: 7, ratedAt: tCreate, updatedAt: tForward))

            // Clock rollback 1 nanosecond before previous updatedAt: still clamps to tForward.
            clock.set(tRollback2)
            let r8 = try await store.setRating(8, for: ref)
            #expect(r8 == PersonalRating(value: 8, ratedAt: tCreate, updatedAt: tForward))

            // Clock advances past previous updatedAt: updates updatedAt while keeping ratedAt.
            clock.set(tLater)
            let r9 = try await store.setRating(9, for: ref)
            #expect(r9 == PersonalRating(value: 9, ratedAt: tCreate, updatedAt: tLater))

            // Removing rating deletes only rating, preserving membership & favorite.
            #expect(try await store.removeRating(for: ref) == true)
            #expect(try await store.rating(for: ref) == nil)
            #expect(try await store.removeRating(for: ref) == false)
            #expect(try await store.membership(for: ref) == LibraryMembership(addedAt: tCreate))
            #expect(try await store.favorite(for: ref) == Favorite(addedAt: tCreate))
        }
    }

    // MARK: - M2.03: Movie Tracking & Manual Civil Dates

    @Test func movieMarkUnmarkManualDatesTimeZonesAndInvalidDateRejection() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            // 2026-06-15T10:30:00.123456789Z:
            // - UTC:               2026-06-15
            // - Pacific/Kiritimati (+14): 2026-06-16
            // - America/Los_Angeles (-7): 2026-06-15 (at 02:30Z -> 2026-06-14)
            let t1 = try instant("2026-06-15T02:30:00.123456789Z")
            let t2 = try instant("2026-06-16T08:00:00.000001000Z")
            let t3 = try instant("2026-06-17T09:00:00Z")
            let clock = MutableClock(t1)
            let zone = MutableTimeZone(try #require(TimeZone(identifier: "America/Los_Angeles")))
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: zone.current)

            let release = try #require(CivilDate(year: 2020, month: 3, day: 15))
            let movieRef = try mediaRef(.movie, "300")
            let movieMeta = try makeMeta(
                [movieRef],
                title: "Tracked Movie 300",
                releaseDate: release,
                runtime: RuntimeMinutes(142)
            )
            _ = try await store.addToLibrary(metadata: movieMeta)
            _ = try await store.addFavorite(reference: movieRef)
            _ = try await store.setRating(9, for: movieRef)

            // 1. Explicit date selection (.today in Los Angeles at 02:30Z -> 2026-06-14) creates viewing record if absent.
            let laToday = try #require(CivilDate(year: 2026, month: 6, day: 14))
            let vCreatedByDate = try await store.setMovieWatchedDate(.today, for: movieRef)
            #expect(vCreatedByDate == MovieViewing(watchedAt: t1, watchedDate: laToday))

            // 2. Explicit date edit (.releaseDate) preserves existing watchedAt instant.
            clock.set(t2)
            let vEditedRelease = try await store.setMovieWatchedDate(.releaseDate, for: movieRef)
            #expect(vEditedRelease == MovieViewing(watchedAt: t1, watchedDate: release))

            // 3. Explicit custom date edit preserves watchedAt; same date is a no-op.
            let customDay = try #require(CivilDate(year: 2023, month: 11, day: 20))
            let vEditedCustom = try await store.setMovieWatchedDate(.custom(customDay), for: movieRef)
            #expect(vEditedCustom == MovieViewing(watchedAt: t1, watchedDate: customDay))
            let revAfterCustom = try await db.coordinationState().revision
            #expect(try await store.setMovieWatchedDate(.custom(customDay), for: movieRef) == vEditedCustom)
            #expect(try await db.coordinationState().revision == revAfterCustom)

            // 4. Re-marking watched WITHOUT watchedDate updates watchedAt to now and preserves existing manual date.
            let vRemarked = try await store.markMovieWatched(reference: movieRef)
            #expect(vRemarked == MovieViewing(watchedAt: t2, watchedDate: customDay))

            // 5. Invalid civil dates leave committed state & revision unchanged.
            let revBeforeInvalidDates = try await db.coordinationState().revision
            let beforeRelease = try #require(CivilDate(year: 2020, month: 3, day: 14))
            let futureDay = try #require(CivilDate(year: 2026, month: 6, day: 17)) // LA local day at t2 is 2026-06-16
            await #expect(throws: PersonalTrackingError.watchedDateBeforeReleaseDate(date: beforeRelease, releaseDate: release)) {
                _ = try await store.setMovieWatchedDate(.custom(beforeRelease), for: movieRef)
            }
            let expectedTodayLA = try civilDate(2026, 6, 16)
            await #expect(throws: PersonalTrackingError.watchedDateInFuture(date: futureDay, today: expectedTodayLA)) {
                _ = try await store.setMovieWatchedDate(.custom(futureDay), for: movieRef)
            }
            #expect(try await store.movieViewing(for: movieRef) == vRemarked)
            #expect(try await db.coordinationState().revision == revBeforeInvalidDates)

            // 6. Timezone switch to UTC+14 (Pacific/Kiritimati) advances local today to 2026-06-16 at 2026-06-15T10:00Z.
            clock.set(try instant("2026-06-15T10:00:00Z"))
            zone.set(try #require(TimeZone(identifier: "Pacific/Kiritimati")))
            let kiritimatiToday = try #require(CivilDate(year: 2026, month: 6, day: 16))
            let vKiritimati = try await store.setMovieWatchedDate(.today, for: movieRef)
            #expect(vKiritimati == MovieViewing(watchedAt: t2, watchedDate: kiritimatiToday))

            // 7. Clearing manual date preserves exact watchedAt; repeated clear is no-op.
            clock.set(t3)
            let vCleared = try await store.clearMovieWatchedDate(for: movieRef)
            #expect(vCleared == MovieViewing(watchedAt: t2, watchedDate: nil))
            let revAfterClear = try await db.coordinationState().revision
            #expect(try await store.clearMovieWatchedDate(for: movieRef) == MovieViewing(watchedAt: t2, watchedDate: nil))
            #expect(try await db.coordinationState().revision == revAfterClear)

            // 8. Unwatching removes ONLY movie_viewing, preserving membership, favorite, rating, metadata.
            #expect(try await store.markMovieUnwatched(for: movieRef) == true)
            #expect(try await store.movieViewing(for: movieRef) == nil)
            #expect(try await store.markMovieUnwatched(for: movieRef) == false)
            #expect(try await store.clearMovieWatchedDate(for: movieRef) == nil)
            #expect(try await store.membership(for: movieRef) == LibraryMembership(addedAt: t1))
            #expect(try await store.favorite(for: movieRef) == Favorite(addedAt: t1))
            #expect(try await store.rating(for: movieRef)?.value == 9)

            // 9. Movie without releaseDate: .releaseDate fails with .missingReleaseDate, pre-epoch custom date passes.
            let undatedRef = try mediaRef(.movie, "301")
            _ = try await store.addToLibrary(metadata: try simpleMeta(undatedRef, title: "Undated Movie"))
            await #expect(throws: PersonalTrackingError.missingReleaseDate) {
                _ = try await store.setMovieWatchedDate(.releaseDate, for: undatedRef)
            }
            #expect(try await store.movieViewing(for: undatedRef) == nil)
            let preEpochDay = try #require(CivilDate(year: 1954, month: 4, day: 26))
            let vPreEpoch = try await store.setMovieWatchedDate(.custom(preEpochDay), for: undatedRef)
            #expect(vPreEpoch == MovieViewing(watchedAt: t3, watchedDate: preEpochDay))

            // 10. Unreleased movie (releaseDate > today): .today fails beforeReleaseDate, .releaseDate fails inFuture,
            // while markMovieWatched without manual date succeeds.
            zone.set(TimeZone(secondsFromGMT: 0)!)
            let unreleasedRef = try mediaRef(.movie, "302")
            let futureRelease = try #require(CivilDate(year: 2027, month: 1, day: 1))
            let unreleasedMeta = try makeMeta(
                [unreleasedRef],
                title: "Future Release Movie",
                releaseDate: futureRelease
            )
            let utcTodayJune17 = try civilDate(2026, 6, 17)
            await #expect(throws: PersonalTrackingError.watchedDateInFuture(date: futureRelease, today: utcTodayJune17)) {
                _ = try await store.markMovieWatched(metadata: unreleasedMeta, watchedDate: .releaseDate)
            }
            // Rolled back completely: media row was NOT left behind.
            #expect(try await db.read { try PortableStore.resolveMedia($0, reference: unreleasedRef) } == nil)

            _ = try await store.addToLibrary(metadata: unreleasedMeta)
            await #expect(throws: PersonalTrackingError.watchedDateBeforeReleaseDate(date: utcTodayJune17, releaseDate: futureRelease)) {
                _ = try await store.setMovieWatchedDate(.today, for: unreleasedRef)
            }
            let vUnreleased = try await store.markMovieWatched(reference: unreleasedRef)
            #expect(vUnreleased == MovieViewing(watchedAt: t3, watchedDate: nil))
        }
    }

    // MARK: - Rollback, Provider Validation, & Stale Fence Rejection

    @Test func transactionRollbackStaleFencesAndUnsupportedProvidersLeaveStateIntact() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-01T10:00:00Z")
            let t2 = try instant("2026-06-02T10:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            // 1. Unsupported providers rejected without mutation.
            for provider in [ExternalProvider.imdb, .tvdb, .tvTime] {
                let badRef = MediaReference(
                    kind: .movie,
                    identifier: try #require(ExternalIdentifier(provider: provider, literal: "tt0137523"))
                )
                await #expect(throws: PersonalTrackingError.unsupportedProvider(provider)) {
                    _ = try await store.addToLibrary(reference: badRef)
                }
                await #expect(throws: PersonalTrackingError.unsupportedProvider(provider)) {
                    _ = try await store.addFavorite(reference: badRef)
                }
                await #expect(throws: PersonalTrackingError.unsupportedProvider(provider)) {
                    _ = try await store.setRating(5, for: badRef)
                }
                await #expect(throws: PersonalTrackingError.unsupportedProvider(provider)) {
                    _ = try await store.markMovieWatched(reference: badRef)
                }
            }

            // 2. Missing title errors leave DB untouched.
            let missing = try mediaRef(.movie, "99999")
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.addToLibrary(reference: missing)
            }
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.addFavorite(reference: missing)
            }
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.toggleFavorite(reference: missing)
            }
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.setRating(5, for: missing)
            }
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.markMovieWatched(reference: missing)
            }
            await #expect(throws: PersonalTrackingError.titleNotFound(missing)) {
                _ = try await store.setMovieWatchedDate(.today, for: missing)
            }

            // 3. Conflicting aliases spanning two distinct media rows roll back cleanly.
            let refA = try mediaRef(.movie, "601")
            let refB = try mediaRef(.movie, "602")
            _ = try await store.addToLibrary(metadata: try simpleMeta(refA, title: "Title A"))
            _ = try await store.addToLibrary(metadata: try simpleMeta(refB, title: "Title B"))
            let revBeforeConflict = try await db.coordinationState().revision
            let conflictingMeta = try makeMeta([refA, refB], title: "Conflicting Merge")
            await #expect(throws: PersonalTrackingError.conflictingMediaIdentity) {
                _ = try await store.addToLibrary(metadata: conflictingMeta)
            }
            #expect(try await db.coordinationState().revision == revBeforeConflict)

            // 4. Mid-transaction SQLite abort after media insert rolls back media + aliases + membership + revision.
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER test_abort_membership_insert BEFORE INSERT ON library_membership
                    BEGIN
                        SELECT RAISE(ABORT, 'injected mid-transaction failure');
                    END;
                    """)
            }
            let countsBeforeAbort = try await db.read(PortableStore.recordCounts)
            let revBeforeAbort = try await db.coordinationState().revision
            let abortedRef = try mediaRef(.movie, "603")
            await #expect(throws: DatabaseError.self) {
                _ = try await store.addToLibrary(metadata: try simpleMeta(abortedRef, title: "Must Roll Back"))
            }
            #expect(try await db.read(PortableStore.recordCounts) == countsBeforeAbort)
            #expect(try await db.coordinationState().revision == revBeforeAbort)
            #expect(try await db.read { try PortableStore.resolveMedia($0, reference: abortedRef) } == nil)
            try await db.write { db in
                try db.execute(sql: "DROP TRIGGER test_abort_membership_insert")
            }

            // 5. Stale revision fence rejected across all mutation paths.
            let staleRevisionFence = try await db.captureFence(checkRevision: true)
            _ = try await store.addFavorite(reference: refA) // advances revision
            await #expect(throws: PersistenceError.staleRevision) {
                _ = try await store.removeFromLibrary(reference: refA, expecting: staleRevisionFence)
            }
            await #expect(throws: PersistenceError.staleRevision) {
                _ = try await store.toggleFavorite(reference: refA, expecting: staleRevisionFence)
            }
            await #expect(throws: PersistenceError.staleRevision) {
                _ = try await store.setRating(8, for: refA, expecting: staleRevisionFence)
            }
            await #expect(throws: PersistenceError.staleRevision) {
                _ = try await store.markMovieWatched(reference: refA, expecting: staleRevisionFence)
            }
            #expect(try await store.membership(for: refA) != nil)
            #expect(try await store.favorite(for: refA) != nil)
            #expect(try await store.rating(for: refA) == nil)
            #expect(try await store.movieViewing(for: refA) == nil)

            // 6. Stale generation fence after FAILED/ROLLED-BACK restore is also rejected!
            let preRestoreFence = try await db.captureFence()
            struct InjectedRestoreError: Error {}
            await #expect(throws: InjectedRestoreError.self) {
                try await db.replace { _ in throw InjectedRestoreError() }
            }
            clock.set(t2)
            await #expect(throws: PersistenceError.staleGeneration) {
                _ = try await store.setRating(7, for: refA, expecting: preRestoreFence)
            }
            await #expect(throws: PersistenceError.staleGeneration) {
                _ = try await store.markMovieWatched(reference: refA, expecting: preRestoreFence)
            }
            #expect(try await store.rating(for: refA) == nil)
            #expect(try await store.movieViewing(for: refA) == nil)
        }
    }

    // MARK: - Committed Observation Semantics

    @Test(.timeLimit(.minutes(1))) func observationsEmitCommittedMutationsAndNeverEmitRollbacks() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00Z")
            let t2 = try instant("2026-06-11T10:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let refPrimary = try mediaRef(.movie, "700")
            let refAlias = try mediaRef(.movie, "90700")
            let release = try #require(CivilDate(year: 2022, month: 1, day: 1))
            let meta = try makeMeta([refPrimary, refAlias], title: "Observed Movie", releaseDate: release)

            var membershipObs: AsyncValueObservation<LibraryMembership?>.Iterator? = store.observeMembership(for: refAlias).makeAsyncIterator()
            var favoriteObs: AsyncValueObservation<Favorite?>.Iterator? = store.observeFavorite(for: refAlias).makeAsyncIterator()
            var ratingObs: AsyncValueObservation<PersonalRating?>.Iterator? = store.observeRating(for: refAlias).makeAsyncIterator()
            var movieObs: AsyncValueObservation<MovieViewing?>.Iterator? = store.observeMovieViewing(for: refAlias).makeAsyncIterator()
            defer {
                membershipObs = nil
                favoriteObs = nil
                ratingObs = nil
                movieObs = nil
            }

            // Initial states are all nil before title exists.
            #expect(try await membershipObs?.next() == .some(nil))
            #expect(try await favoriteObs?.next() == .some(nil))
            #expect(try await ratingObs?.next() == .some(nil))
            #expect(try await movieObs?.next() == .some(nil))

            // Add via primary ref -> alias observer receives membership.
            _ = try await store.addToLibrary(metadata: meta)
            #expect(try await membershipObs?.next() == .some(LibraryMembership(addedAt: t1)))

            // Favorite via primary ref -> alias observer receives favorite.
            _ = try await store.addFavorite(reference: refPrimary)
            #expect(try await favoriteObs?.next() == .some(Favorite(addedAt: t1)))

            // Failed invalid rating must NOT emit; subsequent valid rating emits directly.
            await #expect(throws: PersonalTrackingError.invalidRating(11)) {
                _ = try await store.setRating(11, for: refPrimary)
            }
            _ = try await store.setRating(8, for: refPrimary)
            #expect(try await ratingObs?.next() == .some(PersonalRating(value: 8, ratedAt: t1, updatedAt: t1)))

            // Failed future manual date must NOT emit; subsequent valid mark emits directly.
            let badFuture = try civilDate(2026, 6, 11)
            let june10 = try civilDate(2026, 6, 10)
            await #expect(throws: PersonalTrackingError.watchedDateInFuture(date: badFuture, today: june10)) {
                _ = try await store.setMovieWatchedDate(.custom(badFuture), for: refPrimary)
            }
            _ = try await store.setMovieWatchedDate(.releaseDate, for: refPrimary)
            #expect(try await movieObs?.next() == .some(MovieViewing(watchedAt: t1, watchedDate: release)))

            // Update manual date cleared + unwatch + remove membership observed cleanly.
            clock.set(t2)
            _ = try await store.clearMovieWatchedDate(for: refPrimary)
            #expect(try await movieObs?.next() == .some(MovieViewing(watchedAt: t1, watchedDate: nil)))
            _ = try await store.markMovieUnwatched(for: refPrimary)
            #expect(try await movieObs?.next() == .some(nil))
            _ = try await store.removeFromLibrary(reference: refPrimary)
            #expect(try await membershipObs?.next() == .some(nil))

            // Explicitly release iterators before db.close() (IA-10).
            membershipObs = nil
            favoriteObs = nil
            ratingObs = nil
            movieObs = nil
        }
    }

    // MARK: - Backup Export, Restore, Dynamic Retention & Semantic Round-Trip

    @Test func newlyCreatedPersonalFactsExportRestoreRoundTripAndRespectRetainedEligibility() async throws {
        try await withDatabaseLocation { originURL in
            try await withDatabaseLocation { restoredURL in
                let originDB = try AppDatabase.makeDatabase(at: originURL)
                defer { try? originDB.close() }
                let restoredDB = try AppDatabase.makeDatabase(at: restoredURL)
                defer { try? restoredDB.close() }

                let t1 = try instant("2026-06-10T10:00:00.123Z")
                let t2 = try instant("2026-06-11T11:22:33.456789Z")
                let t3 = try instant("2026-06-12T12:34:56.000000789Z")
                let tExport = try instant("2026-06-15T12:00:00Z")
                let clock = MutableClock(t1)
                let store = PersonalTrackingStore(database: originDB, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

                // 1. Movie + Series collision sharing TMDB ID 500 with Unicode NFD/NFC & genres.
                let movie500 = try mediaRef(.movie, "500")
                let movie500Alias = try mediaRef(.movie, "90500")
                let series500 = try mediaRef(.tvSeries, "500")
                let tmdbGenre = try #require(GenreLabel(name: ExactText("Sci-Fi"), identity: GenreIdentity(provider: .tmdb, id: 878)))
                let legacyGenre = try #require(GenreLabel(name: ExactText("e\u{0301}poque"), identity: nil))

                let movie500Meta = try makeMeta(
                    [movie500, movie500Alias],
                    title: "Cafe\u{0301} Movie",
                    originalTitle: "Caf\u{00E9} Original",
                    overview: "M2.1 round-trip movie",
                    posterURL: ExactText("https://image.tmdb.org/t/p/w500/movie500.webp"),
                    releaseDate: try civilDate(2021, 7, 4),
                    runtime: RuntimeMinutes(118),
                    genres: [tmdbGenre, legacyGenre]
                )
                _ = try await store.addToLibrary(metadata: movie500Meta)
                _ = try await store.addFavorite(reference: movie500)
                _ = try await store.setRating(6, for: movie500)
                clock.set(t2)
                _ = try await store.setRating(9, for: movie500Alias) // preserves ratedAt=t1, updatedAt=t2
                _ = try await store.markMovieWatched(reference: movie500, watchedDate: .releaseDate)

                let series500Meta = try simpleMeta(series500, title: "Caf\u{00E9} Series")
                _ = try await store.addToLibrary(metadata: series500Meta)
                _ = try await store.setRating(8, for: series500)

                // 2. Out-of-library movie with favorite + rating + watched (no manual date).
                let outMovie = try mediaRef(.movie, "501")
                let outMovieMeta = try makeMeta(
                    [outMovie],
                    title: "Out Of Library Movie",
                    releaseDate: try civilDate(2019, 2, 10),
                    runtime: RuntimeMinutes(95)
                )
                clock.set(t3)
                _ = try await store.addFavorite(metadata: outMovieMeta)
                _ = try await store.setRating(7, for: outMovie)
                _ = try await store.markMovieWatched(reference: outMovie)

                // 3. Member removed after adding rating + favorite + watched -> survives as out-of-library portable facts.
                let removedMemberRef = try mediaRef(.movie, "502")
                _ = try await store.addToLibrary(metadata: try simpleMeta(removedMemberRef, title: "Removed Member Movie"))
                _ = try await store.addFavorite(reference: removedMemberRef)
                _ = try await store.setRating(10, for: removedMemberRef)
                _ = try await store.setMovieWatchedDate(.custom(try #require(CivilDate(year: 2026, month: 6, day: 12))), for: removedMemberRef)
                #expect(try await store.removeFromLibrary(reference: removedMemberRef) == true)

                // 4. Export canonical v3 from originDB.
                let originExporter = BackupExportService(database: originDB, clock: { tExport })
                let eligibility = try await originExporter.evaluateExportEligibility()
                #expect(eligibility.isExportable)
                let originExport = try await originExporter.exportCanonicalV3()
                #expect(originExport.counts.media == 4)
                #expect(originExport.counts.library == 2)
                #expect(originExport.favoriteCount == 3)
                #expect(originExport.counts.ratings == 4)
                #expect(originExport.counts.movieProgress == 3)

                // 5. Publish export atomically to a file, restore into fresh restoredDB via production BackupRestoreService, and re-export.
                let exportFileURL = originURL.deletingLastPathComponent().appendingPathComponent("m21-roundtrip.json")
                let fileExport = try await originExporter.exportCanonicalV3(to: exportFileURL)
                #expect(fileExport.byteCount == originExport.data.count)
                let restoreService = BackupRestoreService(
                    database: restoredDB,
                    clock: { tExport },
                    timeZone: { TimeZone(secondsFromGMT: 0)! }
                )
                let plan = try await restoreService.prepareImport(from: exportFileURL)
                #expect(plan.preview.counts == originExport.counts)
                #expect(plan.preview.favoriteCount == originExport.favoriteCount)
                let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
                let outcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
                #expect(outcome.didCommitDatabaseChanges)

                let restoredExporter = BackupExportService(database: restoredDB, clock: { tExport })
                let restoredExport = try await restoredExporter.exportCanonicalV3()
                #expect(restoredExport.data == originExport.data)
                #expect(SHA256.hash(data: restoredExport.data) == SHA256.hash(data: originExport.data))

                // Verify every fact via PersonalTrackingStore reads on restoredDB.
                let restoredStore = PersonalTrackingStore(database: restoredDB, clock: { tExport }, timeZone: { TimeZone(secondsFromGMT: 0)! })
                #expect(try await restoredStore.membership(for: movie500) == LibraryMembership(addedAt: t1))
                #expect(try await restoredStore.membership(for: movie500Alias) == LibraryMembership(addedAt: t1))
                #expect(try await restoredStore.membership(for: series500) == LibraryMembership(addedAt: t2))
                #expect(try await restoredStore.membership(for: outMovie) == nil)
                #expect(try await restoredStore.membership(for: removedMemberRef) == nil)
                #expect(try await restoredStore.rating(for: movie500) == PersonalRating(value: 9, ratedAt: t1, updatedAt: t2))
                #expect(try await restoredStore.rating(for: series500) == PersonalRating(value: 8, ratedAt: t2, updatedAt: t2))
                #expect(try await restoredStore.rating(for: outMovie) == PersonalRating(value: 7, ratedAt: t3, updatedAt: t3))
                #expect(try await restoredStore.rating(for: removedMemberRef) == PersonalRating(value: 10, ratedAt: t3, updatedAt: t3))
                #expect(try await restoredStore.movieViewing(for: movie500) == MovieViewing(
                    watchedAt: t2,
                    watchedDate: CivilDate(year: 2021, month: 7, day: 4)
                ))
                #expect(try await restoredStore.movieViewing(for: outMovie) == MovieViewing(watchedAt: t3, watchedDate: nil))
                #expect(try await restoredStore.movieViewing(for: removedMemberRef) == MovieViewing(
                    watchedAt: t3,
                    watchedDate: CivilDate(year: 2026, month: 6, day: 12)
                ))

                // Optionally emit artifacts for host-side compare.py verification.
                if let exportDir = ProcessInfo.processInfo.environment["BINGEE_M21_COMPARE_EXPORT_DIR"] {
                    let dirURL = URL(fileURLWithPath: exportDir, isDirectory: true)
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    try originExport.data.write(to: dirURL.appendingPathComponent("m21-origin-v3.json"))
                    try restoredExport.data.write(to: dirURL.appendingPathComponent("m21-restored-v3.json"))
                }

                // 6. Dynamic D-02 Option A export eligibility on a retained metadata-only title across M2.1 mutations.
                let retainedRef = try mediaRef(.movie, "509")
                let retainedTag = try #require(PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly]))
                try await restoredDB.write { db in
                    _ = try PortableStore.insertMedia(
                        db,
                        metadata: try simpleMeta(retainedRef, title: "Retained Metadata Only"),
                        retention: retainedTag
                    )
                }
                // Initially blocked by metadata-only retention.
                #expect(try await restoredExporter.evaluateExportEligibility().isExportable == false)
                // Adding a personal fact (membership) makes it dynamically exportable while retaining retained_media!
                _ = try await restoredStore.addToLibrary(reference: retainedRef)
                #expect(try await restoredExporter.evaluateExportEligibility().isExportable == true)
                // Removing that membership leaves zero personal facts -> dynamically blocked again, retained_media preserved!
                #expect(try await restoredStore.removeFromLibrary(reference: retainedRef) == true)
                #expect(try await restoredExporter.evaluateExportEligibility().isExportable == false)
                let stillRetained = try await restoredDB.read { db -> Bool in
                    guard let id = try PortableStore.resolveMedia(db, reference: retainedRef) else { return false }
                    return try PortableStore.retainedMedia(db).contains { $0.id == id && $0.reason == .metadataOnly }
                }
                #expect(stillRetained)
            }
        }
    }

    // MARK: - Pure Time, CivilDate Projection, & Selection Boundaries

    @Test func portableInstantCivilDateProjectionAndSelectionBoundaries() throws {
        let utc = TimeZone(secondsFromGMT: 0)!
        let la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let kiritimati = try #require(TimeZone(identifier: "Pacific/Kiritimati"))

        // Pre-epoch sub-second instant must NOT round to 1970-01-01.
        let preEpochMaxNanos = try instant("1969-12-31T23:59:59.999999999Z")
        #expect(preEpochMaxNanos.civilDate(in: utc) == CivilDate(year: 1969, month: 12, day: 31))

        // Cross-day timezone projections at exact boundaries.
        let midJune = try instant("2026-06-15T10:00:00Z")
        #expect(midJune.civilDate(in: utc) == CivilDate(year: 2026, month: 6, day: 15))
        #expect(midJune.civilDate(in: kiritimati) == CivilDate(year: 2026, month: 6, day: 16))
        #expect(midJune.civilDate(in: tokyo) == CivilDate(year: 2026, month: 6, day: 15))

        // DST transition day boundary in America/Los_Angeles (2026-03-08: PST -8 -> PDT -7 at 10:00Z).
        #expect(try instant("2026-03-08T07:59:59.999999999Z").civilDate(in: la) == CivilDate(year: 2026, month: 3, day: 7))
        #expect(try instant("2026-03-08T08:00:00Z").civilDate(in: la) == CivilDate(year: 2026, month: 3, day: 8))

        // Out-of-CivilDate-range extreme instant safely returns nil.
        #expect(PortableInstant.max.civilDate(in: utc) == nil)
        #expect(PortableInstant.min.civilDate(in: utc) == nil)

        // Selection policy inclusive bounds.
        let rel = try #require(CivilDate(year: 2020, month: 1, day: 10))
        let today = try #require(CivilDate(year: 2026, month: 6, day: 15))
        #expect(try MovieWatchedDateSelection.custom(rel).resolve(releaseDate: rel, today: today) == rel)
        #expect(try MovieWatchedDateSelection.custom(today).resolve(releaseDate: rel, today: today) == today)
        #expect(try MovieWatchedDateSelection.releaseDate.resolve(releaseDate: rel, today: today) == rel)
        #expect(try MovieWatchedDateSelection.today.resolve(releaseDate: rel, today: today) == today)
    }

    // MARK: - Helpers

    private func tmdbID(_ literal: String) throws -> ExternalIdentifier {
        try #require(ExternalIdentifier(provider: .tmdb, literal: literal))
    }

    private func mediaRef(_ kind: MediaKind, _ literal: String) throws -> MediaReference {
        MediaReference(kind: kind, identifier: try tmdbID(literal))
    }

    private func simpleMeta(_ ref: MediaReference, title: String) throws -> MediaItem.PortableMetadata {
        try makeMeta([ref], title: title)
    }

    private func makeMeta(
        _ refs: [MediaReference],
        title: String,
        originalTitle: String? = nil,
        overview: String? = nil,
        posterURL: ExactText? = nil,
        releaseDate: CivilDate? = nil,
        runtime: RuntimeMinutes? = nil,
        genres: [GenreLabel] = []
    ) throws -> MediaItem.PortableMetadata {
        let aliases = try #require(MediaAliases(refs))
        return try #require(MediaItem.PortableMetadata(
            aliases: aliases,
            title: ExactText(title),
            originalTitle: originalTitle.map(ExactText.init),
            overview: overview.map(ExactText.init),
            posterURL: posterURL,
            releaseDate: releaseDate,
            runtime: runtime,
            genres: genres
        ))
    }

    private func civilDate(_ year: Int32, _ month: Int32, _ day: Int32) throws -> CivilDate {
        try #require(CivilDate(year: year, month: month, day: day))
    }

    private func instant(_ iso: String) throws -> PortableInstant {
        try #require(PortableInstant(iso8601: iso))
    }
}
