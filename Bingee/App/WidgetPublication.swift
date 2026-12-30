import Foundation
import ImageIO
import UniformTypeIdentifiers
import WidgetKit

extension WidgetTarget {
    init?(_ reference: MediaReference, episode: EpisodeReference? = nil) {
        guard reference.identifier.provider == .tmdb,
              let mediaID = Int64(reference.identifier.canonical.string) else { return nil }
        self.init(kind: reference.kind == .movie ? .movie : .series, mediaID: mediaID)
        if let episode {
            guard episode.identifier.provider == .tmdb,
                  let id = Int64(episode.identifier.canonical.string) else { return nil }
            episodeID = id
        }
        guard isValid else { return nil }
    }

    var reference: MediaReference {
        MediaReference(kind: kind == .movie ? .movie : .tvSeries,
                       identifier: ExternalIdentifier(provider: .tmdb, literal: String(mediaID))!)
    }
}

extension WidgetProjection {
    init(home: HomeSnapshot, publishedAt: Date, poster: Data? = nil, dateFormat: AppDateFormat = .dayMonthYear) {
        func bounded(_ value: String) -> String { String(value.unicodeScalars.prefix(512)) }

        let watching = home.watching.entries.first.flatMap { entry -> Watching? in
            let next = entry.nextEpisode
            guard let target = WidgetTarget(entry.seriesReference, episode: next.reference) else { return nil }
            return Watching(target: target, title: bounded(entry.title.string),
                            season: next.seasonNumber.value, episode: next.episodeNumber.value,
                            episodeTitle: home.hideEpisodeSpoilers ? nil : bounded(next.title.string),
                            posterJPEG: poster)
        }

        // Match the reference widget's same-day ordering over canonical subjects.
        let releases = home.events.lazy.filter { $0.date >= home.evaluatedOn }
            .map { event in
                let subject = event.episode?.identifier.canonical.string
                    ?? event.seasonExternalID.map { String($0) }
                    ?? event.media.identifier.canonical.string
                let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return (event, title, subject)
            }
            .sorted { lhs, rhs in
                (lhs.0.date, lhs.0.eventKind.priority, lhs.1, lhs.2)
                    < (rhs.0.date, rhs.0.eventKind.priority, rhs.1, rhs.2)
            }
            .prefix(2)
            .compactMap { event, _, _ -> Release? in
                guard let target = WidgetTarget(event.media, episode: event.episode) else { return nil }
                return Release(target: target, title: bounded(event.title), day: event.date.epochDay,
                               season: event.season, episode: event.number)
            }

        self.init(generation: home.restoreGeneration, revision: home.mutationRevision,
                  publishedAt: publishedAt,
                  content: Content(civilDay: home.evaluatedOn.epochDay, zoneID: home.zoneID,
                                   language: home.language == .italian ? "it" : "en",
                                   hideSpoilers: home.hideEpisodeSpoilers, watching: watching, releases: releases,
                                   dateFormat: dateFormat))
    }
}

@MainActor
final class WidgetPublication {
    let file: WidgetProjectionFile
    private var reloadTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var hasRequestedReload = false
    private let dateFormat: @MainActor () -> AppDateFormat
    private let reload: @MainActor () -> Void
    private let pause: @Sendable () async throws -> Void

