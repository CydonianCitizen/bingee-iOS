import Foundation
import Observation
import SwiftUI

enum SearchErrorKind: Equatable, Sendable {
    case missingCredentials
    case unauthorized
    case missingData
    case rateLimited
    case invalidRemoteResponse
    case remoteServiceFailure
    case networkUnavailable
    case unknown

    var offersCredentialSettings: Bool {
        self == .missingCredentials || self == .unauthorized
    }

    static func from(_ error: any Error) -> SearchErrorKind {
        guard let bingeeError = error as? BingeeError else { return .unknown }
        switch bingeeError {
        case .missingCredentials, .invalidTokenFormat:
            return .missingCredentials
        case .unauthorizedToken:
            return .unauthorized
        case .missingData:
            return .missingData
        case .rateLimited:
            return .rateLimited
        case .invalidRemoteResponse:
            return .invalidRemoteResponse
        case .remoteServiceFailure:
            return .remoteServiceFailure
        case .networkUnavailable:
            return .networkUnavailable
        case .unknown, .keychainFailure:
            return .unknown
        }
    }
}

enum SearchPaginationState: Equatable, Sendable {
    case idle
    case loading(page: Int)
    case failed(page: Int, error: SearchErrorKind)
}

enum SearchPhase: Equatable, Sendable {
    case credentialRequired
    case idle
    case loading
    case empty(query: String)
    case results
    case error(SearchErrorKind)
}

/// Coordinates TMDB Search state, 350 ms debounce, cancellation, stale-response fencing,
/// pagination (pages 1–500), deduplication, and observed library membership (M4.04).
@MainActor
@Observable
final class SearchController {
    static let defaultDebounceDuration: Duration = .milliseconds(350)

    private let searchService: any TMDBSearchProviding
    private let trackingStore: PersonalTrackingStore
    private let credentialRepository: any CredentialRepository
    private let debounceDuration: Duration

