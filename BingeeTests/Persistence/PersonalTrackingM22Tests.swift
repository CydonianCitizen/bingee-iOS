import CryptoKit
import Foundation
import GRDB
import os
import Testing
@testable import Bingee

struct PersonalTrackingM22Tests {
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

    // MARK: - M2.04: Episode & Season Tracking

    @Test func individualEpisodeMarkUnmarkIdempotenceFutureBlockingAndProviderDateChanges() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00.123456789Z")
            let t2 = try instant("2026-06-11T12:00:00.987654321Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "1000")
            let s1Ref = try seasonRef("10001")
            let epPast = try episodeRef("100011")
            let epToday = try episodeRef("100012")
            let epUndated = try episodeRef("100013")
            let epFuture = try episodeRef("100014")
            let epLeadingZeros = try episodeRef("000100011")

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(seriesRef, title: "Episode Rules Series"))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 4)
                _ = try insertEpisode(db, ref: epPast, season: s1Ref, number: 1, title: "Past", airDate: try civilDate(2026, 6, 9))
                _ = try insertEpisode(db, ref: epToday, season: s1Ref, number: 2, title: "Today", airDate: try civilDate(2026, 6, 10))
                _ = try insertEpisode(db, ref: epUndated, season: s1Ref, number: 3, title: "Undated", airDate: nil)
                _ = try insertEpisode(db, ref: epFuture, season: s1Ref, number: 4, title: "Future", airDate: try civilDate(2026, 6, 15))
            }

            // 1. Trackable episodes: past, today, and missing airDate all succeed and issue Undo tokens.
            let mPast = try await store.markEpisodeWatched(reference: epPast)
            #expect(mPast.viewing == EpisodeViewing(watchedAt: t1))
            #expect(mPast.didInsert == true)
            #expect(mPast.undoToken?.episode == epPast)
            #expect(mPast.undoToken?.watchedAt == t1)

            let mToday = try await store.markEpisodeWatched(reference: epToday)
            #expect(mToday.didInsert == true)
            #expect(mToday.undoToken != nil)

            let mUndated = try await store.markEpisodeWatched(reference: epUndated)
            #expect(mUndated.didInsert == true)
            #expect(mUndated.undoToken != nil)

            // 2. Future episode cannot receive a new watched record.
            let revBeforeFuture = try await db.coordinationState().revision
            let futureAir = try civilDate(2026, 6, 15)
            let june10 = try civilDate(2026, 6, 10)
            await #expect(throws: PersonalTrackingError.futureEpisodeNotTrackable(airDate: futureAir, today: june10)) {
                _ = try await store.markEpisodeWatched(reference: epFuture)
            }
            #expect(try await store.episodeViewing(for: epFuture) == nil)
            #expect(try await db.coordinationState().revision == revBeforeFuture)

            // 3. Repeated mark (including leading-zero ref) preserves watchedAt, issues NO Undo token, and does NOT advance revision.
            clock.set(t2)
            let revBeforeRepeat = try await db.coordinationState().revision
            let mRepeat = try await store.markEpisodeWatched(reference: epLeadingZeros)
            #expect(mRepeat.viewing == EpisodeViewing(watchedAt: t1))
            #expect(mRepeat.didInsert == false)
            #expect(mRepeat.undoToken == nil)
            #expect(try await db.coordinationState().revision == revBeforeRepeat)

            // 4. Existing historical progress survives provider airDate moving into the future; repeat mark remains idempotent.
            let pushedFuture = try civilDate(2026, 12, 1)
            try await db.write { db in
                try db.execute(
                    sql: "UPDATE episodes SET air_day = ? WHERE source = 'TMDB' AND external_id = 100011",
                    arguments: [pushedFuture.epochDay]
                )
            }
            let revBeforePushedRepeat = try await db.coordinationState().revision
            let mPushedRepeat = try await store.markEpisodeWatched(reference: epPast)
            #expect(mPushedRepeat.viewing == EpisodeViewing(watchedAt: t1))
            #expect(mPushedRepeat.didInsert == false)
            #expect(mPushedRepeat.undoToken == nil)
            #expect(try await db.coordinationState().revision == revBeforePushedRepeat)

            // 5. Unmarking removes the row (even for a previously watched now-future episode); repeat unmark is a no-op.
            #expect(try await store.markEpisodeUnwatched(reference: epPast) == true)
            #expect(try await store.episodeViewing(for: epPast) == nil)
            let revAfterUnmark = try await db.coordinationState().revision
            #expect(try await store.markEpisodeUnwatched(reference: epPast) == false)
            #expect(try await db.coordinationState().revision == revAfterUnmark)

            // Once unwatched, epPast (now with airDate 2026-12-01 > 2026-06-11) cannot receive a new mark!
            let june11 = try civilDate(2026, 6, 11)
            await #expect(throws: PersonalTrackingError.futureEpisodeNotTrackable(airDate: pushedFuture, today: june11)) {
                _ = try await store.markEpisodeWatched(reference: epPast)
            }

            // 6. Missing episode / unsupported provider checks.
            let unknownEp = try episodeRef("999999")
            await #expect(throws: PersonalTrackingError.episodeNotFound(unknownEp)) {
                _ = try await store.markEpisodeWatched(reference: unknownEp)
            }
            #expect(try await store.markEpisodeUnwatched(reference: unknownEp) == false)
            let imdbEp = EpisodeReference(identifier: try #require(ExternalIdentifier(provider: .imdb, literal: "tt123")))
            await #expect(throws: PersonalTrackingError.unsupportedProvider(.imdb)) {
                _ = try await store.markEpisodeWatched(reference: imdbEp)
            }
        }
    }

    @Test func seasonBulkMarkAndUnmarkWithMixedWatchedUnwatchedAndFutureEpisodes() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tInitial = try instant("2026-06-01T08:00:00.111111111Z")
            let tBulk = try instant("2026-06-10T15:30:00.222222222Z")
            let clock = MutableClock(tInitial)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "1010")
            let s1Ref = try seasonRef("10101")
            let e1 = try episodeRef("101011") // already watched
            let e2 = try episodeRef("101012") // past unwatched
            let e3 = try episodeRef("101013") // undated unwatched
            let e4 = try episodeRef("101014") // future unwatched
            let e5 = try episodeRef("101015") // previously watched, later moved to future

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(seriesRef, title: "Bulk Season Series"))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 5)
                _ = try insertEpisode(db, ref: e1, season: s1Ref, number: 1, title: "E1", airDate: try civilDate(2026, 5, 1))
                _ = try insertEpisode(db, ref: e2, season: s1Ref, number: 2, title: "E2", airDate: try civilDate(2026, 5, 8))
                _ = try insertEpisode(db, ref: e3, season: s1Ref, number: 3, title: "E3", airDate: nil)
                _ = try insertEpisode(db, ref: e4, season: s1Ref, number: 4, title: "E4", airDate: try civilDate(2026, 7, 1))
                let e5ID = try insertEpisode(db, ref: e5, season: s1Ref, number: 5, title: "E5", airDate: try civilDate(2026, 7, 8))
                // Seed e5 as previously watched before provider pushed its air date to July.
                try PortableStore.insertEpisodeViewing(db, id: e5ID, viewing: EpisodeViewing(watchedAt: tInitial))
            }

            _ = try await store.markEpisodeWatched(reference: e1)
            clock.set(tBulk)

            // Bulk mark season: marks ONLY e2 and e3 with ONE sampled timestamp tBulk; preserves e1 and e5 at tInitial; skips future e4.
            let bulk = try await store.markSeasonWatched(reference: s1Ref)
            #expect(bulk.markedCount == 2)
            #expect(bulk.sampledAt == tBulk)
            #expect(bulk.markedEpisodes == [e2, e3])
            #expect(try await store.episodeViewing(for: e1) == EpisodeViewing(watchedAt: tInitial))
            #expect(try await store.episodeViewing(for: e2) == EpisodeViewing(watchedAt: tBulk))
            #expect(try await store.episodeViewing(for: e3) == EpisodeViewing(watchedAt: tBulk))
            #expect(try await store.episodeViewing(for: e4) == nil)
            #expect(try await store.episodeViewing(for: e5) == EpisodeViewing(watchedAt: tInitial))
            // All trackable episodes (e1, e2, e3) are now watched and coverage is 5/5 -> series completion created at tBulk!
            #expect(bulk.seriesCompletion == SeriesCompletion(completedAt: tBulk, watchedDate: nil))
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: tBulk, watchedDate: nil))

            // Repeat bulk mark is a pure no-op and does not advance revision.
            let revAfterBulk = try await db.coordinationState().revision
            let repeatBulk = try await store.markSeasonWatched(reference: s1Ref)
            #expect(repeatBulk.markedCount == 0)
            #expect(repeatBulk.markedEpisodes.isEmpty)
            #expect(try await db.coordinationState().revision == revAfterBulk)

            // Bulk unwatch clears EVERY watched row in the season, INCLUDING previously watched future-dated e5,
            // and removes series_completion!
            let removed = try await store.markSeasonUnwatched(reference: s1Ref)
            #expect(removed == 4)
            #expect(try await store.episodeViewing(for: e1) == nil)
            #expect(try await store.episodeViewing(for: e2) == nil)
            #expect(try await store.episodeViewing(for: e3) == nil)
            #expect(try await store.episodeViewing(for: e4) == nil)
            #expect(try await store.episodeViewing(for: e5) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)

            // Repeat bulk unwatch is a pure no-op.
            let revAfterClear = try await db.coordinationState().revision
            #expect(try await store.markSeasonUnwatched(reference: s1Ref) == 0)
            #expect(try await db.coordinationState().revision == revAfterClear)
        }
    }

    @Test func markPreviousAcrossMultipleSeasonsExcludesTargetSpecialsFutureAndMissingEpisodes() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-01T09:00:00Z")
            let t2 = try instant("2026-06-10T18:00:00.555555555Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "1020")
            let s0Ref = try seasonRef("10200")
            let s1Ref = try seasonRef("10201")
            let s2Ref = try seasonRef("10202")
            let s3Ref = try seasonRef("10203")

            let s0e1 = try episodeRef("102001")
            let s1e1 = try episodeRef("102011") // already watched
            let s1e3 = try episodeRef("102013") // note: s1e2 missing (never invented!)
            let s1e4Future = try episodeRef("102014") // future episode in S1
            let s2e1 = try episodeRef("102021") // undated in S2
            let s2e2Target = try episodeRef("102022") // target
            let s2e3After = try episodeRef("102023") // after target
            let s3e1After = try episodeRef("102031") // later season

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(seriesRef, title: "Multi-Season Series"))
                _ = try insertSeason(db, ref: s0Ref, series: seriesRef, number: 0, declaredCount: 1)
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 4)
                _ = try insertSeason(db, ref: s2Ref, series: seriesRef, number: 2, declaredCount: 3)
                _ = try insertSeason(db, ref: s3Ref, series: seriesRef, number: 3, declaredCount: 1)

                _ = try insertEpisode(db, ref: s0e1, season: s0Ref, number: 1, title: "Special 1", airDate: try civilDate(2025, 1, 1))
                _ = try insertEpisode(db, ref: s1e1, season: s1Ref, number: 1, title: "S1E1", airDate: try civilDate(2025, 2, 1))
                _ = try insertEpisode(db, ref: s1e3, season: s1Ref, number: 3, title: "S1E3", airDate: try civilDate(2025, 2, 15))
                _ = try insertEpisode(db, ref: s1e4Future, season: s1Ref, number: 4, title: "S1E4 Future", airDate: try civilDate(2026, 9, 1))
                _ = try insertEpisode(db, ref: s2e1, season: s2Ref, number: 1, title: "S2E1", airDate: nil)
                _ = try insertEpisode(db, ref: s2e2Target, season: s2Ref, number: 2, title: "S2E2 Target", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: s2e3After, season: s2Ref, number: 3, title: "S2E3", airDate: try civilDate(2026, 6, 5))
                _ = try insertEpisode(db, ref: s3e1After, season: s3Ref, number: 1, title: "S3E1", airDate: try civilDate(2026, 6, 6))
            }

            _ = try await store.markEpisodeWatched(reference: s1e1)
            let episodeCountBefore = try await db.read { try PortableStore.recordCounts($0).episodes }

            clock.set(t2)
            let result = try await store.markPreviousEpisodesWatched(before: s2e2Target)
            #expect(result.markedCount == 2)
            #expect(result.sampledAt == t2)
            #expect(result.markedEpisodes == [s1e3, s2e1])

            // Existing watchedAt preserved; newly marked share t2; specials, future, target, and later episodes untouched.
            #expect(try await store.episodeViewing(for: s0e1) == nil)
            #expect(try await store.episodeViewing(for: s1e1) == EpisodeViewing(watchedAt: t1))
            #expect(try await store.episodeViewing(for: s1e3) == EpisodeViewing(watchedAt: t2))
            #expect(try await store.episodeViewing(for: s1e4Future) == nil)
            #expect(try await store.episodeViewing(for: s2e1) == EpisodeViewing(watchedAt: t2))
            #expect(try await store.episodeViewing(for: s2e2Target) == nil)
            #expect(try await store.episodeViewing(for: s2e3After) == nil)
            #expect(try await store.episodeViewing(for: s3e1After) == nil)
            // Never invented missing S1E2.
            #expect(try await db.read { try PortableStore.recordCounts($0).episodes } == episodeCountBefore)

            // Calling mark-previous with a special episode target is a safe no-op (no revision bump).
            let revBeforeSpecial = try await db.coordinationState().revision
            let specialPrev = try await store.markPreviousEpisodesWatched(before: s0e1)
            #expect(specialPrev.markedCount == 0)
            #expect(try await db.coordinationState().revision == revBeforeSpecial)
        }
    }

    // MARK: - M2.05: Coverage, Known-Empty, Future Days, Specials, Out-of-Library, Abandonment & Completion

    @Test func specialsAndOutOfLibraryProgressCoverageStatusAndReconciliation() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00Z")
            let t2 = try instant("2026-06-11T10:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "2000")
            let seriesAlias = try mediaRef(.tvSeries, "92000")
            let s0Ref = try seasonRef("20000")
            let s1Ref = try seasonRef("20001")
            let s0e1 = try episodeRef("200001")
            let s1e1 = try episodeRef("200011")

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try makeMeta([seriesRef, seriesAlias], title: "Specials & Out-of-Library"))
                // Season 0 intentionally partial (declared 2, stored 1) — must NOT block regular series completion!
                _ = try insertSeason(db, ref: s0Ref, series: seriesRef, number: 0, declaredCount: 2)
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: s0e1, season: s0Ref, number: 1, title: "OVA 1", airDate: try civilDate(2025, 1, 1))
                _ = try insertEpisode(db, ref: s1e1, season: s1Ref, number: 1, title: "Regular 1", airDate: try civilDate(2025, 1, 2))
            }

            // 1. Out-of-library special mark: trackable independently, NO completion created, trackingStatus == nil.
            _ = try await store.markEpisodeWatched(reference: s0e1)
            let afterSpecialOut = try #require(try await store.seriesProgress(for: seriesAlias))
            #expect(afterSpecialOut.evaluation.isInLibrary == false)
            #expect(afterSpecialOut.evaluation.trackingStatus == nil)
            #expect(afterSpecialOut.evaluation.watchedSpecialEpisodeCount == 1)
            #expect(afterSpecialOut.evaluation.watchedRegularEpisodeCount == 0)
            #expect(afterSpecialOut.evaluation.isDerivedComplete == false)
            #expect(afterSpecialOut.evaluation.historicalCompletion == nil)

            // 2. Add to library while ONLY special is watched -> zero watched regular episodes => Watch Later!
            _ = try await store.addToLibrary(reference: seriesRef)
            let afterLibWithSpecialOnly = try #require(try await store.seriesProgress(for: seriesRef))
            #expect(afterLibWithSpecialOnly.evaluation.trackingStatus == .watchLater)

            // 3. Remove from library, then mark regular episode watched outside library ->
            //    completion record IS reconciled, trackingStatus remains nil because outside library!
            #expect(try await store.removeFromLibrary(reference: seriesRef) == true)
            clock.set(t2)
            _ = try await store.markEpisodeWatched(reference: s1e1)
            let outCompleted = try #require(try await store.seriesProgress(for: seriesRef))
            #expect(outCompleted.evaluation.trackingStatus == nil)
            #expect(outCompleted.evaluation.hasSufficientCoverage == true)
            #expect(outCompleted.evaluation.isDerivedComplete == true)
            #expect(outCompleted.evaluation.historicalCompletion == SeriesCompletion(completedAt: t2, watchedDate: nil))

            // 4. Unmarking/marking special episode NEVER removes or modifies regular series completion!
            #expect(try await store.markEpisodeUnwatched(reference: s0e1) == true)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t2, watchedDate: nil))
            _ = try await store.markSeasonWatched(reference: s0Ref)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t2, watchedDate: nil))
            #expect(try await store.markSeasonUnwatched(reference: s0Ref) == 1)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t2, watchedDate: nil))
        }
    }

    @Test func partialCoverageKnownEmptyVsUnverifiedEmptyZeroTrackableAndFutureDayTransitions() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let day1 = try instant("2026-06-10T12:00:00Z")
            let day2 = try instant("2026-06-20T12:00:00Z")
            let clock = MutableClock(day1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            // Case A: Partial coverage (declared 2, stored 1) -> never complete, status is Watching.
            let partialSeries = try mediaRef(.tvSeries, "2101")
            let pS1 = try seasonRef("21011")
            let pE1 = try episodeRef("210111")
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(partialSeries, title: "Partial Series"))
                _ = try insertSeason(db, ref: pS1, series: partialSeries, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: pE1, season: pS1, number: 1, title: "P1", airDate: try civilDate(2026, 6, 1))
            }
            _ = try await store.addToLibrary(reference: partialSeries)
            _ = try await store.markEpisodeWatched(reference: pE1)
            let partialEval = try #require(try await store.seriesProgress(for: partialSeries)).evaluation
            #expect(partialEval.hasSufficientCoverage == false)
            #expect(partialEval.regularSeasons.first?.coverageStatus == .partial)
            #expect(partialEval.isDerivedComplete == false)
            #expect(partialEval.historicalCompletion == nil)
            #expect(partialEval.trackingStatus == .watching)

            // Case B: S1 complete (1/1 watched) + S2 unverified empty (declared 0, isKnownEmpty = false) vs explicit known-empty (isKnownEmpty = true).
            let emptyCheckSeries = try mediaRef(.tvSeries, "2102")
            let eS1 = try seasonRef("21021")
            let eS2 = try seasonRef("21022")
            let eS1E1 = try episodeRef("210211")
            let eS2LocalID: SeasonLocalID = try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(emptyCheckSeries, title: "Empty Season Series"))
                _ = try insertSeason(db, ref: eS1, series: emptyCheckSeries, number: 1, declaredCount: 1)
                let s2ID = try insertSeason(db, ref: eS2, series: emptyCheckSeries, number: 2, declaredCount: 0, isKnownEmpty: false)
                _ = try insertEpisode(db, ref: eS1E1, season: eS1, number: 1, title: "E1", airDate: try civilDate(2026, 6, 1))
                return s2ID
            }
            _ = try await store.addToLibrary(reference: emptyCheckSeries)
            _ = try await store.markEpisodeWatched(reference: eS1E1)
            let unverifiedEval = try #require(try await store.seriesProgress(for: emptyCheckSeries)).evaluation
            #expect(unverifiedEval.regularSeasons[1].coverageStatus == .unknown)
            #expect(unverifiedEval.hasSufficientCoverage == false)
            #expect(unverifiedEval.isDerivedComplete == false)
            #expect(unverifiedEval.historicalCompletion == nil)
            #expect(unverifiedEval.trackingStatus == .watching)

            // Upgrade S2 to explicit known-empty -> derived coverage & completion immediately become true (without fabricating historical completion!).
            try await db.write { db in
                try PortableStore.setCoverage(db, season: eS2LocalID, coverage: SeasonCoverage(declaredEpisodeCount: 0, isKnownEmpty: true))
            }
            let knownEmptyEval = try #require(try await store.seriesProgress(for: emptyCheckSeries)).evaluation
            #expect(knownEmptyEval.regularSeasons[1].coverageStatus == .knownEmpty)
            #expect(knownEmptyEval.hasSufficientCoverage == true)
            #expect(knownEmptyEval.isDerivedComplete == true)
            #expect(knownEmptyEval.trackingStatus == .watched)
            // Read-only / metadata change does NOT fabricate a completion record.
            #expect(knownEmptyEval.historicalCompletion == nil)

            // Case C: Zero trackable episodes (known-empty-only series, and future-only series) -> never complete, Watch Later.
            let zeroTrackableSeries = try mediaRef(.tvSeries, "2103")
            let zS1 = try seasonRef("21031")
            let zS2 = try seasonRef("21032")
            let zFutureEp = try episodeRef("210321")
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(zeroTrackableSeries, title: "Zero Trackable Series"))
                _ = try insertSeason(db, ref: zS1, series: zeroTrackableSeries, number: 1, declaredCount: 0, isKnownEmpty: true)
                _ = try insertSeason(db, ref: zS2, series: zeroTrackableSeries, number: 2, declaredCount: 1)
                _ = try insertEpisode(db, ref: zFutureEp, season: zS2, number: 1, title: "Future Pilot", airDate: try civilDate(2026, 6, 15))
            }
            _ = try await store.addToLibrary(reference: zeroTrackableSeries)
            let zeroEval = try #require(try await store.seriesProgress(for: zeroTrackableSeries)).evaluation
            #expect(zeroEval.hasSufficientCoverage == true)
            #expect(zeroEval.storedRegularEpisodeCount == 1)
            #expect(zeroEval.futureRegularEpisodeCount == 1)
            #expect(zeroEval.trackableRegularEpisodeCount == 0)
            #expect(zeroEval.isDerivedComplete == false)
            #expect(zeroEval.trackingStatus == .watchLater)

            // Case D: Future-dated existing progress MUST NOT falsely complete a series when another trackable episode is unwatched,
            //         and MUST keep status as Watching (not Watch Later) because watchedRegularEpisodeCount == 1 > 0.
            let futureProgressSeries = try mediaRef(.tvSeries, "2104")
            let fpS1 = try seasonRef("21041")
            let fpAiredUnwatched = try episodeRef("210411")
            let fpFutureWatched = try episodeRef("210412")
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(futureProgressSeries, title: "Future Progress Series"))
                _ = try insertSeason(db, ref: fpS1, series: futureProgressSeries, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: fpAiredUnwatched, season: fpS1, number: 1, title: "Aired Unwatched", airDate: try civilDate(2026, 6, 1))
                let fID = try insertEpisode(db, ref: fpFutureWatched, season: fpS1, number: 2, title: "Pushed Future", airDate: try civilDate(2026, 6, 15))
                try PortableStore.insertEpisodeViewing(db, id: fID, viewing: EpisodeViewing(watchedAt: day1))
            }
            _ = try await store.addToLibrary(reference: futureProgressSeries)
            let fpEval = try #require(try await store.seriesProgress(for: futureProgressSeries)).evaluation
            #expect(fpEval.hasSufficientCoverage == true)
            #expect(fpEval.trackableRegularEpisodeCount == 1)
            #expect(fpEval.futureRegularEpisodeCount == 1)
            #expect(fpEval.watchedRegularEpisodeCount == 1)
            #expect(fpEval.watchedTrackableRegularEpisodeCount == 0)
            #expect(fpEval.watchedFutureRegularEpisodeCount == 1)
            #expect(fpEval.isDerivedComplete == false)
            #expect(fpEval.trackingStatus == .watching)

            // Case E: Changing current civil day (day1 -> day2) causes a previously complete series with a future episode
            //         to project as Watching while PRESERVING its historical completion record!
            let temporalSeries = try mediaRef(.tvSeries, "2105")
            let tS1 = try seasonRef("21051")
            let tE1 = try episodeRef("210511")
            let tE2Future = try episodeRef("210512")
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(temporalSeries, title: "Temporal Series"))
                _ = try insertSeason(db, ref: tS1, series: temporalSeries, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: tE1, season: tS1, number: 1, title: "T1", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: tE2Future, season: tS1, number: 2, title: "T2", airDate: try civilDate(2026, 6, 15))
            }
            _ = try await store.addToLibrary(reference: temporalSeries)
            _ = try await store.markEpisodeWatched(reference: tE1)
            let onDay1 = try #require(try await store.seriesProgress(for: temporalSeries)).evaluation
            #expect(onDay1.isDerivedComplete == true)
            #expect(onDay1.trackingStatus == .watched)
            #expect(onDay1.historicalCompletion == SeriesCompletion(completedAt: day1, watchedDate: nil))

            // Advance clock to 2026-06-20 (T2 has now aired!) without any DB mutation.
            clock.set(day2)
            let onDay2 = try #require(try await store.seriesProgress(for: temporalSeries)).evaluation
            #expect(onDay2.trackableRegularEpisodeCount == 2)
            #expect(onDay2.watchedTrackableRegularEpisodeCount == 1)
            #expect(onDay2.isDerivedComplete == false)
            #expect(onDay2.trackingStatus == .watching)
            // Historical completion evidence MUST survive passage of time!
            #expect(onDay2.historicalCompletion == SeriesCompletion(completedAt: day1, watchedDate: nil))
        }
    }

    @Test func abandonedCompletedSeriesResumeHistoricalCompletionPreservationAndManualCompletionDates() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tComplete = try instant("2026-06-05T10:00:00.123456789Z")
            let tLater = try instant("2026-06-15T14:00:00Z")
            let clock = MutableClock(tComplete)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let release = try civilDate(2020, 4, 1)
            let seriesRef = try mediaRef(.tvSeries, "2200")
            let s1Ref = try seasonRef("22001")
            let s2Ref = try seasonRef("22002")
            let s1e1 = try episodeRef("220011")
            let s2e1 = try episodeRef("220021")

            let meta = try makeMeta([seriesRef], title: "Abandon & Completion Series", releaseDate: release)
            _ = try await store.addToLibrary(metadata: meta)
            _ = try await store.addFavorite(reference: seriesRef)
            _ = try await store.setRating(9, for: seriesRef)

            try await db.write { db in
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: s1e1, season: s1Ref, number: 1, title: "S1E1", airDate: try civilDate(2020, 4, 1))
            }

            // 1. Cannot set a manual completion date before a completion record exists (must NOT invent one!).
            let revBeforeNoCompletion = try await db.coordinationState().revision
            await #expect(throws: PersonalTrackingError.seriesCompletionNotFound(seriesRef)) {
                _ = try await store.setSeriesCompletionDate(.today, for: seriesRef)
            }
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)
            #expect(try await store.clearSeriesCompletionDate(for: seriesRef) == nil)
            #expect(try await db.coordinationState().revision == revBeforeNoCompletion)

            // 2. Complete the series -> creates completion record with tComplete.
            _ = try await store.markEpisodeWatched(reference: s1e1)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: tComplete, watchedDate: nil))

            // 3. Edit manual completion date (.custom, .releaseDate, .today) preserving exact completedAt.
            clock.set(tLater)
            let customDate = try civilDate(2024, 8, 20)
            let editedCustom = try await store.setSeriesCompletionDate(.custom(customDate), for: seriesRef)
            #expect(editedCustom == SeriesCompletion(completedAt: tComplete, watchedDate: customDate))

            // Same date is a pure no-op.
            let revAfterCustom = try await db.coordinationState().revision
            #expect(try await store.setSeriesCompletionDate(.custom(customDate), for: seriesRef) == editedCustom)
            #expect(try await db.coordinationState().revision == revAfterCustom)

            // Invalid completion dates (before releaseDate / in future) rejected without mutation.
            let beforeRelease = try civilDate(2020, 3, 31)
            let futureDay = try civilDate(2026, 6, 16)
            let june15 = try civilDate(2026, 6, 15)
            await #expect(throws: PersonalTrackingError.watchedDateBeforeReleaseDate(date: beforeRelease, releaseDate: release)) {
                _ = try await store.setSeriesCompletionDate(.custom(beforeRelease), for: seriesRef)
            }
            await #expect(throws: PersonalTrackingError.watchedDateInFuture(date: futureDay, today: june15)) {
                _ = try await store.setSeriesCompletionDate(.custom(futureDay), for: seriesRef)
            }
            #expect(try await store.seriesCompletion(for: seriesRef) == editedCustom)

            // 4. Abandon a COMPLETED series -> status becomes .abandoned, all facts & completion preserved!
            #expect(try await store.abandonSeries(reference: seriesRef) == true)
            let revAfterAbandon = try await db.coordinationState().revision
            #expect(try await store.abandonSeries(reference: seriesRef) == false) // idempotent no-op
            #expect(try await db.coordinationState().revision == revAfterAbandon)

            let abandonedSnap = try #require(try await store.seriesProgress(for: seriesRef))
            #expect(abandonedSnap.evaluation.isAbandoned == true)
            #expect(abandonedSnap.evaluation.isDerivedComplete == true)
            #expect(abandonedSnap.evaluation.trackingStatus == .abandoned)
            #expect(abandonedSnap.evaluation.historicalCompletion == editedCustom)
            #expect(try await store.favorite(for: seriesRef) == Favorite(addedAt: tComplete))
            #expect(try await store.rating(for: seriesRef)?.value == 9)
            #expect(try await store.episodeViewing(for: s1e1) == EpisodeViewing(watchedAt: tComplete))

            // 5. Resume removes ONLY the abandonment override -> status derives back to .watched!
            #expect(try await store.resumeSeries(reference: seriesRef) == true)
            let revAfterResume = try await db.coordinationState().revision
            #expect(try await store.resumeSeries(reference: seriesRef) == false) // idempotent no-op
            #expect(try await db.coordinationState().revision == revAfterResume)

            let resumedSnap = try #require(try await store.seriesProgress(for: seriesRef))
            #expect(resumedSnap.evaluation.isAbandoned == false)
            #expect(resumedSnap.evaluation.trackingStatus == .watched)
            #expect(resumedSnap.evaluation.historicalCompletion == editedCustom)
            #expect(try await store.rating(for: seriesRef)?.value == 9)

            // 6. Metadata adds Season 2 (1 aired episode) -> derived status becomes .watching,
            //    while historical completion (completedAt=tComplete, watchedDate=customDate) is PRESERVED!
            try await db.write { db in
                _ = try insertSeason(db, ref: s2Ref, series: seriesRef, number: 2, declaredCount: 1)
                _ = try insertEpisode(db, ref: s2e1, season: s2Ref, number: 1, title: "S2E1", airDate: try civilDate(2026, 6, 10))
            }
            let afterMetadataSnap = try #require(try await store.seriesProgress(for: seriesRef))
            #expect(afterMetadataSnap.evaluation.isDerivedComplete == false)
            #expect(afterMetadataSnap.evaluation.trackingStatus == .watching)
            #expect(afterMetadataSnap.evaluation.historicalCompletion == editedCustom)

            // 7. Marking S2E1 establishes completion again -> reconciliation PRESERVES existing completedAt and manual watchedDate!
            _ = try await store.markEpisodeWatched(reference: s2e1)
            #expect(try await store.seriesCompletion(for: seriesRef) == editedCustom)

            // 8. Clear manual completion date -> preserves completedAt, clears watchedDate; repeat clear is no-op.
            let cleared = try await store.clearSeriesCompletionDate(for: seriesRef)
            #expect(cleared == SeriesCompletion(completedAt: tComplete, watchedDate: nil))
            let revAfterClear = try await db.coordinationState().revision
            #expect(try await store.clearSeriesCompletionDate(for: seriesRef) == SeriesCompletion(completedAt: tComplete, watchedDate: nil))
            #expect(try await db.coordinationState().revision == revAfterClear)

            // 9. Unmarking the post-completion episode preserves completion (D-07); unmarking an original one deletes it.
            #expect(try await store.markEpisodeUnwatched(reference: s2e1) == true)
            #expect(try await store.seriesCompletion(for: seriesRef) == cleared)
            #expect(try await store.markEpisodeUnwatched(reference: s1e1) == true)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)

            // 10. Abandoning a series outside the library fails with libraryMembershipRequired.
            let nonMemberRef = try mediaRef(.tvSeries, "2201")
            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(nonMemberRef, title: "Out-of-Library Series"))
            }
            await #expect(throws: PersonalTrackingError.libraryMembershipRequired(nonMemberRef)) {
                _ = try await store.abandonSeries(reference: nonMemberRef)
            }
            // Movie reference rejected for series-only APIs.
            let movieRef = try mediaRef(.movie, "2200")
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .tvSeries, actual: .movie)) {
                _ = try await store.abandonSeries(reference: movieRef)
            }
            await #expect(throws: PersonalTrackingError.invalidMediaKind(expected: .tvSeries, actual: .movie)) {
                _ = try await store.setSeriesCompletionDate(.today, for: movieRef)
            }
        }
    }

    // MARK: - M2.06: Exact Episode Date Editing, DST Gap/Overlap, Skipped Day, Nanoseconds & Competing Editors

    @Test func episodeDateRebasingPureDSTGapOverlapOffsetsSkippedDayAndNanoseconds() throws {
        // 1. Exact nanosecond preservation across pre-epoch and 0/3/6/9 fractional digits in UTC.
        let utc = TimeZone(secondsFromGMT: 0)!
        let preEpoch = try instant("1969-12-31T23:59:59.999999999Z")
        let rebasedPreEpoch = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: preEpoch,
            to: try civilDate(1969, 12, 30),
            in: utc
        )
        #expect(rebasedPreEpoch == (try instant("1969-12-30T23:59:59.999999999Z")))
        #expect(rebasedPreEpoch.nanoseconds == 999_999_999)

        let nano1 = try instant("2026-06-10T14:25:36.000000001Z")
        let rebasedNano1 = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: nano1,
            to: try civilDate(2025, 1, 15),
            in: utc
        )
        #expect(rebasedNano1 == (try instant("2025-01-15T14:25:36.000000001Z")))
        #expect(rebasedNano1.nanoseconds == 1)

        // 2. Spring-forward DST gap (America/New_York 2026-03-08: 02:00 -> 03:00, gap = +1h).
        //    Local 02:30:15.123456789 from 2026-03-07 (-05:00) moves to 2026-03-08 03:30:15.123456789-04:00 (07:30:15.123456789Z).
        let ny = try #require(TimeZone(identifier: "America/New_York"))
        let beforeSpringGap = try instant("2026-03-07T07:30:15.123456789Z") // 02:30:15 EST
        let springGapRebased = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: beforeSpringGap,
            to: try civilDate(2026, 3, 8),
            in: ny
        )
        #expect(springGapRebased == (try instant("2026-03-08T07:30:15.123456789Z"))) // 03:30:15 EDT
        #expect(springGapRebased.nanoseconds == 123_456_789)

        // 30-minute DST gap (Australia/Lord_Howe 2026-10-04: 02:00+10:30 -> 02:30+11:00).
        let lordHowe = try #require(TimeZone(identifier: "Australia/Lord_Howe"))
        // 2026-10-03 02:15:00+10:30 = 2026-10-02T15:45:00Z
        let beforeHalfHourGap = try instant("2026-10-02T15:45:00.777777777Z")
        let halfHourGapRebased = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: beforeHalfHourGap,
            to: try civilDate(2026, 10, 4),
            in: lordHowe
        )
        // Shifts forward by 30m -> 2026-10-04 02:45:00+11:00 = 2026-10-03T15:45:00.777777777Z
        #expect(halfHourGapRebased == (try instant("2026-10-03T15:45:00.777777777Z")))

        // 3. Autumn fall-back DST overlap (America/New_York 2026-11-01: 01:00..01:59 occurs twice: EDT -04:00 then EST -05:00).
        //    3a. Source in EDT (-04:00) preserves earlier offset (-04:00 -> 05:30:45Z).
        let sourceEDT = try instant("2026-10-31T05:30:45.987654321Z") // 2026-10-31 01:30:45 EDT (-04:00)
        let overlapPreservedEarly = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: sourceEDT,
            to: try civilDate(2026, 11, 1),
            in: ny
        )
        #expect(overlapPreservedEarly == (try instant("2026-11-01T05:30:45.987654321Z"))) // 01:30:45 EDT (-04:00)

        //    3b. Source in EST (-05:00) preserves later offset (-05:00 -> 06:30:45Z).
        let sourceEST = try instant("2026-11-02T06:30:45.987654321Z") // 2026-11-02 01:30:45 EST (-05:00)
        let overlapPreservedLate = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: sourceEST,
            to: try civilDate(2026, 11, 1),
            in: ny
        )
        #expect(overlapPreservedLate == (try instant("2026-11-01T06:30:45.987654321Z"))) // 01:30:45 EST (-05:00)

        //    3c. Source offset NOT valid on the overlap day -> falls back to EARLIER occurrence!
        //        In Pacific/Apia: 2011-12-29 03:30:00 was UTC-10:00 (2011-12-29T13:30:00Z).
        //        On 2012-04-01, Pacific/Apia fell back from UTC+14:00 to UTC+13:00 at 04:00->03:00, so 03:30 occurred twice:
        //        earlier = 2012-03-31T13:30:00Z (+14:00), later = 2012-03-31T14:30:00Z (+13:00).
        //        Since -10:00 is neither +14:00 nor +13:00, policy MUST select earlier (+14:00).
        let apia = try #require(TimeZone(identifier: "Pacific/Apia"))
        let apiaOldOffset = try instant("2011-12-29T13:30:00.246813579Z") // 2011-12-29 03:30:00-10:00
        let apiaOverlapFallback = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: apiaOldOffset,
            to: try civilDate(2012, 4, 1),
            in: apia
        )
        #expect(apiaOverlapFallback == (try instant("2012-03-31T13:30:00.246813579Z"))) // 2012-04-01 03:30:00+14:00

        // 4. Entirely skipped civil day: Pacific/Apia 2011-12-30 MUST be rejected!
        let skippedApiaDay = try civilDate(2011, 12, 30)
        #expect(throws: PersonalTrackingError.unresolvableEpisodeLocalDate(date: skippedApiaDay)) {
            _ = try EpisodeWatchedDatePolicy.rebase(
                existingWatchedAt: apiaOldOffset,
                to: skippedApiaDay,
                in: apia
            )
        }
        // Verify with a post-jump instant too (2012-01-01 12:00:00+14:00 -> 2011-12-31T22:00:00Z).
        let apiaPostJump = try instant("2011-12-31T22:00:00.500000001Z")
        #expect(throws: PersonalTrackingError.unresolvableEpisodeLocalDate(date: skippedApiaDay)) {
            _ = try EpisodeWatchedDatePolicy.rebase(
                existingWatchedAt: apiaPostJump,
                to: skippedApiaDay,
                in: apia
            )
        }

        // 5. Partial-day DST gap that pushes past midnight onto the next civil day MUST be rejected!
        //    In America/Godthab on 2025-03-29, 23:00:00 (-02:00) jumps to 2025-03-30 00:00:00 (-01:00).
        let godthab = try #require(TimeZone(identifier: "America/Godthab"))
        let godthabGapDay = try civilDate(2025, 3, 29)
        // 2025-03-28 23:30:00-02:00 = 2025-03-29T01:30:00Z -> shifting +1h lands on 2025-03-30 00:30:00 (next day -> reject!).
        let godthab2330 = try instant("2025-03-29T01:30:00.333333333Z")
        #expect(throws: PersonalTrackingError.unresolvableEpisodeLocalDate(date: godthabGapDay)) {
            _ = try EpisodeWatchedDatePolicy.rebase(
                existingWatchedAt: godthab2330,
                to: godthabGapDay,
                in: godthab
            )
        }
        // 2025-03-28 22:30:00-02:00 = 2025-03-29T00:30:00Z -> valid on 2025-03-29 before the 23:00 gap!
        let godthab2230 = try instant("2025-03-29T00:30:00.333333333Z")
        let godthabValid = try EpisodeWatchedDatePolicy.rebase(
            existingWatchedAt: godthab2230,
            to: godthabGapDay,
            in: godthab
        )
        #expect(godthabValid == (try instant("2025-03-30T00:30:00.333333333Z")))
    }

    @Test func pureSeriesCoverageCompletionAndTrackingPrecedenceMatrix() throws {
        let today = try civilDate(2026, 6, 10)
        let past = try civilDate(2026, 6, 1)
        let future = try civilDate(2026, 6, 20)
        let hist = SeriesCompletion(completedAt: try instant("2025-01-01T00:00:00Z"), watchedDate: try civilDate(2025, 1, 1))

        // 1. Zero regular seasons -> insufficient coverage, never complete, Watch Later in library / nil outside.
        let noRegularOut = SeriesProgressPolicy.evaluateSeries(
            seasons: [],
            isInLibrary: false,
            isAbandoned: false,
            historicalCompletion: hist,
            today: today
        )
        #expect(noRegularOut.hasSufficientCoverage == false)
        #expect(noRegularOut.isDerivedComplete == false)
        #expect(noRegularOut.declaredRegularEpisodeCount == nil)
        #expect(noRegularOut.trackingStatus == nil)
        #expect(noRegularOut.historicalCompletion == hist)

        // 2. Stored > declared (e.g. declared=1, stored=3) with an unwatched surplus -> partial coverage, NOT complete.
        // A watched surplus is an episode the provider withdrew, covered in MetadataRefreshM43Tests.
        let s1Num = try #require(SeasonNumber(1))
        let overStored = SeriesProgressPolicy.evaluateSeries(
            seasons: [
                SeasonProgressInput(
                    seasonNumber: s1Num,
                    declaredCoverage: SeasonCoverage(declaredEpisodeCount: 1),
                    episodes: [
                        EpisodeProgressInput(airDate: past, isWatched: true),
                        EpisodeProgressInput(airDate: past, isWatched: false),
                        EpisodeProgressInput(airDate: past, isWatched: false)
                    ]
                )
            ],
            isInLibrary: true,
            isAbandoned: false,
            historicalCompletion: nil,
            today: today
        )
        #expect(overStored.regularSeasons[0].coverageStatus == .partial)
        #expect(overStored.hasSufficientCoverage == false)
        #expect(overStored.isDerivedComplete == false)
        #expect(overStored.trackingStatus == .watching)

        // 3. Missing declared count (declaredCoverage == nil) -> partial, declaredRegularEpisodeCount == nil.
        let missingDeclared = SeriesProgressPolicy.evaluateSeries(
            seasons: [
                SeasonProgressInput(
                    seasonNumber: s1Num,
                    declaredCoverage: nil,
                    episodes: [EpisodeProgressInput(airDate: past, isWatched: true)]
                )
            ],
            isInLibrary: true,
            isAbandoned: false,
            historicalCompletion: nil,
            today: today
        )
        #expect(missingDeclared.regularSeasons[0].coverageStatus == .partial)
        #expect(missingDeclared.declaredRegularEpisodeCount == nil)
        #expect(missingDeclared.hasSufficientCoverage == false)
        #expect(missingDeclared.trackingStatus == .watching)

        // 4. All future episodes with 1 previously watched -> 0 trackable, watchedRegular=1 -> Watching (not Watched, not Watch Later).
        let onlyFutureWatched = SeriesProgressPolicy.evaluateSeries(
            seasons: [
                SeasonProgressInput(
                    seasonNumber: s1Num,
                    declaredCoverage: SeasonCoverage(declaredEpisodeCount: 1),
                    episodes: [EpisodeProgressInput(airDate: future, isWatched: true)]
                )
            ],
            isInLibrary: true,
            isAbandoned: false,
            historicalCompletion: nil,
            today: today
        )
        #expect(onlyFutureWatched.hasSufficientCoverage == true)
        #expect(onlyFutureWatched.trackableRegularEpisodeCount == 0)
        #expect(onlyFutureWatched.watchedRegularEpisodeCount == 1)
        #expect(onlyFutureWatched.watchedTrackableRegularEpisodeCount == 0)
        #expect(onlyFutureWatched.watchedFutureRegularEpisodeCount == 1)
        #expect(onlyFutureWatched.isDerivedComplete == false)
        #expect(onlyFutureWatched.trackingStatus == .watching)

        // 5. Full coverage + 1 trackable watched + 1 future watched -> complete & Watched!
        let mixedFutureAndTrackableWatched = SeriesProgressPolicy.evaluateSeries(
            seasons: [
                SeasonProgressInput(
                    seasonNumber: s1Num,
                    declaredCoverage: SeasonCoverage(declaredEpisodeCount: 2),
                    episodes: [
                        EpisodeProgressInput(airDate: past, isWatched: true),
                        EpisodeProgressInput(airDate: future, isWatched: true)
                    ]
                )
            ],
            isInLibrary: true,
            isAbandoned: false,
            historicalCompletion: nil,
            today: today
        )
        #expect(mixedFutureAndTrackableWatched.hasSufficientCoverage == true)
        #expect(mixedFutureAndTrackableWatched.trackableRegularEpisodeCount == 1)
        #expect(mixedFutureAndTrackableWatched.watchedRegularEpisodeCount == 2)
        #expect(mixedFutureAndTrackableWatched.watchedTrackableRegularEpisodeCount == 1)
        #expect(mixedFutureAndTrackableWatched.watchedFutureRegularEpisodeCount == 1)
        #expect(mixedFutureAndTrackableWatched.isDerivedComplete == true)
        #expect(mixedFutureAndTrackableWatched.trackingStatus == .watched)
    }

    @Test func episodeDateEditingCompareAndUpdateStaleExpectedCompetingEditorsAndCompletionIndependence() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let ny = try #require(TimeZone(identifier: "America/New_York"))
            let apia = try #require(TimeZone(identifier: "Pacific/Apia"))
            let zone = MutableTimeZone(ny)

            // 2026-11-02 01:30:45.123456789 EST (-05:00) = 2026-11-02T06:30:45.123456789Z
            let tWatched = try instant("2026-11-02T06:30:45.123456789Z")
            let tNow = try instant("2026-11-05T15:00:00Z")
            let clock = MutableClock(tWatched)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: zone.current)

            let seriesRef = try mediaRef(.tvSeries, "2300")
            let s1Ref = try seasonRef("23001")
            let e1Ref = try episodeRef("230011")
            let e2Ref = try episodeRef("230012")
            let airDate = try civilDate(2011, 1, 1)

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(seriesRef, title: "Date Edit Series"))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: e1Ref, season: s1Ref, number: 1, title: "E1", airDate: airDate)
                _ = try insertEpisode(db, ref: e2Ref, season: s1Ref, number: 2, title: "E2", airDate: airDate)
            }

            // 1. Editing an unwatched episode fails cleanly.
            await #expect(throws: PersonalTrackingError.episodeNotWatched(e1Ref)) {
                _ = try await store.editEpisodeWatchedDate(
                    for: e1Ref,
                    expectedWatchedAt: tWatched,
                    to: try civilDate(2026, 11, 1)
                )
            }

            // Mark both episodes -> completes series with completedAt = tWatched.
            _ = try await store.markEpisodeWatched(reference: e1Ref)
            _ = try await store.markEpisodeWatched(reference: e2Ref)
            let completionBeforeEdit = try #require(try await store.seriesCompletion(for: seriesRef))
            #expect(completionBeforeEdit == SeriesCompletion(completedAt: tWatched, watchedDate: nil))

            // Advance clock to 2026-11-05.
            clock.set(tNow)

            // 2. Validate airDate & today boundaries without mutating DB.
            let beforeAir = try civilDate(2010, 12, 31)
            let futureDay = try civilDate(2026, 11, 6)
            let nov5 = try civilDate(2026, 11, 5)
            let revBeforeErrors = try await db.coordinationState().revision
            await #expect(throws: PersonalTrackingError.watchedDateBeforeAirDate(date: beforeAir, airDate: airDate)) {
                _ = try await store.editEpisodeWatchedDate(for: e1Ref, expectedWatchedAt: tWatched, to: beforeAir)
            }
            await #expect(throws: PersonalTrackingError.watchedDateInFuture(date: futureDay, today: nov5)) {
                _ = try await store.editEpisodeWatchedDate(for: e1Ref, expectedWatchedAt: tWatched, to: futureDay)
            }
            #expect(try await db.coordinationState().revision == revBeforeErrors)

            // 3. Edit into autumn overlap (2026-11-01): preserves EST -05:00 offset & exact 9-digit nanos,
            //    and leaves series_completion completely untouched!
            let editedOverlap = try await store.editEpisodeWatchedDate(
                for: e1Ref,
                expectedWatchedAt: tWatched,
                to: try civilDate(2026, 11, 1)
            )
            let expectedOverlap = try instant("2026-11-01T06:30:45.123456789Z")
            #expect(editedOverlap == EpisodeViewing(watchedAt: expectedOverlap))
            #expect(try await store.episodeViewing(for: e1Ref) == editedOverlap)
            #expect(try await store.seriesCompletion(for: seriesRef) == completionBeforeEdit)

            // 4. Stale expected timestamp is rejected and does NOT overwrite committed value or bump revision.
            let revBeforeStale = try await db.coordinationState().revision
            await #expect(throws: PersonalTrackingError.staleEpisodeWatchedInstant(expected: tWatched, actual: expectedOverlap)) {
                _ = try await store.editEpisodeWatchedDate(
                    for: e1Ref,
                    expectedWatchedAt: tWatched,
                    to: try civilDate(2026, 10, 20)
                )
            }
            #expect(try await store.episodeViewing(for: e1Ref) == editedOverlap)
            #expect(try await db.coordinationState().revision == revBeforeStale)

            // 5. Skipped civil day (Pacific/Apia 2011-12-30) fails cleanly inside persistence without modifying DB.
            zone.set(apia)
            let skippedDay = try civilDate(2011, 12, 30)
            let revBeforeSkipped = try await db.coordinationState().revision
            await #expect(throws: PersonalTrackingError.unresolvableEpisodeLocalDate(date: skippedDay)) {
                _ = try await store.editEpisodeWatchedDate(
                    for: e1Ref,
                    expectedWatchedAt: expectedOverlap,
                    to: skippedDay
                )
            }
            #expect(try await store.episodeViewing(for: e1Ref) == editedOverlap)
            #expect(try await db.coordinationState().revision == revBeforeSkipped)

            // 6. Competing concurrent episode date editors both targeting expectedOverlap ->
            //    exactly ONE wins, ONE fails with staleEpisodeWatchedInstant, DB matches winner!
            zone.set(ny)
            let dayA = try civilDate(2026, 10, 10)
            let dayB = try civilDate(2026, 10, 12)
            let results: [Result<EpisodeViewing, any Error>] = await withTaskGroup(of: Result<EpisodeViewing, any Error>.self) { group in
                group.addTask {
                    do {
                        return .success(try await store.editEpisodeWatchedDate(for: e1Ref, expectedWatchedAt: expectedOverlap, to: dayA))
                    } catch {
                        return .failure(error)
                    }
                }
                group.addTask {
                    do {
                        return .success(try await store.editEpisodeWatchedDate(for: e1Ref, expectedWatchedAt: expectedOverlap, to: dayB))
                    } catch {
                        return .failure(error)
                    }
                }
                var collected: [Result<EpisodeViewing, any Error>] = []
                for await outcome in group {
                    collected.append(outcome)
                }
                return collected
            }

            let successes = results.compactMap { try? $0.get() }
            let failures = results.compactMap { result -> PersonalTrackingError? in
                if case .failure(let error as PersonalTrackingError) = result { return error }
                return nil
            }
            #expect(successes.count == 1)
            #expect(failures.count == 1)
            let winner = try #require(successes.first)
            #expect(try await store.episodeViewing(for: e1Ref) == winner)
            #expect(failures.first == .staleEpisodeWatchedInstant(expected: expectedOverlap, actual: winner.watchedAt))
            #expect(try await store.seriesCompletion(for: seriesRef) == completionBeforeEdit)

            // 7. Generation/revision fencing also guards episode date edits.
            let staleFence = try await db.captureFence(checkRevision: true)
            _ = try await store.addToLibrary(reference: seriesRef) // bumps revision
            await #expect(throws: PersistenceError.staleRevision) {
                _ = try await store.editEpisodeWatchedDate(
                    for: e1Ref,
                    expectedWatchedAt: winner.watchedAt,
                    to: try civilDate(2026, 10, 15),
                    expecting: staleFence
                )
            }
            #expect(try await store.episodeViewing(for: e1Ref) == winner)
        }
    }

    // MARK: - Conditional Undo Boundary (R-13 / DOMAIN-CONTINUE-001)

    @Test func conditionalUndoMarkEditUndoMarkRestoreUndoExistingProgressAndCompletionReconciliation() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00.111222333Z")
            let t2 = try instant("2026-06-10T11:00:00.444555666Z")
            let t3 = try instant("2026-06-10T12:00:00.777888999Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "2400")
            let s0Ref = try seasonRef("24000")
            let s1Ref = try seasonRef("24001")
            let s0e1 = try episodeRef("240001")
            let e1 = try episodeRef("240011")
            let e2 = try episodeRef("240012")

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(seriesRef, title: "Undo Boundary Series"))
                _ = try insertSeason(db, ref: s0Ref, series: seriesRef, number: 0, declaredCount: 1)
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 2)
                _ = try insertEpisode(db, ref: s0e1, season: s0Ref, number: 1, title: "S0E1", airDate: try civilDate(2026, 1, 1))
                _ = try insertEpisode(db, ref: e1, season: s1Ref, number: 1, title: "S1E1", airDate: try civilDate(2026, 1, 2))
                _ = try insertEpisode(db, ref: e2, season: s1Ref, number: 2, title: "S1E2", airDate: try civilDate(2026, 1, 3))
            }

            // 1. Existing progress inserted BEFORE attempted mark -> NO Undo authorization issued!
            _ = try await store.markEpisodeWatched(reference: e1)
            clock.set(t2)
            let repeatMark = try await store.markEpisodeWatched(reference: e1)
            #expect(repeatMark.didInsert == false)
            #expect(repeatMark.undoToken == nil)
            #expect(repeatMark.viewing == EpisodeViewing(watchedAt: t1))

            // 2. Mark final regular episode e2 -> inserts viewing AND completes series -> Undo reverses BOTH atomically!
            let completingMark = try await store.markEpisodeWatched(reference: e2)
            #expect(completingMark.didInsert == true)
            let completingToken = try #require(completingMark.undoToken)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t2, watchedDate: nil))

            let undoSuccess = try await store.undoEpisodeMark(completingToken)
            #expect(undoSuccess == .undone(episode: e2, removedWatchedAt: t2))
            #expect(try await store.episodeViewing(for: e2) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)

            // Re-applying the same Undo token is rejected (staleMutationRevision) without bumping revision.
            let revAfterUndo = try await db.coordinationState().revision
            let secondUndo = try await store.undoEpisodeMark(completingToken)
            #expect(secondUndo == .rejected(.staleMutationRevision(
                expected: completingToken.mutationRevision,
                actual: revAfterUndo
            )))
            #expect(try await db.coordinationState().revision == revAfterUndo)

            // 3. Mark -> Edit date -> Undo (mark/edit/Undo interleaving): MUST reject and preserve edited date!
            clock.set(t3)
            let markBeforeEdit = try await store.markEpisodeWatched(reference: e2)
            let editRaceToken = try #require(markBeforeEdit.undoToken)
            let editedViewing = try await store.editEpisodeWatchedDate(
                for: e2,
                expectedWatchedAt: t3,
                to: try civilDate(2026, 6, 5)
            )
            let revAfterEdit = try await db.coordinationState().revision
            let undoAfterEdit = try await store.undoEpisodeMark(editRaceToken)
            #expect(undoAfterEdit == .rejected(.staleMutationRevision(
                expected: editRaceToken.mutationRevision,
                actual: revAfterEdit
            )))
            // Edited date and series completion remain completely intact!
            #expect(try await store.episodeViewing(for: e2) == editedViewing)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t3, watchedDate: nil))

            // 4. Special mark + Undo NEVER removes existing regular series completion!
            let specialMark = try await store.markEpisodeWatched(reference: s0e1)
            let specialToken = try #require(specialMark.undoToken)
            let undoSpecial = try await store.undoEpisodeMark(specialToken)
            #expect(undoSpecial == .undone(episode: s0e1, removedWatchedAt: t3))
            #expect(try await store.episodeViewing(for: s0e1) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t3, watchedDate: nil))

            // 5. Mark -> FAILED/ROLLED-BACK restore -> Undo (mark/restore/Undo interleaving):
            //    Restore failure advances generation (G -> G+2) while leaving revision and rows intact ->
            //    Undo MUST be rejected with staleRestoreGeneration and preserve committed data!
            let specialMark2 = try await store.markEpisodeWatched(reference: s0e1)
            let preFailedRestoreToken = try #require(specialMark2.undoToken)
            struct InjectedRestoreFailure: Error {}
            await #expect(throws: InjectedRestoreFailure.self) {
                try await db.replace { _ in throw InjectedRestoreFailure() }
            }
            let genAfterFailedRestore = try await db.coordinationState().generation
            let revAfterFailedRestore = try await db.coordinationState().revision
            let undoAfterFailedRestore = try await store.undoEpisodeMark(preFailedRestoreToken)
            #expect(undoAfterFailedRestore == .rejected(.staleRestoreGeneration(
                expected: preFailedRestoreToken.restoreGeneration,
                actual: genAfterFailedRestore
            )))
            #expect(try await store.episodeViewing(for: s0e1) == EpisodeViewing(watchedAt: t3))
            #expect(try await db.coordinationState().revision == revAfterFailedRestore)

            // 6. Mark -> SUCCESSFUL backup restore -> Undo: MUST reject with staleRestoreGeneration and preserve restored state!
            let exportService = BackupExportService(database: db, clock: { t3 })
            let exported = try await exportService.testExport()
            let exportURL = url.deletingLastPathComponent().appendingPathComponent("undo-restore-snapshot.json")
            try exported.data.write(to: exportURL)

            #expect(try await store.markEpisodeUnwatched(reference: s0e1) == true)
            let markBeforeSuccessRestore = try await store.markEpisodeWatched(reference: s0e1)
            let preSuccessRestoreToken = try #require(markBeforeSuccessRestore.undoToken)

            let restoreService = BackupRestoreService(database: db)
            let plan = try await restoreService.prepareImport(from: exportURL)
            let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
            let restoreOutcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
            #expect(restoreOutcome.didCommitDatabaseChanges)

            let genAfterSuccessRestore = try await db.coordinationState().generation
            let undoAfterSuccessRestore = try await store.undoEpisodeMark(preSuccessRestoreToken)
            #expect(undoAfterSuccessRestore == .rejected(.staleRestoreGeneration(
                expected: preSuccessRestoreToken.restoreGeneration,
                actual: genAfterSuccessRestore
            )))
            // Restored viewing from snapshot (where s0e1 was watched) is preserved untouched!
            #expect(try await store.episodeViewing(for: s0e1) == EpisodeViewing(watchedAt: t3))
        }
    }

    // MARK: - Transaction Rollback & Committed Observation Behavior

    @Test(.timeLimit(.minutes(1))) func transactionRollbackAndCommittedObservationsAcrossEpisodeSeasonSeries() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let t1 = try instant("2026-06-10T10:00:00Z")
            let t2 = try instant("2026-06-11T10:00:00Z")
            let clock = MutableClock(t1)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { TimeZone(secondsFromGMT: 0)! })

            let seriesRef = try mediaRef(.tvSeries, "2500")
            let seriesAlias = try mediaRef(.tvSeries, "92500")
            let s1Ref = try seasonRef("25001")
            let e1Ref = try episodeRef("250011")

            try await db.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try makeMeta([seriesRef, seriesAlias], title: "Observed Series"))
                _ = try insertSeason(db, ref: s1Ref, series: seriesRef, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: e1Ref, season: s1Ref, number: 1, title: "Pilot", airDate: try civilDate(2026, 6, 1))
            }
            _ = try await store.addToLibrary(reference: seriesRef)

            // 1. Mid-transaction rollback: abort on series_completion insert rolls back episode_viewing AND revision!
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER test_abort_completion_insert BEFORE INSERT ON series_completion
                    BEGIN
                        SELECT RAISE(ABORT, 'injected completion insert failure');
                    END;
                    """)
            }
            let revBeforeAbort = try await db.coordinationState().revision
            await #expect(throws: DatabaseError.self) {
                _ = try await store.markEpisodeWatched(reference: e1Ref)
            }
            #expect(try await store.episodeViewing(for: e1Ref) == nil)
            #expect(try await store.seriesCompletion(for: seriesRef) == nil)
            #expect(try await db.coordinationState().revision == revBeforeAbort)
            try await db.write { db in
                try db.execute(sql: "DROP TRIGGER test_abort_completion_insert")
            }

            // 2. Committed observations via alias and episode/season refs never emit rolled-back writes.
            var epObs: AsyncValueObservation<EpisodeViewing?>.Iterator? = store.observeEpisodeViewing(for: e1Ref).makeAsyncIterator()
            var seasonObs: AsyncValueObservation<SeasonProgressSnapshot?>.Iterator? = store.observeSeasonProgress(for: s1Ref).makeAsyncIterator()
            var seriesObs: AsyncValueObservation<SeriesProgressSnapshot?>.Iterator? = store.observeSeriesProgress(for: seriesAlias).makeAsyncIterator()
            var completionObs: AsyncValueObservation<SeriesCompletion?>.Iterator? = store.observeSeriesCompletion(for: seriesAlias).makeAsyncIterator()
            var abandonedObs: AsyncValueObservation<Bool>.Iterator? = store.observeIsSeriesAbandoned(for: seriesAlias).makeAsyncIterator()
            defer {
                epObs = nil
                seasonObs = nil
                seriesObs = nil
                completionObs = nil
                abandonedObs = nil
            }

            // Initial snapshots.
            #expect(try await epObs?.next() == .some(nil))
            let initialSeason = try #require(try await seasonObs?.next() ?? nil)
            #expect(initialSeason.summary.watchedEpisodeCount == 0)
            let initialSeries = try #require(try await seriesObs?.next() ?? nil)
            #expect(initialSeries.evaluation.trackingStatus == .watchLater)
            #expect(try await completionObs?.next() == .some(nil))
            #expect(try await abandonedObs?.next() == .some(false))

            // Mark e1 watched -> all observers receive committed completion & watched state.
            let markResult = try await store.markEpisodeWatched(reference: e1Ref)
            let undoToken = try #require(markResult.undoToken)
            #expect(try await epObs?.next() == .some(EpisodeViewing(watchedAt: t1)))
            let watchedSeason = try #require(try await seasonObs?.next() ?? nil)
            #expect(watchedSeason.summary.watchedEpisodeCount == 1)
            let watchedSeries = try #require(try await seriesObs?.next() ?? nil)
            #expect(watchedSeries.evaluation.trackingStatus == .watched)
            #expect(try await completionObs?.next() == .some(SeriesCompletion(completedAt: t1, watchedDate: nil)))

            // Inject rollback on series_completion DELETE without advancing revision so Undo hits the DB trigger and rolls back atomically!
            _ = try await db.writeConditional { db in
                try db.execute(sql: """
                    CREATE TRIGGER test_abort_completion_delete BEFORE DELETE ON series_completion
                    BEGIN
                        SELECT RAISE(ABORT, 'injected completion delete failure');
                    END;
                    """)
                return ((), false)
            }
            let revBeforeUndoAbort = try await db.coordinationState().revision
            await #expect(throws: DatabaseError.self) {
                _ = try await store.undoEpisodeMark(undoToken)
            }
            #expect(try await store.episodeViewing(for: e1Ref) == EpisodeViewing(watchedAt: t1))
            #expect(try await store.seriesCompletion(for: seriesRef) == SeriesCompletion(completedAt: t1, watchedDate: nil))
            #expect(try await db.coordinationState().revision == revBeforeUndoAbort)
            _ = try await db.writeConditional { db in
                try db.execute(sql: "DROP TRIGGER test_abort_completion_delete")
                return ((), false)
            }

            // Abandon series -> abandonedObs & seriesObs emit .abandoned cleanly (never saw rolled-back undo).
            clock.set(t2)
            #expect(try await store.abandonSeries(reference: seriesRef) == true)
            #expect(try await abandonedObs?.next() == .some(true))
            let abandonedSeries = try #require(try await seriesObs?.next() ?? nil)
            #expect(abandonedSeries.evaluation.trackingStatus == .abandoned)

            // Resume -> derives back to .watched.
            #expect(try await store.resumeSeries(reference: seriesRef) == true)
            #expect(try await abandonedObs?.next() == .some(false))
            let resumedSeries = try #require(try await seriesObs?.next() ?? nil)
            #expect(resumedSeries.evaluation.trackingStatus == .watched)

            // Explicitly release iterators before db.close() (IA-10).
            epObs = nil
            seasonObs = nil
            seriesObs = nil
            completionObs = nil
            abandonedObs = nil
        }
    }

    // MARK: - Canonical Backup Export/Restore Round-Trip & D-02 Option A Retention

    @Test func canonicalBackupExportRestoreRoundTripOfM22PersonalFactsAndRetainedMedia() async throws {
        try await withDatabaseLocation { originURL in
            try await withDatabaseLocation { restoredURL in
                let originDB = try AppDatabase.makeDatabase(at: originURL)
                defer { try? originDB.close() }
                let restoredDB = try AppDatabase.makeDatabase(at: restoredURL)
                defer { try? restoredDB.close() }

                let ny = try #require(TimeZone(identifier: "America/New_York"))
                let t1 = try instant("2026-03-07T07:30:15.123456789Z") // 02:30:15 EST
                let t2 = try instant("2026-06-10T14:00:00.987654321Z")
                let tExport = try instant("2026-06-15T12:00:00Z")
                let clock = MutableClock(t1)
                let store = PersonalTrackingStore(database: originDB, clock: clock.now, timeZone: { ny })

                // Series 1: In library, S0 special watched, S1 complete + date-edited across spring DST gap,
                //           S2 explicit known-empty -> completed with manual completion date!
                let series1 = try mediaRef(.tvSeries, "3001")
                let s1_0 = try seasonRef("30010")
                let s1_1 = try seasonRef("30011")
                let s1_2 = try seasonRef("30012")
                let ep1_0_1 = try episodeRef("300101")
                let ep1_1_1 = try episodeRef("300111")
                let ep1_1_2 = try episodeRef("300112")

                // Series 2: Completed-but-abandoned in library.
                let series2 = try mediaRef(.tvSeries, "3002")
                let s2_1 = try seasonRef("30021")
                let ep2_1_1 = try episodeRef("300211")

                // Series 3: Out-of-library partial series with episode progress + rating + favorite.
                let series3 = try mediaRef(.tvSeries, "3003")
                let s3_1 = try seasonRef("30031")
                let ep3_1_1 = try episodeRef("300311")

                try await originDB.write { db in
                    _ = try PortableStore.insertMedia(db, metadata: try makeMeta(
                        [series1],
                        title: "M2.2 Completed Series",
                        releaseDate: try civilDate(2025, 1, 1)
                    ))
                    _ = try insertSeason(db, ref: s1_0, series: series1, number: 0, declaredCount: 1)
                    _ = try insertSeason(db, ref: s1_1, series: series1, number: 1, declaredCount: 2)
                    _ = try insertSeason(db, ref: s1_2, series: series1, number: 2, declaredCount: 0, isKnownEmpty: true)
                    _ = try insertEpisode(db, ref: ep1_0_1, season: s1_0, number: 1, title: "Special", airDate: try civilDate(2025, 1, 1))
                    _ = try insertEpisode(db, ref: ep1_1_1, season: s1_1, number: 1, title: "Ep 1", airDate: try civilDate(2026, 3, 1))
                    _ = try insertEpisode(db, ref: ep1_1_2, season: s1_1, number: 2, title: "Ep 2", airDate: try civilDate(2026, 3, 8))

                    _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(series2, title: "M2.2 Abandoned Completed Series"))
                    _ = try insertSeason(db, ref: s2_1, series: series2, number: 1, declaredCount: 1)
                    _ = try insertEpisode(db, ref: ep2_1_1, season: s2_1, number: 1, title: "Only Ep", airDate: try civilDate(2026, 1, 1))

                    _ = try PortableStore.insertMedia(db, metadata: try simpleMeta(series3, title: "M2.2 Out-Of-Library Series"))
                    _ = try insertSeason(db, ref: s3_1, series: series3, number: 1, declaredCount: 3)
                    _ = try insertEpisode(db, ref: ep3_1_1, season: s3_1, number: 1, title: "Part 1", airDate: try civilDate(2026, 2, 1))
                }

                // Drive all M2.2 operations through PersonalTrackingStore.
                _ = try await store.addToLibrary(reference: series1)
                _ = try await store.markEpisodeWatched(reference: ep1_0_1)
                _ = try await store.markEpisodeWatched(reference: ep1_1_1)
                clock.set(t2)
                _ = try await store.markEpisodeWatched(reference: ep1_1_2)
                // Edit ep1_1_1 onto 2026-03-08 (America/New_York spring DST gap: 02:30:15 -> 03:30:15 EDT = 07:30:15Z).
                let editedEp1 = try await store.editEpisodeWatchedDate(
                    for: ep1_1_1,
                    expectedWatchedAt: t1,
                    to: try civilDate(2026, 3, 8)
                )
                #expect(editedEp1 == EpisodeViewing(watchedAt: try instant("2026-03-08T07:30:15.123456789Z")))
                _ = try await store.setSeriesCompletionDate(.custom(try civilDate(2026, 6, 1)), for: series1)

                _ = try await store.addToLibrary(reference: series2)
                _ = try await store.markSeasonWatched(reference: s2_1)
                _ = try await store.abandonSeries(reference: series2)

                _ = try await store.addFavorite(reference: series3)
                _ = try await store.setRating(8, for: series3)
                _ = try await store.markEpisodeWatched(reference: ep3_1_1)

                // Export canonical v4 from originDB.
                let originExporter = BackupExportService(database: originDB, clock: { tExport })
                let originExport = try await originExporter.testExport()
                #expect(originExport.counts.media == 3)
                #expect(originExport.counts.seasons == 4)
                #expect(originExport.counts.episodes == 5)
                #expect(originExport.counts.library == 2)
                #expect(originExport.counts.seriesProgress == 2)
                #expect(originExport.counts.abandonedSeries == 1)
                #expect(originExport.counts.episodeProgress == 5)

                // Restore into fresh restoredDB via BackupRestoreService and re-export.
                let exportFileURL = originURL.deletingLastPathComponent().appendingPathComponent("m22-roundtrip.json")
                _ = try await originExporter.exportV4(to: exportFileURL)
                let restoreService = BackupRestoreService(
                    database: restoredDB
                )
                let plan = try await restoreService.prepareImport(from: exportFileURL)
                let outcome = try await restoreService.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)

                let restoredExporter = BackupExportService(database: restoredDB, clock: { tExport })
                let restoredExport = try await restoredExporter.testExport()
                #expect(restoredExport.data == originExport.data)
                #expect(SHA256.hash(data: restoredExport.data) == SHA256.hash(data: originExport.data))

                // Verify every fact and derived status on restoredDB.
                // Note: At t1 (2026-03-07 NY), ep1_1_2 (2026-03-08) was still future, so marking ep1_1_1 completed series1 at t1;
                // marking ep1_1_2 later at t2 (2026-06-10) preserved the existing completedAt = t1!
                let restoredStore = PersonalTrackingStore(database: restoredDB, clock: { tExport }, timeZone: { ny })
                #expect(try await restoredStore.episodeViewing(for: ep1_1_1) == editedEp1)
                let restoredS1 = try #require(try await restoredStore.seriesProgress(for: series1))
                #expect(restoredS1.evaluation.trackingStatus == .watching)
                #expect(!restoredS1.evaluation.isDerivedComplete)
                #expect(!restoredS1.evaluation.hasSufficientCoverage)
                #expect(restoredS1.evaluation.historicalCompletion == SeriesCompletion(
                    completedAt: t1,
                    watchedDate: try civilDate(2026, 6, 1)
                ))

                let restoredS2 = try #require(try await restoredStore.seriesProgress(for: series2))
                #expect(restoredS2.evaluation.trackingStatus == .abandoned)
                #expect(!restoredS2.evaluation.isDerivedComplete)
                #expect(restoredS2.evaluation.historicalCompletion == SeriesCompletion(completedAt: t2, watchedDate: nil))

                let restoredS3 = try #require(try await restoredStore.seriesProgress(for: series3))
                #expect(restoredS3.evaluation.trackingStatus == nil)
                #expect(restoredS3.evaluation.hasSufficientCoverage == false)
                #expect(restoredS3.evaluation.watchedRegularEpisodeCount == 1)

                // Emit artifacts for host-side compare.py verification when requested.
                if let exportDir = ProcessInfo.processInfo.environment["BINGEE_M22_COMPARE_EXPORT_DIR"] {
                    let dirURL = URL(fileURLWithPath: exportDir, isDirectory: true)
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    try originExport.data.write(to: dirURL.appendingPathComponent("m22-origin-v4.json"))
                    try restoredExport.data.write(to: dirURL.appendingPathComponent("m22-restored-v4.json"))
                }

                // Dynamic D-02 Option A check: retained metadata-only series becomes dynamically exportable
                // when an episode is marked watched, and blocked again when unmarked, preserving retained_media!
                let retainedSeries = try mediaRef(.tvSeries, "3099")
                let retainedSeason = try seasonRef("30991")
                let retainedEp = try episodeRef("309911")
                let metadataOnlyRetention = try #require(PortableStore.ImportRetention(
                    sourceVersion: .v2,
                    reasons: [.metadataOnly]
                ))
                try await restoredDB.write { db in
                    _ = try PortableStore.insertMedia(
                        db,
                        metadata: try simpleMeta(retainedSeries, title: "Retained Metadata-Only Series"),
                        retention: metadataOnlyRetention
                    )
                    _ = try insertSeason(db, ref: retainedSeason, series: retainedSeries, number: 1, declaredCount: 1)
                    _ = try insertEpisode(db, ref: retainedEp, season: retainedSeason, number: 1, title: "E1", airDate: try civilDate(2026, 1, 1))
                }
                #expect(try await restoredExporter.testExport().counts.media == originExport.counts.media)
                let markRetained = try await restoredStore.markEpisodeWatched(reference: retainedEp)
                let retainedToken = try #require(markRetained.undoToken)
                #expect(try await restoredExporter.testExport().counts.media == originExport.counts.media + 1)
                #expect(try await restoredStore.undoEpisodeMark(retainedToken) == .undone(episode: retainedEp, removedWatchedAt: tExport))
                #expect(try await restoredExporter.testExport().counts.media == originExport.counts.media)
                let retentionIntact = try await restoredDB.read { db -> Bool in
                    guard let id = try PortableStore.resolveMedia(db, reference: retainedSeries) else { return false }
                    return try PortableStore.retainedMedia(db).contains { $0.id == id && $0.reason == .metadataOnly }
                }
                #expect(retentionIntact)
            }
        }
    }

    // MARK: - Helpers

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

    private func simpleMeta(_ ref: MediaReference, title: String) throws -> MediaItem.PortableMetadata {
        try makeMeta([ref], title: title)
    }

    private func makeMeta(
        _ refs: [MediaReference],
        title: String,
        releaseDate: CivilDate? = nil
    ) throws -> MediaItem.PortableMetadata {
        let aliases = try #require(MediaAliases(refs))
        return try #require(MediaItem.PortableMetadata(
            aliases: aliases,
            title: ExactText(title),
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

    @Test func forwardMarksAndUndoPreserveHistoricalSeriesCompletionWithManualDate() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }

            let tComplete = try instant("2026-03-10T10:00:00.123456789Z")
            let tForward = try instant("2026-06-15T12:00:00.000000001Z")
            let manualDate = try civilDate(2026, 3, 9)
            let clock = MutableClock(tComplete)
            let store = PersonalTrackingStore(database: db, clock: clock.now, timeZone: { .gmt })

            let series = try mediaRef(.tvSeries, "8801")
            let s1 = try seasonRef("88011")
            let s2 = try seasonRef("88012")
            let s3 = try seasonRef("88013")
            let s1e1 = try episodeRef("880111")
            let s2e1 = try episodeRef("880121")
            let s2e2 = try episodeRef("880122")
            let s3e1 = try episodeRef("880131")

            let meta = try makeMeta([series], title: "Historical Series", releaseDate: try civilDate(2025, 1, 1))
            _ = try await store.addToLibrary(metadata: meta)
            try await db.write { db in
                _ = try insertSeason(db, ref: s1, series: series, number: 1, declaredCount: 1)
                _ = try insertEpisode(db, ref: s1e1, season: s1, number: 1, title: "S1E1", airDate: try civilDate(2025, 2, 1))
            }

            _ = try await store.markEpisodeWatched(reference: s1e1)
            let historical = try await store.setSeriesCompletionDate(.custom(manualDate), for: series)
            #expect(historical == SeriesCompletion(completedAt: tComplete, watchedDate: manualDate))

            // New episodes arrive (S2 with 2 episodes, S3 with 1 episode) -> series is no longer derived complete.
            clock.set(tForward)
            try await db.write { db in
                _ = try insertSeason(db, ref: s2, series: series, number: 2, declaredCount: 2)
                _ = try insertEpisode(db, ref: s2e1, season: s2, number: 1, title: "S2E1", airDate: try civilDate(2026, 6, 1))
                _ = try insertEpisode(db, ref: s2e2, season: s2, number: 2, title: "S2E2", airDate: try civilDate(2026, 6, 8))
                _ = try insertSeason(db, ref: s3, series: series, number: 3, declaredCount: 1)
                _ = try insertEpisode(db, ref: s3e1, season: s3, number: 1, title: "S3E1", airDate: try civilDate(2026, 6, 14))
            }

            // 1. Forward single episode mark while series remains incomplete preserves historical completion + manual date.
            let markS2E1 = try await store.markEpisodeWatched(reference: s2e1)
            let undoS2E1 = try #require(markS2E1.undoToken)
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 2. Undo of that forward mark restores historical completion + manual date.
            guard case .undone = try await store.undoEpisodeMark(undoS2E1) else {
                Issue.record("Expected undo of S2E1 to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 3. Continue Watching markNextEpisodeWatched while incomplete + Undo preserve historical completion.
            let cwEntry = try #require(try await store.continueWatchingSnapshot().entries.first { $0.seriesReference == series })
            #expect(cwEntry.nextEpisode.reference == s2e1)
            guard case .marked(let cwMark) = try await store.markNextEpisodeWatched(for: cwEntry) else {
                Issue.record("Expected Continue Watching mark to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)
            guard case .undone = try await store.undoEpisodeMark(try #require(cwMark.undoToken)) else {
                Issue.record("Expected Continue Watching undo to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 4. Bulk forward marks (markPreviousEpisodesWatched & markSeasonWatched) while incomplete preserve historical completion.
            let prev = try await store.markPreviousEpisodesWatched(before: s2e2)
            #expect(prev.markedEpisodes == [s2e1])
            #expect(prev.seriesCompletion == historical)
            #expect(try await store.seriesCompletion(for: series) == historical)

            let seasonBulk = try await store.markSeasonWatched(reference: s2)
            #expect(seasonBulk.markedEpisodes == [s2e2])
            #expect(seasonBulk.seriesCompletion == historical)
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 5. Completing the final new episode (S3E1) keeps historical completion, and Undo STILL preserves it!
            let cwFinal = try #require(try await store.continueWatchingSnapshot().entries.first { $0.seriesReference == series })
            #expect(cwFinal.nextEpisode.reference == s3e1)
            guard case .marked(let finalMark) = try await store.markNextEpisodeWatched(for: cwFinal) else {
                Issue.record("Expected final episode mark to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)
            guard case .undone = try await store.undoEpisodeMark(try #require(finalMark.undoToken)) else {
                Issue.record("Expected undo of final episode mark to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 6. Offline v4-like season without declared_count (insufficient coverage): forward mark + undo preserve historical completion.
            try await db.write { db in
                try db.execute(sql: "UPDATE seasons SET declared_count = NULL")
            }
            let offlineMark = try await store.markEpisodeWatched(reference: s3e1)
            #expect(try await store.seriesCompletion(for: series) == historical)
            guard case .undone = try await store.undoEpisodeMark(try #require(offlineMark.undoToken)) else {
                Issue.record("Expected offline undo to succeed")
                return
            }
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 7. Unmarking episodes watched after completion preserves it, one at a time or by season (D-07).
            #expect(try await store.markEpisodeUnwatched(reference: s2e2) == true)
            #expect(try await store.seriesCompletion(for: series) == historical)
            #expect(try await store.markSeasonUnwatched(reference: s2) == 1)
            #expect(try await store.seriesCompletion(for: series) == historical)

            // 8. Reversing an episode that was part of the completion still clears it per DOMAIN-PROGRESS-002.
            #expect(try await store.markEpisodeUnwatched(reference: s1e1) == true)
            #expect(try await store.seriesCompletion(for: series) == nil)
        }
    }

    private func civilDate(_ year: Int32, _ month: Int32, _ day: Int32) throws -> CivilDate {
        try #require(CivilDate(year: year, month: month, day: day))
    }

    private func instant(_ iso: String) throws -> PortableInstant {
        try #require(PortableInstant(iso8601: iso))
    }
}
