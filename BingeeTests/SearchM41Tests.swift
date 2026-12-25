import Foundation
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct SearchM41Tests {
    private static let syntheticTokenA = "syntheticA.payloadA.sigA"
    private static let syntheticTokenB = "syntheticB.payloadB.sigB"

    final class InMemoryCredentialRepository: CredentialRepository, @unchecked Sendable {
        private struct State {
            var token: String?
            var revision: UInt64 = 0
            var observers: [UUID: AsyncStream<UInt64>.Continuation] = [:]
        }

        private let state: OSAllocatedUnfairLock<State>

        init(token: String?) {
            self.state = OSAllocatedUnfairLock(initialState: State(token: token))
        }

        var credentialRevision: UInt64 {
            state.withLock { $0.revision }
        }

        func hasStoredToken() -> Bool {
            state.withLock { $0.token != nil }
        }

        func readToken() throws -> String? {
            state.withLock { $0.token }
        }

        func readCredentialSnapshot() throws -> CredentialSnapshot {
            state.withLock { CredentialSnapshot(token: $0.token, revision: $0.revision) }
        }

        func observeCredentialChanges() -> AsyncStream<UInt64> {
            let id = UUID()
            return AsyncStream { continuation in
                let rev = state.withLock { s -> UInt64 in
                    s.observers[id] = continuation
                    return s.revision
                }
                continuation.yield(rev)
                continuation.onTermination = { _ in
                    self.state.withLock { _ = $0.observers.removeValue(forKey: id) }
                }
            }
        }

        func saveValidatedToken(_ rawToken: String) async throws {
            let sanitized = try KeychainTokenStore.sanitizeAndValidateFormat(rawToken)
            let (rev, continuations) = state.withLock { s -> (UInt64, [AsyncStream<UInt64>.Continuation]) in
                s.token = sanitized
                s.revision &+= 1
                return (s.revision, Array(s.observers.values))
            }
            for c in continuations { c.yield(rev) }
        }

        func revalidate() async throws {
            guard hasStoredToken() else { throw BingeeError.unauthorizedToken }
        }

        func clearToken() throws {
            let (rev, continuations) = state.withLock { s -> (UInt64, [AsyncStream<UInt64>.Continuation]) in
                s.token = nil
                s.revision &+= 1
                return (s.revision, Array(s.observers.values))
            }
            for c in continuations { c.yield(rev) }
        }
    }

    private struct RecordedSearchCall: Equatable, Sendable {
        let query: String
        let kind: MediaKind
        let language: PortablePreferences.Language
        let page: Int
        let credentialRevision: UInt64
    }

    private final class MockSearchService: TMDBSearchProviding, @unchecked Sendable {
        typealias Responder = @Sendable (RecordedSearchCall) async throws -> TMDBPagedResults
        private let callsLock = OSAllocatedUnfairLock<[RecordedSearchCall]>(initialState: [])
        private let responder: Responder

        init(_ responder: @escaping Responder) {
            self.responder = responder
        }

        var calls: [RecordedSearchCall] {
            callsLock.withLock { $0 }
        }

        func search(
            query: String,
            kind: MediaKind,
            language: PortablePreferences.Language,
            page: Int,
            expectedCredentialRevision: UInt64
        ) async throws -> TMDBPagedResults {
            let call = RecordedSearchCall(
                query: query,
                kind: kind,
                language: language,
                page: page,
                credentialRevision: expectedCredentialRevision
            )
            callsLock.withLock { $0.append(call) }
            return try await responder(call)
        }
    }

    private static func makeItem(
        kind: MediaKind,
        id: String,
        title: String,
        originalTitle: String? = nil,
        releaseDate: CivilDate? = nil
    ) -> TMDBSearchResultItem {
        let ref = MediaReference(kind: kind, identifier: ExternalIdentifier(provider: .tmdb, literal: id)!)
        let metadata = MediaItem.PortableMetadata(
            aliases: MediaAliases([ref])!,
            title: ExactText(title),
            originalTitle: originalTitle.map(ExactText.init),
            overview: ExactText("Overview for \(title)"),
            posterURL: ExactText("https://image.tmdb.org/t/p/w500/poster_\(id).jpg"),
            releaseDate: releaseDate
        )!
        return TMDBSearchResultItem(
            reference: ref,
            metadata: metadata,
            backdropURL: nil,
            originalLanguage: "en",
            genreIDs: []
        )
    }

    @Test @MainActor func searchDebouncesRapidTypingAndTrimsQueries() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)
        let service = MockSearchService { call in
            TMDBPagedResults(
                page: call.page,
                totalPages: 1,
                totalResults: 1,
                results: [Self.makeItem(kind: call.kind, id: "438631", title: "Dune")]
            )
        }

        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .milliseconds(80)
        )
        #expect(controller.phase == .idle)

        controller.query = "d"
        controller.query = "du"
        controller.query = "dun"
        controller.query = "  dune  "
        await controller.awaitActiveTasks()

        #expect(service.calls.count == 1)
        #expect(service.calls[0].query == "dune")
        #expect(controller.phase == .results)
        #expect(controller.results.count == 1)

        // Adding only surrounding whitespace keeps trimmed query identical and fires no duplicate call.
        controller.query = "   dune   "
        await controller.awaitActiveTasks()
        #expect(service.calls.count == 1)

        // Clearing query returns cleanly to .idle.
        controller.query = "   "
        #expect(controller.phase == .idle)
        #expect(controller.results.isEmpty)
    }

    @Test @MainActor func switchesMediaTypePaginationBoundariesDeduplicationAndFailedPageRetry() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)
        let page2Failures = OSAllocatedUnfairLock<Int>(initialState: 0)

        let service = MockSearchService { call in
            if call.kind == .tvSeries {
                return TMDBPagedResults(
                    page: 1,
                    totalPages: 1,
                    totalResults: 1,
                    results: [Self.makeItem(kind: .tvSeries, id: "1399", title: "Northbound Series")]
                )
            }
            switch call.page {
            case 1:
                return TMDBPagedResults(
                    page: 1,
                    totalPages: 900, // exceeds TMDB 500 cap -> clamped to 500
                    totalResults: 18000,
                    results: [
                        Self.makeItem(kind: .movie, id: "101", title: "First"),
                        Self.makeItem(kind: .movie, id: "102", title: "Second")
                    ]
                )
            case 2:
                let attempt = page2Failures.withLock { value -> Int in
                    value += 1
                    return value
                }
                if attempt == 1 {
                    throw BingeeError.remoteServiceFailure
                }
                return TMDBPagedResults(
                    page: 2,
                    totalPages: 900,
                    totalResults: 18000,
                    results: [
                        Self.makeItem(kind: .movie, id: "102", title: "Second Duplicate"),
                        Self.makeItem(kind: .movie, id: "103", title: "Third")
                    ]
                )
            default:
                return TMDBPagedResults(page: call.page, totalPages: 500, totalResults: 18000, results: [])
            }
        }

        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .zero
        )

        controller.query = "test"
        await controller.awaitActiveTasks()

        #expect(controller.phase == .results)
        #expect(controller.effectiveTotalPages == 500)
        #expect(controller.hasMorePages)
        #expect(controller.results.map(\.reference.identifier.canonical.string) == ["101", "102"])

        // Page 2 fails -> Page 1 results stay intact and pagination reports failure.
        controller.loadNextPage()
        await controller.awaitActiveTasks()
        #expect(controller.phase == .results)
        #expect(controller.results.map(\.reference.identifier.canonical.string) == ["101", "102"])
        #expect(controller.paginationState == .failed(page: 2, error: .remoteServiceFailure))
        #expect(controller.loadedPage == 1)

        // Retry page 2 -> deduplicates "102" and appends "103" in provider order.
        controller.retryFailedPage()
        await controller.awaitActiveTasks()
        #expect(controller.paginationState == .idle)
        #expect(controller.loadedPage == 2)
        #expect(controller.results.map(\.reference.identifier.canonical.string) == ["101", "102", "103"])

        // Switch media type to TV Series -> resets pagination and loads series results.
        controller.selectedKind = .tvSeries
        await controller.awaitActiveTasks()
        #expect(controller.loadedPage == 1)
        #expect(controller.effectiveTotalPages == 1)
        #expect(!controller.hasMorePages)
        #expect(controller.results.count == 1)
        #expect(controller.results[0].kind == .tvSeries)
        #expect(controller.results[0].reference.identifier.canonical.string == "1399")
    }

    @Test @MainActor func enforcesPage500UpperBound() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)

        let page500 = TMDBPagedResults(
            page: 500,
            totalPages: 750,
            totalResults: 15000,
            results: [Self.makeItem(kind: .movie, id: "5000", title: "Boundary Movie")]
        )
        #expect(page500.effectiveTotalPages == 500)
        #expect(!page500.hasNextPage)

        let requestedPages = OSAllocatedUnfairLock(initialState: [Int]())
        let service = MockSearchService { request in
            requestedPages.withLock { $0.append(request.page) }
            return TMDBPagedResults(
                page: request.page,
                totalPages: 750,
                totalResults: 15000,
                results: [Self.makeItem(kind: .movie, id: "\(request.page)", title: "Boundary \(request.page)")]
            )
        }
        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .zero
        )
        controller.query = "boundary"
        await controller.awaitActiveTasks()
        #expect(controller.effectiveTotalPages == TMDBPaginationLimits.maxPage)
        #expect(controller.hasMorePages)

        for _ in 2...TMDBPaginationLimits.maxPage {
            controller.loadNextPage()
            await controller.awaitActiveTasks()
        }
        #expect(controller.loadedPage == TMDBPaginationLimits.maxPage)
        #expect(!controller.hasMorePages)

        controller.loadNextPage()
        await controller.awaitActiveTasks()
        let pages = requestedPages.withLock { $0 }
        #expect(pages.count == TMDBPaginationLimits.maxPage)
        #expect(pages.last == TMDBPaginationLimits.maxPage)
    }

    @Test @MainActor func rejectsStaleDelayedResponsesAndNeverSurfacesCancellationAsError() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)

        let queryAStarted = AsyncStream<Void>.makeStream()
        let releaseQueryA = AsyncStream<Void>.makeStream()

        let service = MockSearchService { call in
            if call.query == "alpha" {
                queryAStarted.continuation.yield()
                queryAStarted.continuation.finish()
                // Intentionally ignore cancellation briefly to simulate a late-arriving response!
                for await _ in releaseQueryA.stream { break }
                return TMDBPagedResults(
                    page: 1,
                    totalPages: 1,
                    totalResults: 1,
                    results: [Self.makeItem(kind: .movie, id: "1", title: "Stale Alpha")]
                )
            }
            return TMDBPagedResults(
                page: 1,
                totalPages: 1,
                totalResults: 1,
                results: [Self.makeItem(kind: .movie, id: "2", title: "Fresh Beta")]
            )
        }

        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .zero
        )

        controller.query = "alpha"
        for await _ in queryAStarted.stream { break }

        // User changes query while "alpha" is still in flight.
        controller.query = "beta"
        await controller.awaitActiveTasks()
        #expect(controller.phase == .results)
        #expect(controller.results.map(\.title.string) == ["Fresh Beta"])

        // Now release delayed "alpha" response -> MUST NOT overwrite "Fresh Beta" or surface an error!
        releaseQueryA.continuation.yield()
        releaseQueryA.continuation.finish()
        try await Task.sleep(for: .milliseconds(30))

        #expect(controller.phase == .results)
        #expect(controller.results.map(\.title.string) == ["Fresh Beta"])
    }

    @Test @MainActor func invalidatesInFlightRequestsOnCredentialRemovalReplacementAndLanguageChange() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)

        let firstStarted = AsyncStream<Void>.makeStream()
        let releaseFirst = AsyncStream<Void>.makeStream()
        let firstCallSeen = OSAllocatedUnfairLock<Bool>(initialState: false)

        let service = MockSearchService { call in
            let isFirst = firstCallSeen.withLock { seen -> Bool in
                if !seen {
                    seen = true
                    return true
                }
                return false
            }
            if isFirst {
                firstStarted.continuation.yield()
                firstStarted.continuation.finish()
                for await _ in releaseFirst.stream { break }
                return TMDBPagedResults(
                    page: 1,
                    totalPages: 1,
                    totalResults: 1,
                    results: [Self.makeItem(kind: .movie, id: "10", title: "Stale EN TokenA")]
                )
            }
            let title = call.language == .italian ? "Titolo Italiano" : "Fresh TokenB"
            return TMDBPagedResults(
                page: 1,
                totalPages: 1,
                totalResults: 1,
                results: [Self.makeItem(kind: .movie, id: "20", title: title)]
            )
        }

        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .zero
        )
        controller.startObserving()
        defer { controller.stopObserving() }

        controller.query = "voyage"
        for await _ in firstStarted.stream { break }

        // 1. Replace credential while first request is in flight -> triggers fresh search under revision 1.
        try await creds.saveValidatedToken(Self.syntheticTokenB)
        releaseFirst.continuation.yield()
        releaseFirst.continuation.finish()

        try await Task.sleep(for: .milliseconds(50))
        await controller.awaitActiveTasks()

        #expect(controller.phase == .results)
        #expect(controller.results.map(\.title.string) == ["Fresh TokenB"])

        // 2. Switch portable language in SQLite to Italian -> controller observes & refetches in it-IT.
        _ = try await store.setLanguage(.italian)
        try await Task.sleep(for: .milliseconds(80))
        await controller.awaitActiveTasks()

        #expect(controller.activeLanguage == .italian)
        #expect(controller.phase == .results)
        #expect(controller.results.map(\.title.string) == ["Titolo Italiano"])

        // 3. Remove credential -> immediately invalidates results and transitions to .credentialRequired.
        try creds.clearToken()
        try await Task.sleep(for: .milliseconds(50))
        await controller.awaitActiveTasks()

        #expect(!controller.hasCredentials)
        #expect(controller.phase == .credentialRequired)
        #expect(controller.results.isEmpty)
    }

    @Test @MainActor func atomicMembershipCollisionIsolationAndPersonalFactPreservation() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }

        let initialInstant = try #require(PortableInstant(iso8601: "2026-06-01T10:00:00Z"))
        let laterInstant = try #require(PortableInstant(iso8601: "2026-06-05T15:30:00Z"))
        let currentNow = OSAllocatedUnfairLock<PortableInstant>(initialState: initialInstant)

        let store = PersonalTrackingStore(
            database: db,
            clock: { currentNow.withLock { $0 } },
            timeZone: { TimeZone(secondsFromGMT: 0)! }
        )
        let creds = InMemoryCredentialRepository(token: Self.syntheticTokenA)

        // Pre-seed a series with ID 1399 having imported retention (positiveSeriesRuntime), rating 9, and favorite!
        let seriesRef = MediaReference(kind: .tvSeries, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: "1399")))
        let seriesAliases = try #require(MediaAliases([seriesRef]))
        let importedSeriesMeta = try #require(
            MediaItem.PortableMetadata(
                aliases: seriesAliases,
                title: ExactText("Imported Series 1399"),
                runtime: RuntimeMinutes(52)
            )
        )
        let retention = try #require(
            PortableStore.ImportRetention(sourceVersion: .v3, reasons: [.positiveSeriesRuntime])
        )
        let seriesLocalID = try await db.write { db in
            try PortableStore.insertMedia(db, metadata: importedSeriesMeta, retention: retention)
        }
        _ = try await store.addFavorite(reference: seriesRef)
        _ = try await store.setRating(9, for: seriesRef)

        let movieItem1399 = Self.makeItem(
            kind: .movie,
            id: "1399",
            title: "Movie 1399",
            releaseDate: CivilDate(year: 2025, month: 11, day: 14)
        )
        let seriesItem1399 = Self.makeItem(
            kind: .tvSeries,
            id: "1399",
            title: "Series 1399 Updated"
        )

        let service = MockSearchService { call in
            let item = call.kind == .movie ? movieItem1399 : seriesItem1399
            return TMDBPagedResults(page: 1, totalPages: 1, totalResults: 1, results: [item])
        }

        let controller = SearchController(
            searchService: service,
            trackingStore: store,
            credentialRepository: creds,
            debounceDuration: .zero
        )
        controller.startObserving()
        defer { controller.stopObserving() }

        // Add Movie 1399 -> TV Series 1399 MUST remain unaffected (qualified identity collision isolation).
        await controller.toggleLibraryMembership(for: movieItem1399, displayed: try await store.membershipState())
        #expect(controller.isInLibrary(movieItem1399.reference))
        #expect(!controller.isInLibrary(seriesItem1399.reference))

        let movieMembership1 = try #require(try await store.membership(for: movieItem1399.reference))
        #expect(movieMembership1.addedAt == initialInstant)

        // Advance clock and repeat add via store -> original addedAt MUST be preserved!
        currentNow.withLock { $0 = laterInstant }
        let repeated = try await store.addToLibrary(metadata: movieItem1399.metadata)
        #expect(repeated.membership.addedAt == initialInstant)

        // Add TV Series 1399 from Search -> must preserve rating 9, favorite, local ID, imported retention, and series runtime!
        await controller.toggleLibraryMembership(for: seriesItem1399, displayed: try #require(controller.membership))
        #expect(controller.isInLibrary(seriesItem1399.reference))
        #expect(controller.isInLibrary(movieItem1399.reference))

        let seriesDetails = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(seriesDetails.localID == seriesLocalID)
        #expect(seriesDetails.metadata.title == ExactText("Series 1399 Updated"))
        #expect(seriesDetails.metadata.runtime == RuntimeMinutes(52)) // imported positiveSeriesRuntime preserved!
        #expect(seriesDetails.facts.rating?.value == 9)
        #expect(seriesDetails.facts.favorite != nil)
        #expect(seriesDetails.facts.membership?.addedAt == laterInstant)
        let retainedRows = try await db.read { try PortableStore.retainedMedia($0) }
        #expect(retainedRows.contains { $0.id == seriesLocalID && $0.reason == .positiveSeriesRuntime })

        // Remove TV Series 1399 from library via Search -> preserves rating, favorite, metadata, and Movie 1399 membership!
        await controller.toggleLibraryMembership(for: seriesItem1399, displayed: try #require(controller.membership))
        #expect(!controller.isInLibrary(seriesItem1399.reference))
        #expect(controller.isInLibrary(movieItem1399.reference))

        let afterRemoval = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(afterRemoval.facts.membership == nil)
        #expect(afterRemoval.facts.rating?.value == 9)
        #expect(afterRemoval.facts.favorite != nil)
        #expect(afterRemoval.metadata.runtime == RuntimeMinutes(52))

        let staleAdd = try #require(controller.membership)
        let newer = Self.makeItem(kind: .tvSeries, id: "1399", title: "Newer metadata")
        _ = try await store.addFavorite(metadata: newer.metadata)
        await controller.toggleLibraryMembership(for: seriesItem1399, displayed: staleAdd)
        #expect(!controller.isInLibrary(seriesRef))
        let preserved = try #require(try await store.mediaDetailsSnapshot(for: seriesRef))
        #expect(preserved.metadata.title == newer.title)
        #expect(preserved.facts.membership == nil)
        let staleRemove = try #require(controller.membership)
        try await db.replace { _ in }
        await controller.toggleLibraryMembership(for: movieItem1399, displayed: staleRemove)
        #expect(controller.isInLibrary(movieItem1399.reference))
        #expect(try await store.membership(for: movieItem1399.reference) == movieMembership1)
    }
}
