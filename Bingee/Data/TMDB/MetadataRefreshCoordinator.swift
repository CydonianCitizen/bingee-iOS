import Foundation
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
    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        let cancelled: OSAllocatedUnfairLock<Bool>
        var waiters: [UUID: Waiter]
    }

    private var flights: [Key: Flight] = [:]
    var calendarBusy = false
    let store: PersonalTrackingStore
    private let client: TMDBClient
    nonisolated let credentials: any CredentialRepository

    init(store: PersonalTrackingStore, client: TMDBClient, credentials: any CredentialRepository) {
        self.store = store
        self.client = client
        self.credentials = credentials
    }

    var consumerCount: Int { flights.values.reduce(0) { $0 + $1.waiters.count } }

    // Force bypasses the age check only. Identical fenced requests share one fetch and commit.
    func refresh(_ reference: MediaReference, season: SeasonNumber? = nil, force: Bool = false, calendar: CalendarRun? = nil) async throws {
        let fence = try await store.database.captureFence(checkLanguage: true, checkRevision: true)
        guard let language = fence.language, let revision = fence.revision else { throw PersistenceError.invalidRecord }
        if !force, try await store.metadataStamp(for: reference, season: season)?.isFresh(
            at: store.clock(), language: language) == true { return }
        let snapshot = try credentials.readCredentialSnapshot()
        try calendar?.check(fence, credentialRevision: snapshot.revision)
        guard let token = snapshot.token else { throw BingeeError.missingCredentials }
        let key = Key(reference: reference, season: season, language: language, credentials: snapshot.revision,
                      generation: fence.generation, revision: revision)
        try Task.checkCancellation()
        let waiter = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: Waiter) in
                if consumerCount >= 128 || (flights[key] == nil && flights.count >= 32) {
                    continuation.resume(throwing: BingeeError.rateLimited)
                } else if flights[key] != nil {
                    flights[key]?.waiters[waiter] = continuation
                } else {
                    let id = UUID()
                    let cancelled = OSAllocatedUnfairLock(initialState: false)
                    let task = Task {
                        let outcome: Result<Void, Error>
                        do {
                            try await fetch(key, token: token, fence: fence, calendar: calendar, cancelled: cancelled)
                            outcome = .success(())
                        } catch {
                            outcome = .failure(error)
                        }
                        guard flights[key]?.id == id, let flight = flights.removeValue(forKey: key) else { return }
                        for pending in flight.waiters.values { pending.resume(with: outcome) }
                    }
                    flights[key] = Flight(id: id, task: task, cancelled: cancelled, waiters: [waiter: continuation])
                }
            }
        } onCancel: {
            Task { await self.leave(key, waiter: waiter) }
        }
        try Task.checkCancellation()
    }

    private func leave(_ key: Key, waiter: UUID) {
        guard let pending = flights[key]?.waiters.removeValue(forKey: waiter) else { return }
        if flights[key]?.waiters.isEmpty == true, let flight = flights.removeValue(forKey: key) {
            flight.cancelled.withLock { $0 = true }
            flight.task.cancel()
        }
        pending.resume(throwing: CancellationError())
    }

    private func fetch(_ key: Key, token: String, fence: WriteFence, calendar: CalendarRun?, cancelled: OSAllocatedUnfairLock<Bool>) async throws {
        let validate: @Sendable () throws -> Void = { [credentials] in
            guard !cancelled.withLock({ $0 }), credentials.credentialRevision == key.credentials
            else { throw CancellationError() }
        }
        try validate()
        let media: MediaItem.PortableMetadata
        let seasons: [SeasonResponse]
        let payload: MetadataCacheUpdate.Payload
        let reference = key.reference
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
        try await store.reconcileMetadata(media, seasons: seasons, expecting: fence,
            cache: MetadataCacheUpdate(payload: payload, stamp: stamp, calendarJob: calendar?.id, validate: validate))
    }
}