    init(file: WidgetProjectionFile,
         dateFormat: @escaping @MainActor () -> AppDateFormat = { .dayMonthYear },
         reload: @escaping @MainActor () -> Void = {
             WidgetCenter.shared.reloadTimelines(ofKind: WidgetProjection.kind)
         },
         pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(750)) }) {
        self.file = file
        self.dateFormat = dateFormat
        self.reload = reload
        self.pause = pause
    }

    func observe(_ store: PersonalTrackingStore) async {
        do {
            for try await home in store.observeHome(request: .widget) {
                guard !Task.isCancelled else { return }
                await publish(home, store: store)
            }
        } catch {
            // Foreground re-entry retries a failed observation.
        }
    }

    func publish(_ home: HomeSnapshot, store: PersonalTrackingStore) async {
        guard !Task.isCancelled else { return }
        let timestamp = store.clock()
        let date = Date(timeIntervalSince1970: Double(timestamp.epochSeconds) + Double(timestamp.nanoseconds) / 1e9)
        let poster = await ArtworkService.shared.cachedWidgetPoster(home.watching.entries.first?.posterURL)
        let projection = WidgetProjection(home: home, publishedAt: date, poster: poster, dateFormat: dateFormat())
        let file = file
        let zone = store.timeZone
        let clock = store.clock
        do {
            let changed = try await store.database.publishProjection { db in
                let current = try PersonalTrackingStore.fetchCoordinationCoordinates(db)
                let currentZone = zone()
                guard current.generation == projection.generation, current.generation.isMultiple(of: 2),
                      current.revision == projection.revision,
                      currentZone.identifier == home.zoneID, clock().civilDate(in: currentZone) == home.evaluatedOn
                else { return false }
                try file.cleanInterruptedPublication()
                if let previous = file.read(), previous.generation == projection.generation,
                   previous.content == projection.content, previous.isCurrent(at: date, zone: currentZone) {
                    return false
                }
                try file.publish(projection)
                return true
            }
            // The delayed reload is lost if the app closes first, so each launch asks once even for unchanged content.
            if changed || !hasRequestedReload { requestReload() }
        } catch {
            if !Task.isCancelled { refresh(store: store) }
        }
    }

    func refresh(store: PersonalTrackingStore) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self, pause] in
            defer { self?.refreshTask = nil }
            guard (try? await pause()) != nil, let home = try? await store.homeSnapshot(request: .widget) else { return }
            await self?.publish(home, store: store)
        }
    }

    nonisolated func invalidateProjection() throws {
        try file.invalidate()
        Task { @MainActor in
            reloadTask?.cancel()
            reloadTask = nil
            reload()
        }
    }

    func requestReload() {
        hasRequestedReload = true
        guard reloadTask == nil else { return }
        reloadTask = Task { [weak self, pause] in
            do { try await pause() }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.reloadTask = nil
            self?.reload()
        }
    }
}

extension ArtworkService {
    func cachedWidgetPoster(_ poster: ExactText?) -> Data? {
        for size in [TMDBArtworkSize.w342, .w500, .w300, .w780] {
            guard let request = ArtworkRequest(poster, size: size, pixels: WidgetProjection.artworkPixels),
                  let image = cachedImage(request, pixels: WidgetProjection.artworkPixels) else { continue }
            let bytes = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
            else { continue }
            CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary)
            if CGImageDestinationFinalize(encoder), bytes.length <= WidgetProjection.artworkLimit {
                return bytes as Data
            }
        }
        return nil
    }
}


extension PersonalTrackingStore {
    func widgetDestination(_ route: WidgetRoute) async throws -> (HomeRoute, Int64)? {
        let fence = try await database.captureFence()
        guard route.generation == fence.generation else { return nil }

        let target = route.target
        let reference = target.reference
        let destination: HomeRoute
        if let episode = target.episodeID {
            guard let identifier = ExternalIdentifier(provider: .tmdb, literal: String(episode)),
                  let details = try await episodeDetailsSnapshot(series: reference, episode: EpisodeReference(identifier: identifier)),
                  details.restoreGeneration == route.generation else { return nil }
            let code = "S\(details.episode.seasonNumber.value) E\(details.episode.episodeNumber.value)"
            destination = .episode(reference, details.episode.reference, details.seriesTitle.string, episodeCode: code, episodeTitle: nil)
        } else {
            guard let (details, generation) = try await notificationDestination(ReleaseNotificationLink(reference: reference)),
                  generation == route.generation else { return nil }
            destination = details
        }
        let current = try await database.coordinationState()
        guard current.generation == route.generation else { return nil }
        return (destination, route.generation)
    }
}
