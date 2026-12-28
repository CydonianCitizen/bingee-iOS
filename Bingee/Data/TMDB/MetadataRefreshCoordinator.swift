import Foundation
import GRDB
import os

actor MetadataRefreshCoordinator {
    private struct Key: Hashable {
        let reference: MediaReference
        let season: SeasonNumber?
        let language: PortablePreferences.Language
        let credentials: UInt64
        let generation: Int64
        let revision: Int64
    }

    private typealias Waiter = CheckedContinuation<Void, Error>
    private typealias Consumers = OSAllocatedUnfairLock<[UUID: OSAllocatedUnfairLock<Bool>]>
    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        let consumers: Consumers
        let backgroundWaiter: UUID?
        let calendarWaiter: UUID?
        var waiters: [UUID: Waiter]
        var draining: Waiter?
    }

    private var flights: [Key: Flight] = [:]
    var calendarBusy = false
    /// Shared turn-taking for calendar requests. See `calendarTurn()`.
    var nextCalendarRequest = ContinuousClock.now
    var calendarPausedUntil = ContinuousClock.now
    let store: PersonalTrackingStore
    private let client: TMDBClient
    nonisolated let credentials: any CredentialRepository

    init(store: PersonalTrackingStore, client: TMDBClient, credentials: any CredentialRepository) {
        self.store = store
        self.client = client
        self.credentials = credentials
    }

    var consumerCount: Int { flights.values.reduce(0) { $0 + $1.waiters.count } }

    // Another commit, such as a sibling season or a watched mark, can overtake a response in flight.
    // The stale response is never applied: Details fetches again under a new fence.
    func refresh(_ reference: MediaReference, season: SeasonNumber? = nil, force: Bool = false, calendar: CalendarRun? = nil) async throws {
        for _ in 0..<(calendar == nil ? 3 : 0) {
            do {
                return try await refreshOnce(reference, season: season, force: force, calendar: nil)
            } catch PersistenceError.staleRevision {
                try Task.checkCancellation()
            }
        }
        try await refreshOnce(reference, season: season, force: force, calendar: calendar)
    }

    // Force bypasses the age check only. Identical fenced requests share one fetch and commit.
    private func refreshOnce(_ reference: MediaReference, season: SeasonNumber?, force: Bool, calendar: CalendarRun?) async throws {
        try Task.checkCancellation()
        let fence = try await store.database.captureFence(checkLanguage: true, checkRevision: true)
        guard let language = fence.language, let revision = fence.revision else { throw PersistenceError.invalidRecord }
        if !force, try await store.metadataStamp(for: reference, season: season)?.isFresh(
            at: store.clock(), language: language) == true { return }
        let snapshot = try credentials.readCredentialSnapshot()
        try calendar?.check(fence, credentialRevision: snapshot.revision)
        guard let token = snapshot.token else { throw BingeeError.missingCredentials }
        let isBackground = calendar?.background == true
        let (canonical, owner) = try await store.database.read { db in
            let owner = try PortableStore.resolveMedia(db, reference: reference)
            if isBackground { try CalendarRun.requireMember(db, owner) }
            guard let owner else { return (reference, owner) }
            guard let primary = try String.fetchOne(db, sql: """
                SELECT CAST(external_id AS TEXT) FROM media_aliases
                WHERE media_id=? AND source='TMDB' AND is_alias=0
                """, arguments: [owner.value]), let id = ExternalIdentifier(provider: .tmdb, literal: primary)
            else { throw PersistenceError.invalidRecord }
            return (MediaReference(kind: reference.kind, identifier: id), owner)
        }
        let key = Key(reference: canonical, season: season, language: language, credentials: snapshot.revision,
                      generation: fence.generation, revision: revision)
        try Task.checkCancellation()
        let waiter = UUID()
        let active = OSAllocatedUnfairLock(initialState: true)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: Waiter) in
                let overlapping = flights.filter {
                    $0.key.reference == key.reference && $0.key.season == key.season
                        && $0.key.generation == key.generation && $0.key.language == key.language
                        && $0.key.credentials == key.credentials && $0.key != key
                }
                if isBackground && (!overlapping.isEmpty || flights[key] != nil) {
                    continuation.resume(throwing: CalendarSkip.sharedWork)
                } else if flights[key]?.draining != nil {
                    continuation.resume(throwing: CancellationError())
                } else if flights[key] == nil && overlapping.values.contains(where: { $0.backgroundWaiter != nil }) {
                    continuation.resume(throwing: PersistenceError.staleRevision)
                } else if consumerCount >= 128 || (flights[key] == nil && flights.count >= 32) {
                    continuation.resume(throwing: BingeeError.rateLimited)
                } else if flights[key] != nil {
                    flights[key]?.consumers.withLock { $0[waiter] = active }
                    flights[key]?.waiters[waiter] = continuation
                } else {
                    let id = UUID()
                    let consumers = Consumers(initialState: [waiter: active])
                    let background = isBackground ? active : nil
                    let adviceClock: (@Sendable () -> Date)? = if calendar != nil {
                        { [store] in
                            let now = store.clock()
                            return Date(timeIntervalSince1970: Double(now.epochSeconds) + Double(now.nanoseconds) / 1e9)
                        }
                    } else { nil }
                    let task = Task {
                        let outcome: Result<Void, Error>
                        do {
                            try await TMDBRetryAdvice.$clock.withValue(adviceClock) {
                                try await fetch(key, reference: reference, token: token, fence: fence, calendar: calendar, consumers: consumers,
                                                background: background, owner: isBackground ? owner : nil)
                            }
                            outcome = .success(())
                        } catch {
                            outcome = .failure(error)
                        }
                        guard flights[key]?.id == id, let flight = flights.removeValue(forKey: key) else { return }
                        flight.draining?.resume(with: outcome)
                        for (id, pending) in flight.waiters {
                            if id != flight.calendarWaiter, case .failure(let error) = outcome, let advice = error as? TMDBRetryAdvice {
                                pending.resume(throwing: advice.cause)
                            } else {
                                pending.resume(with: outcome)
                            }
                        }
                    }
                    flights[key] = Flight(id: id, task: task, consumers: consumers,
                                          backgroundWaiter: isBackground ? waiter : nil,
                                          calendarWaiter: calendar == nil ? nil : waiter, waiters: [waiter: continuation])
                }
            }
        } onCancel: {
            active.withLock { $0 = false }
            Task { await self.leave(key, waiter: waiter) }
        }
        if !isBackground { try Task.checkCancellation() }
    }

    private func leave(_ key: Key, waiter: UUID) {
        guard let pending = flights[key]?.waiters.removeValue(forKey: waiter) else { return }
        guard let flight = flights[key] else { return }
        flight.consumers.withLock { _ = $0.removeValue(forKey: waiter) }
        if flight.waiters.isEmpty {
            // Keep the last consumer attached until the transport and any queued write unwind.
            flights[key]?.draining = pending
            flight.task.cancel()
        } else {
            pending.resume(throwing: CancellationError())
        }
    }

    private func fetch(_ key: Key, reference: MediaReference, token: String, fence: WriteFence, calendar: CalendarRun?,
                       consumers: Consumers, background: OSAllocatedUnfairLock<Bool>?,
                       owner: MediaLocalID?) async throws {
        let validate: @Sendable () throws -> Void = { [credentials] in
            guard consumers.withLock({ $0.values.contains { $0.withLock { $0 } } }),
                  credentials.credentialRevision == key.credentials
            else { throw CancellationError() }
        }
        try validate()
        var clearReleaseDate = false
        let media: MediaItem.PortableMetadata
        let seasons: [SeasonResponse]
        let payload: MetadataCacheUpdate.Payload
        if let number = key.season {
            let response = try await client.fetchSeasonDetails(series: reference, seasonNumber: number,
                                                                language: key.language, token: token)
            guard case .present = response.episodeList else { throw BingeeError.invalidRemoteResponse }
            guard let existing = try await store.database.read({ db -> MediaItem.PortableMetadata? in
                guard let id = try PortableStore.resolveMedia(db, reference: reference) else { return nil }
                return try PortableStore.media(db, id: id)
            }) else { throw PersistenceError.missingParent }
            // Only identify the parent. Imported series runtime and provenance stay in storage.
            guard let parent = MediaItem.PortableMetadata(aliases: existing.aliases, title: existing.title)
            else { throw PersistenceError.invalidRecord }
            media = parent
            seasons = [response.toSeasonResponse()]
            payload = .season(number)
        } else if reference.kind == .movie {
            let movie = try await client.fetchMovieDetails(reference: reference, language: key.language, token: token)
            media = movie.metadata
            clearReleaseDate = movie.clearReleaseDate
            seasons = []
            payload = .title(movie.productionStatus, movie.backdropURL, nil, nil)
        } else {
            let series = try await client.fetchSeriesDetails(reference: reference, language: key.language, token: token)
            media = series.metadata
            seasons = series.seasons.map { $0.toSeasonResponse() }
            payload = .title(series.productionStatus, series.backdropURL, series.numberOfSeasons, series.numberOfEpisodes)
        }
        try Task.checkCancellation()
        try validate()
        let stamp = MetadataStamp(fetched: store.clock(), language: key.language)
        if let background, background.withLock({ $0 }) {
            do {
                try await store.reconcileMetadata(media, seasons: seasons, expecting: fence, clearReleaseDate: clearReleaseDate,
                    cache: MetadataCacheUpdate(payload: payload, stamp: stamp, calendarJob: calendar?.id,
                                               backgroundOwner: owner) {
                        try validate()
                        guard background.withLock({ $0 }) else { throw CalendarSkip.sharedWork }
                    })
                return
            } catch CalendarSkip.sharedWork {
                // A Details consumer still owns this response. Its original strict fence applies.
            }
        }
        try await store.reconcileMetadata(media, seasons: seasons, expecting: fence, clearReleaseDate: clearReleaseDate,
            cache: MetadataCacheUpdate(payload: payload, stamp: stamp,
                                       calendarJob: background == nil ? calendar?.id : nil, validate: validate))
    }
}