    var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            handleQueryChanged()
        }
    }

    var selectedKind: MediaKind = .movie {
        didSet {
            guard selectedKind != oldValue else { return }
            handleKindChanged()
        }
    }

    private(set) var phase: SearchPhase = .idle
    private(set) var results: [TMDBSearchResultItem] = []
    private(set) var loadedPage: Int = 0
    private(set) var effectiveTotalPages: Int = 0
    private(set) var paginationState: SearchPaginationState = .idle
    private(set) var memberReferences: Set<MediaReference> = []
    private(set) var mutatingReferences: Set<MediaReference> = []
    private(set) var feedbackMessage: LocalizedStringKey?
    private(set) var activeLanguage: PortablePreferences.Language = .english
    private(set) var hasCredentials: Bool = false

    private(set) var activeCredentialRevision: UInt64 = 0
    private var searchEpoch: UInt64 = 0
    private var lastScheduledTrimmedQuery: String = ""
    private var seenReferences: Set<MediaReference> = []

    private var searchTask: Task<Void, Never>?
    private var paginationTask: Task<Void, Never>?
    private var membershipTask: Task<Void, Never>?
    private var preferencesTask: Task<Void, Never>?
    private var credentialTask: Task<Void, Never>?
    private var isObserving = false

    init(
        searchService: any TMDBSearchProviding,
        trackingStore: PersonalTrackingStore,
        credentialRepository: any CredentialRepository,
        initialLanguage: PortablePreferences.Language = .english,
        debounceDuration: Duration = SearchController.defaultDebounceDuration
    ) {
        self.searchService = searchService
        self.trackingStore = trackingStore
        self.credentialRepository = credentialRepository
        self.activeLanguage = initialLanguage
        self.debounceDuration = debounceDuration

        let snapshot = try? credentialRepository.readCredentialSnapshot()
        self.hasCredentials = snapshot?.hasToken ?? false
        self.activeCredentialRevision = snapshot?.revision ?? credentialRepository.credentialRevision
        self.phase = self.hasCredentials ? .idle : .credentialRequired
    }

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasMorePages: Bool {
        phase == .results
            && loadedPage > 0
            && loadedPage < effectiveTotalPages
            && loadedPage < TMDBPaginationLimits.maxPage
    }

    func isInLibrary(_ reference: MediaReference) -> Bool {
        memberReferences.contains(reference)
    }

    // MARK: - Observation Lifecycle

    func startObserving() {
        guard !isObserving else {
            refreshCredentialState()
            return
        }
        isObserving = true
        refreshCredentialState()

        membershipTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await refs in trackingStore.observeMemberReferences() {
                    guard !Task.isCancelled else { return }
                    memberReferences = refs
                }
            } catch {
                // Keep search usable even if local membership observation is interrupted.
            }
        }

        preferencesTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await prefs in trackingStore.observePortablePreferences() {
                    guard !Task.isCancelled else { return }
                    handleLanguageChanged(to: prefs.language)
                }
            } catch {
                // Preserve current effective language if preferences observation fails.
            }
        }

        credentialTask = Task { [weak self] in
            guard let self else { return }
            for await revision in credentialRepository.observeCredentialChanges() {
                guard !Task.isCancelled else { return }
                handleCredentialRevisionChanged(revision)
            }
        }
    }

    func stopObserving() {
        isObserving = false
        membershipTask?.cancel()
        membershipTask = nil
        preferencesTask?.cancel()
        preferencesTask = nil
        credentialTask?.cancel()
        credentialTask = nil
        cancelActiveNetworkWork()
    }

    /// Re-checks the current credential snapshot (e.g. when returning from Credential Settings).
    func refreshCredentialState() {
        let snapshot = try? credentialRepository.readCredentialSnapshot()
        let currentRevision = snapshot?.revision ?? credentialRepository.credentialRevision
        let currentHasToken = snapshot?.hasToken ?? false
        if currentRevision != activeCredentialRevision || currentHasToken != hasCredentials {
            applyCredentialState(hasToken: currentHasToken, revision: currentRevision)
        }
    }

    // MARK: - Search Actions

    /// Immediately submits the current trimmed query, bypassing any remaining debounce window.
    func submitSearch() {
        refreshCredentialState()
        guard hasCredentials else {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            invalidateAndReset(to: .idle)
            return
        }
        if lastScheduledTrimmedQuery == trimmed, phase == .results {
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: false)
    }

    /// Retries page 1 after an initial search error.
    func retrySearch() {
        refreshCredentialState()
        guard hasCredentials else {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            invalidateAndReset(to: .idle)
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: false)
    }

    /// Loads the next page (up to page 500) without clearing existing results.
    func loadNextPage() {
        guard hasCredentials,
              phase == .results,
              hasMorePages,
              paginationState == .idle
        else {
            return
        }
        let nextPage = loadedPage + 1
        guard nextPage <= TMDBPaginationLimits.maxPage else { return }
        startPageFetch(page: nextPage)
    }

    /// Retries a failed pagination page without clearing previously loaded results.
    func retryFailedPage() {
        guard hasCredentials,
              phase == .results,
              case .failed(let failedPage, _) = paginationState,
              failedPage >= TMDBPaginationLimits.minPage,
              failedPage <= TMDBPaginationLimits.maxPage
        else {
            return
        }
        startPageFetch(page: failedPage)
    }

    /// Atomically adds basic metadata + library membership, or removes library membership.
    /// Reuses `PersonalTrackingStore` exclusively so personal facts and original `addedAt` stay intact.
    func toggleLibraryMembership(for item: TMDBSearchResultItem) async {
        let reference = item.reference
        guard !mutatingReferences.contains(reference) else { return }
        mutatingReferences.insert(reference)
        defer { mutatingReferences.remove(reference) }

        do {
            if isInLibrary(reference) {
                let removed = try await trackingStore.removeFromLibrary(reference: reference)
                if let updated = try? await trackingStore.memberReferences() {
                    memberReferences = updated
                }
                if removed {
                    feedbackMessage = "Removed from your collection"
                }
            } else {
                _ = try await trackingStore.addToLibrary(metadata: item.metadata)
                if let updated = try? await trackingStore.memberReferences() {
                    memberReferences = updated
                }
                feedbackMessage = "Added to your collection"
            }
        } catch is CancellationError {
            // Never surface cancellation as an error.
        } catch {
            feedbackMessage = PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    func clearFeedback() {
        feedbackMessage = nil
    }

    /// Awaits any currently running search or pagination tasks (useful for deterministic tests).
    func awaitActiveTasks() async {
        await searchTask?.value
        await paginationTask?.value
    }

    // MARK: - Context Invalidation Handlers

    private func handleQueryChanged() {
        let trimmed = trimmedQuery
        if !hasCredentials {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        if trimmed.isEmpty {
            invalidateAndReset(to: .idle)
            return
        }
        if trimmed == lastScheduledTrimmedQuery,
           phase == .loading || phase == .results || phase == .empty(query: trimmed)
        {
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: true)
    }

    private func handleKindChanged() {
        guard hasCredentials else {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            invalidateAndReset(to: .idle)
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: false)
    }

    func handleLanguageChanged(to newLanguage: PortablePreferences.Language) {
        guard newLanguage != activeLanguage else { return }
        activeLanguage = newLanguage
        guard hasCredentials else {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            invalidateAndReset(to: .idle)
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: false)
    }

    private func handleCredentialRevisionChanged(_ reportedRevision: UInt64) {
        let snapshot = try? credentialRepository.readCredentialSnapshot()
        let effectiveRevision = snapshot?.revision ?? reportedRevision
        let currentHasToken = snapshot?.hasToken ?? false
        guard effectiveRevision != activeCredentialRevision || currentHasToken != hasCredentials else {
            return
        }
        applyCredentialState(hasToken: currentHasToken, revision: effectiveRevision)
    }

    private func applyCredentialState(hasToken: Bool, revision: UInt64) {
        activeCredentialRevision = revision
        hasCredentials = hasToken

        guard hasToken else {
            invalidateAndReset(to: .credentialRequired)
            return
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            invalidateAndReset(to: .idle)
            return
        }
        startInitialSearch(trimmedQuery: trimmed, debounced: false)
    }

    // MARK: - Internal Request Execution & Fencing

    private func cancelActiveNetworkWork() {
        searchTask?.cancel()
        searchTask = nil
        paginationTask?.cancel()
        paginationTask = nil
    }

    private func invalidateAndReset(to newPhase: SearchPhase) {
        cancelActiveNetworkWork()
        searchEpoch &+= 1
        lastScheduledTrimmedQuery = ""
        results = []
        seenReferences.removeAll()
        loadedPage = 0
        effectiveTotalPages = 0
        paginationState = .idle
        phase = newPhase
    }

    private func isContextStillCurrent(
        epoch: UInt64,
        query expectedQuery: String,
        kind expectedKind: MediaKind,
        language expectedLanguage: PortablePreferences.Language,
        credentialRevision expectedRevision: UInt64
    ) -> Bool {
        epoch == searchEpoch
            && expectedQuery == trimmedQuery
            && expectedKind == selectedKind
            && expectedLanguage == activeLanguage
            && expectedRevision == activeCredentialRevision
            && credentialRepository.credentialRevision == expectedRevision
            && hasCredentials
    }

    private func startInitialSearch(trimmedQuery: String, debounced: Bool) {
        cancelActiveNetworkWork()
        searchEpoch &+= 1
        let epoch = searchEpoch
        let kind = selectedKind
        let language = activeLanguage
        let credentialRevision = activeCredentialRevision
        let delay = debounced ? debounceDuration : .zero

        lastScheduledTrimmedQuery = trimmedQuery
        results = []
        seenReferences.removeAll()
        loadedPage = 0
        effectiveTotalPages = 0
        paginationState = .idle
        phase = .loading

        searchTask = Task { [weak self] in
            guard let self else { return }
            if delay > .zero {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled,
                  isContextStillCurrent(
                    epoch: epoch,
                    query: trimmedQuery,
                    kind: kind,
                    language: language,
                    credentialRevision: credentialRevision
                  )
            else {
                return
            }

            do {
                let pageResult = try await searchService.search(
                    query: trimmedQuery,
                    kind: kind,
                    language: language,
                    page: 1,
                    expectedCredentialRevision: credentialRevision
                )
                guard !Task.isCancelled,
                      isContextStillCurrent(
                        epoch: epoch,
                        query: trimmedQuery,
                        kind: kind,
                        language: language,
                        credentialRevision: credentialRevision
                      )
                else {
                    return
                }

                var unique: [TMDBSearchResultItem] = []
                unique.reserveCapacity(pageResult.results.count)
                seenReferences.removeAll()
                for item in pageResult.results where seenReferences.insert(item.reference).inserted {
                    unique.append(item)
                }

                results = unique
                loadedPage = 1
                effectiveTotalPages = pageResult.effectiveTotalPages
                paginationState = .idle
                phase = unique.isEmpty ? .empty(query: trimmedQuery) : .results
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      isContextStillCurrent(
                        epoch: epoch,
                        query: trimmedQuery,
                        kind: kind,
                        language: language,
                        credentialRevision: credentialRevision
                      )
                else {
                    return
                }
                let kindError = SearchErrorKind.from(error)
                if kindError == .missingCredentials {
                    hasCredentials = false
                    invalidateAndReset(to: .credentialRequired)
                } else {
                    results = []
                    seenReferences.removeAll()
                    loadedPage = 0
                    effectiveTotalPages = 0
                    paginationState = .idle
                    phase = .error(kindError)
                }
            }
        }
    }

    private func startPageFetch(page targetPage: Int) {
        paginationTask?.cancel()
        let epoch = searchEpoch
        let querySnapshot = trimmedQuery
        let kind = selectedKind
        let language = activeLanguage
        let credentialRevision = activeCredentialRevision

        paginationState = .loading(page: targetPage)

        paginationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let pageResult = try await searchService.search(
                    query: querySnapshot,
                    kind: kind,
                    language: language,
                    page: targetPage,
                    expectedCredentialRevision: credentialRevision
                )
                guard !Task.isCancelled,
                      isContextStillCurrent(
                        epoch: epoch,
                        query: querySnapshot,
                        kind: kind,
                        language: language,
                        credentialRevision: credentialRevision
                      )
                else {
                    return
                }

                for item in pageResult.results where seenReferences.insert(item.reference).inserted {
                    results.append(item)
                }
                loadedPage = max(loadedPage, targetPage)
                effectiveTotalPages = pageResult.effectiveTotalPages
                paginationState = .idle
            } catch is CancellationError {
                if isContextStillCurrent(
                    epoch: epoch,
                    query: querySnapshot,
                    kind: kind,
                    language: language,
                    credentialRevision: credentialRevision
                ), paginationState == .loading(page: targetPage) {
                    paginationState = .idle
                }
            } catch {
                guard !Task.isCancelled,
                      isContextStillCurrent(
                        epoch: epoch,
                        query: querySnapshot,
                        kind: kind,
                        language: language,
                        credentialRevision: credentialRevision
                      )
                else {
                    return
                }
                let kindError = SearchErrorKind.from(error)
                if kindError == .missingCredentials {
                    hasCredentials = false
                    invalidateAndReset(to: .credentialRequired)
                } else {
                    paginationState = .failed(page: targetPage, error: kindError)
                }
            }
        }
    }
}
