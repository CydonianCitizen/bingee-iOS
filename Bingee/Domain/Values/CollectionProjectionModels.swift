import Foundation

/// Portable collection shelf identifiers (DOMAIN-LIB-002 / DOMAIN-LIB-003).
public enum CollectionKind: String, CaseIterable, Hashable, Sendable {
    case watching
    case watchLater
    case watched
    case favorites
    case abandoned
}

/// Derived tracking collection status for a library-member movie or TV series (DOMAIN-LIB-003).
/// Titles outside the library have `nil` tracking status.
public enum LibraryTrackingStatus: String, CaseIterable, Hashable, Sendable {
    case watchLater
    case watching
    case watched
    case abandoned

    public init(_ seriesStatus: SeriesTrackingStatus) {
        switch seriesStatus {
        case .watchLater: self = .watchLater
        case .watching: self = .watching
        case .watched: self = .watched
        case .abandoned: self = .abandoned
        }
    }
}

/// Media-type filter for collection projections (DOMAIN-LIB-002 / F-21).
public enum CollectionMediaFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case moviesOnly
    case seriesOnly

    public func matches(_ kind: MediaKind) -> Bool {
        switch self {
        case .all: true
        case .moviesOnly: kind == .movie
        case .seriesOnly: kind == .tvSeries
        }
    }
}

/// Deterministic sorting modes for collection projections (DOMAIN-LIB-002 / F-21).
public enum CollectionSortOrder: String, CaseIterable, Hashable, Sendable {
    /// Newest library `addedAt` first (or newest known `favorite.addedAt` first, unknown last, for Favorites).
    case recentlyAddedDescending
    /// Case-folded title ascending with exact title and qualified identity tie-breakers.
    case titleAscending
    /// Personal rating descending (10...1), unrated last.
    case ratingDescending
    /// Exact progress fraction descending, unknown progress last.
    case progressDescending
}

/// Filter and sort query for collection items, independent of SwiftUI.
public struct CollectionFilter: Hashable, Sendable {
    public var mediaFilter: CollectionMediaFilter
    public var searchQuery: String
    public var sort: CollectionSortOrder

    public init(
        mediaFilter: CollectionMediaFilter = .all,
        searchQuery: String = "",
        sort: CollectionSortOrder = .recentlyAddedDescending
    ) {
        self.mediaFilter = mediaFilter
        self.searchQuery = searchQuery
        self.sort = sort
    }
}

/// Exact rational progress fraction (`watched / total`, `total > 0`, `0 <= watched <= total`).
/// Avoids floating-point rounding drift when comparing fractions and never invents a denominator when metadata is incomplete.
public struct ProgressFraction: Hashable, Comparable, Sendable {
    public let watched: Int
    public let total: Int

    public init?(watched: Int, total: Int) {
        guard total > 0, watched >= 0, watched <= total else { return nil }
        self.watched = watched
        self.total = total
    }

    public var ratio: Double {
        Double(watched) / Double(total)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        Int64(lhs.watched) * Int64(rhs.total) < Int64(rhs.watched) * Int64(lhs.total)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.watched == rhs.watched && lhs.total == rhs.total
    }

    /// Exact rational equivalence (`1/2 == 2/4`), distinct from structural `Equatable`.
    public func hasEqualRatio(to other: Self) -> Bool {
        Int64(watched) * Int64(other.total) == Int64(other.watched) * Int64(total)
    }
}

/// Coherent offline projection of a title in one or more collections.
/// Uses qualified `primaryReference` as portable identity (never exposes disposable local DB IDs).
public struct CollectionItem: Identifiable, Hashable, Sendable {
    public var id: MediaReference { primaryReference }

    public let primaryReference: MediaReference
    public var kind: MediaKind { primaryReference.kind }
    public let title: ExactText
    public let originalTitle: ExactText?
    public let posterURL: ExactText?
    public let releaseDate: CivilDate?
    public let membership: LibraryMembership?
    public let favorite: Favorite?
    public let rating: PersonalRating?
    public let movieViewing: MovieViewing?
    public let seriesProgress: SeriesProgressEvaluation?
    public let trackingStatus: LibraryTrackingStatus?
    public let progressFraction: ProgressFraction?

    public var isInLibrary: Bool { membership != nil }
    public var isFavorite: Bool { favorite != nil }
    public var isAbandoned: Bool { trackingStatus == .abandoned }

    public init(
        primaryReference: MediaReference,
        title: ExactText,
        originalTitle: ExactText?,
        posterURL: ExactText?,
        releaseDate: CivilDate?,
        membership: LibraryMembership?,
        favorite: Favorite?,
        rating: PersonalRating?,
        movieViewing: MovieViewing?,
        seriesProgress: SeriesProgressEvaluation?,
        trackingStatus: LibraryTrackingStatus?,
        progressFraction: ProgressFraction?
    ) {
        self.primaryReference = primaryReference
        self.title = title
        self.originalTitle = originalTitle
        self.posterURL = posterURL
        self.releaseDate = releaseDate
        self.membership = membership
        self.favorite = favorite
        self.rating = rating
        self.movieViewing = movieViewing
        self.seriesProgress = seriesProgress
        self.trackingStatus = trackingStatus
        self.progressFraction = progressFraction
    }
}

/// Coherent collection counts read from a single database snapshot.
public struct CollectionCounts: Hashable, Sendable {
    public let watching: Int
    public let watchLater: Int
    public let watched: Int
    public let favorites: Int
    public let abandoned: Int

    public init(
        watching: Int,
        watchLater: Int,
        watched: Int,
        favorites: Int,
        abandoned: Int
    ) {
        self.watching = watching
        self.watchLater = watchLater
        self.watched = watched
        self.favorites = favorites
        self.abandoned = abandoned
    }

    public subscript(_ collection: CollectionKind) -> Int {
        switch collection {
        case .watching: watching
        case .watchLater: watchLater
        case .watched: watched
        case .favorites: favorites
        case .abandoned: abandoned
        }
    }
}

/// Bounded dashboard preview snapshot (DOMAIN-LIB-002: up to 7 items per collection in default order).
public struct CollectionsDashboardPreview: Hashable, Sendable {
    public static let defaultLimit = 7

    public let restoreGeneration: Int64
    public let mutationRevision: Int64
    public let evaluatedOn: CivilDate
    public let limit: Int
    public let counts: CollectionCounts
    public let watching: [CollectionItem]
    public let watchLater: [CollectionItem]
    public let watched: [CollectionItem]
    public let favorites: [CollectionItem]
    public let abandoned: [CollectionItem]

    public init(
        restoreGeneration: Int64,
        mutationRevision: Int64,
        evaluatedOn: CivilDate,
        limit: Int,
        counts: CollectionCounts,
        watching: [CollectionItem],
        watchLater: [CollectionItem],
        watched: [CollectionItem],
        favorites: [CollectionItem],
        abandoned: [CollectionItem]
    ) {
        self.restoreGeneration = restoreGeneration
        self.mutationRevision = mutationRevision
        self.evaluatedOn = evaluatedOn
        self.limit = limit
        self.counts = counts
        self.watching = watching
        self.watchLater = watchLater
        self.watched = watched
        self.favorites = favorites
        self.abandoned = abandoned
    }

    public subscript(_ collection: CollectionKind) -> [CollectionItem] {
        switch collection {
        case .watching: watching
        case .watchLater: watchLater
        case .watched: watched
        case .favorites: favorites
        case .abandoned: abandoned
        }
    }
}

/// Complete coherent offline snapshot of all five collections at one database generation, revision, and civil day.
public struct CollectionsSnapshot: Hashable, Sendable {
    public let restoreGeneration: Int64
    public let mutationRevision: Int64
    public let evaluatedOn: CivilDate
    public let watching: [CollectionItem]
    public let watchLater: [CollectionItem]
    public let watched: [CollectionItem]
    public let favorites: [CollectionItem]
    public let abandoned: [CollectionItem]

    public var counts: CollectionCounts {
        CollectionCounts(
            watching: watching.count,
            watchLater: watchLater.count,
            watched: watched.count,
            favorites: favorites.count,
            abandoned: abandoned.count
        )
    }

    public init(
        restoreGeneration: Int64,
        mutationRevision: Int64,
        evaluatedOn: CivilDate,
        watching: [CollectionItem],
        watchLater: [CollectionItem],
        watched: [CollectionItem],
        favorites: [CollectionItem],
        abandoned: [CollectionItem]
    ) {
        self.restoreGeneration = restoreGeneration
        self.mutationRevision = mutationRevision
        self.evaluatedOn = evaluatedOn
        self.watching = watching
        self.watchLater = watchLater
        self.watched = watched
        self.favorites = favorites
        self.abandoned = abandoned
    }

    public subscript(_ collection: CollectionKind) -> [CollectionItem] {
        switch collection {
        case .watching: watching
        case .watchLater: watchLater
        case .watched: watched
        case .favorites: favorites
        case .abandoned: abandoned
        }
    }

    public func items(in collection: CollectionKind, filter: CollectionFilter = CollectionFilter()) -> [CollectionItem] {
        CollectionProjectionPolicy.filterAndSort(self[collection], collection: collection, filter: filter)
    }

    public func dashboardPreview(limit: Int = CollectionsDashboardPreview.defaultLimit) -> CollectionsDashboardPreview {
        let clampedLimit = max(0, limit)
        return CollectionsDashboardPreview(
            restoreGeneration: restoreGeneration,
            mutationRevision: mutationRevision,
            evaluatedOn: evaluatedOn,
            limit: clampedLimit,
            counts: counts,
            watching: Array(watching.prefix(clampedLimit)),
            watchLater: Array(watchLater.prefix(clampedLimit)),
            watched: Array(watched.prefix(clampedLimit)),
            favorites: Array(favorites.prefix(clampedLimit)),
            abandoned: Array(abandoned.prefix(clampedLimit))
        )
    }
}

/// Pure domain policy for collection membership derivation, progress fractions, filtering, and deterministic sorting.
public enum CollectionProjectionPolicy {
    /// Deterministic root-locale Unicode case folding for sorting tie-breakers.
    public static func caseFold(_ text: ExactText) -> String {
        text.string.folding(options: .caseInsensitive, locale: nil)
    }

    /// Derives exact progress fraction without substituting incomplete denominators or inventing progress for missing metadata.
    /// - Movies: `1/1` when watched, `0/1` when unwatched.
    /// - Series: `watchedTrackableRegular / trackableRegular` ONLY when `hasSufficientCoverage && trackableRegular > 0`; `nil` otherwise.
    public static func progressFraction(
        kind: MediaKind,
        movieViewing: MovieViewing?,
        seriesProgress: SeriesProgressEvaluation?
    ) -> ProgressFraction? {
        switch kind {
        case .movie:
            return ProgressFraction(watched: movieViewing != nil ? 1 : 0, total: 1)
        case .tvSeries:
            guard let seriesProgress,
                  seriesProgress.hasSufficientCoverage,
                  seriesProgress.trackableRegularEpisodeCount > 0
            else {
                return nil
            }
            return ProgressFraction(
                watched: seriesProgress.watchedTrackableRegularEpisodeCount,
                total: seriesProgress.trackableRegularEpisodeCount
            )
        }
    }

    /// Whole completion percentage of a group in which every title has the same weight.
    /// Unknown series progress counts as not watched. Rounds down, so 100 means everything is watched.
    public static func completionPercent(of titles: [ProgressFraction?]) -> Int? {
        guard !titles.isEmpty else { return nil }
        if titles.allSatisfy({ $0?.watched == $0?.total && $0 != nil }) { return 100 }
        let watched = titles.reduce(0) { $0 + ($1?.ratio ?? 0) }
        // The tolerance only absorbs binary rounding, such as 0.29 * 100 = 28.999…
        return min(99, Int(watched / Double(titles.count) * 100 + 1e-9))
    }

    /// Derives tracking shelf status for a movie or series reusing `SeriesProgressPolicy` (DOMAIN-LIB-003).
    public static func trackingStatus(
        kind: MediaKind,
        isInLibrary: Bool,
        movieViewing: MovieViewing?,
        seriesProgress: SeriesProgressEvaluation?
    ) -> LibraryTrackingStatus? {
        guard isInLibrary else { return nil }
        switch kind {
        case .movie:
            return movieViewing != nil ? .watched : .watchLater
        case .tvSeries:
            return seriesProgress?.trackingStatus.map(LibraryTrackingStatus.init)
        }
    }

    /// Case-insensitive substring match against `title` and `originalTitle` (locale-independent Unicode folding).
    public static func matchesSearch(_ item: CollectionItem, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if item.title.string.range(of: trimmed, options: [.caseInsensitive], locale: nil) != nil {
            return true
        }
        if let originalTitle = item.originalTitle,
           originalTitle.string.range(of: trimmed, options: [.caseInsensitive], locale: nil) != nil
        {
            return true
        }
        return false
    }

    /// Filters and sorts items belonging to `collection` deterministically.
    public static func filterAndSort(
        _ items: [CollectionItem],
        collection: CollectionKind,
        filter: CollectionFilter
    ) -> [CollectionItem] {
        items
            .filter { item in
                filter.mediaFilter.matches(item.kind) && matchesSearch(item, query: filter.searchQuery)
            }
            .sorted { lhs, rhs in
                isOrderedBefore(lhs, rhs, in: collection, sort: filter.sort)
            }
    }

    /// Deterministic strict weak ordering comparator for collection items.
    public static func isOrderedBefore(
        _ lhs: CollectionItem,
        _ rhs: CollectionItem,
        in collection: CollectionKind,
        sort: CollectionSortOrder
    ) -> Bool {
        switch sort {
        case .recentlyAddedDescending:
            let lhsAdded = collection == .favorites ? lhs.favorite?.addedAt : lhs.membership?.addedAt
            let rhsAdded = collection == .favorites ? rhs.favorite?.addedAt : rhs.membership?.addedAt
            switch (lhsAdded, rhsAdded) {
            case (let l?, let r?) where l != r:
                return l > r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return compareTitleAndIdentity(lhs, rhs)
            }

        case .titleAscending:
            return compareTitleAndIdentity(lhs, rhs)

        case .ratingDescending:
            switch (lhs.rating?.value, rhs.rating?.value) {
            case (let l?, let r?) where l != r:
                return l > r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return compareTitleAndIdentity(lhs, rhs)
            }

        case .progressDescending:
            switch (lhs.progressFraction, rhs.progressFraction) {
            case (let l?, let r?) where !l.hasEqualRatio(to: r):
                return l > r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return compareTitleAndIdentity(lhs, rhs)
            }
        }
    }

    /// Stable tie-breaker: case-folded title -> exact Unicode scalar title -> qualified `MediaReference`.
    public static func compareTitleAndIdentity(_ lhs: CollectionItem, _ rhs: CollectionItem) -> Bool {
        compareTitleAndIdentity(
            lhsTitle: lhs.title,
            lhsRef: lhs.primaryReference,
            rhsTitle: rhs.title,
            rhsRef: rhs.primaryReference
        )
    }

    public static func compareTitleAndIdentity(
        lhsTitle: ExactText,
        lhsRef: MediaReference,
        rhsTitle: ExactText,
        rhsRef: MediaReference
    ) -> Bool {
        let lhsFolded = caseFold(lhsTitle)
        let rhsFolded = caseFold(rhsTitle)
        if lhsFolded != rhsFolded { return lhsFolded < rhsFolded }
        if lhsTitle != rhsTitle { return lhsTitle < rhsTitle }
        return lhsRef < rhsRef
    }
}

// MARK: - M2.08: Continue Watching Models & Pure Policy

/// Typed episode identity and position metadata for Continue Watching navigation and mark-next validation.
public struct ContinueWatchingEpisodeSummary: Hashable, Sendable {
    public let reference: EpisodeReference
    public let seasonReference: SeasonReference
    public let seasonNumber: SeasonNumber
    public let episodeNumber: EpisodeNumber
    public let title: ExactText
    public let airDate: CivilDate?
    public let stillURL: ExactText?

    public init(
        reference: EpisodeReference,
        seasonReference: SeasonReference,
        seasonNumber: SeasonNumber,
        episodeNumber: EpisodeNumber,
        title: ExactText,
        airDate: CivilDate?,
        stillURL: ExactText?
    ) {
        self.reference = reference
        self.seasonReference = seasonReference
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.title = title
        self.airDate = airDate
        self.stillURL = stillURL
    }
}

/// Most recently watched eligible regular episode for a Continue Watching series (DOMAIN-CONTINUE-001 / R-01).
public struct ContinueWatchingLastWatched: Hashable, Sendable {
    public let episode: ContinueWatchingEpisodeSummary
    public let watchedAt: PortableInstant

    public init(episode: ContinueWatchingEpisodeSummary, watchedAt: PortableInstant) {
        self.episode = episode
        self.watchedAt = watchedAt
    }
}

/// Actionable Continue Watching entry for one active Watching library series (DOMAIN-CONTINUE-001).
/// Uses qualified `seriesReference` as portable identity (never exposes disposable local DB IDs).
public struct ContinueWatchingEntry: Identifiable, Hashable, Sendable {
    public var id: MediaReference { seriesReference }

    public let seriesReference: MediaReference
    public let title: ExactText
    public let originalTitle: ExactText?
    public let posterURL: ExactText?
    public let nextEpisode: ContinueWatchingEpisodeSummary
    public let lastWatched: ContinueWatchingLastWatched
    public let progress: SeriesProgressEvaluation
    public let progressFraction: ProgressFraction?
    public let snapshotGeneration: Int64
    public let snapshotRevision: Int64
    public let evaluatedOn: CivilDate

    public init(
        seriesReference: MediaReference,
        title: ExactText,
        originalTitle: ExactText?,
        posterURL: ExactText?,
        nextEpisode: ContinueWatchingEpisodeSummary,
        lastWatched: ContinueWatchingLastWatched,
        progress: SeriesProgressEvaluation,
        progressFraction: ProgressFraction?,
        snapshotGeneration: Int64,
        snapshotRevision: Int64,
        evaluatedOn: CivilDate
    ) {
        self.seriesReference = seriesReference
        self.title = title
        self.originalTitle = originalTitle
        self.posterURL = posterURL
        self.nextEpisode = nextEpisode
        self.lastWatched = lastWatched
        self.progress = progress
        self.progressFraction = progressFraction
        self.snapshotGeneration = snapshotGeneration
        self.snapshotRevision = snapshotRevision
        self.evaluatedOn = evaluatedOn
    }
}

/// Coherent Continue Watching projection snapshot bound to one database generation, revision, and civil day.
public struct ContinueWatchingSnapshot: Hashable, Sendable {
    public let restoreGeneration: Int64
    public let mutationRevision: Int64
    public let evaluatedOn: CivilDate
    public let entries: [ContinueWatchingEntry]

    public init(
        restoreGeneration: Int64,
        mutationRevision: Int64,
        evaluatedOn: CivilDate,
        entries: [ContinueWatchingEntry]
    ) {
        self.restoreGeneration = restoreGeneration
        self.mutationRevision = mutationRevision
        self.evaluatedOn = evaluatedOn
        self.entries = entries
    }
}

/// Pure input describing one regular or special episode for Continue Watching eligibility and target selection.
public struct ContinueWatchingEpisodeCandidate: Hashable, Sendable {
    public let summary: ContinueWatchingEpisodeSummary
    public let watchedAt: PortableInstant?

    public init(summary: ContinueWatchingEpisodeSummary, watchedAt: PortableInstant?) {
        self.summary = summary
        self.watchedAt = watchedAt
    }
}

/// Pure Continue Watching selection and R-01 chronological ordering policy (DOMAIN-CONTINUE-001).
public enum ContinueWatchingPolicy {
    /// Selects `(nextEpisode, lastWatched)` for a series when it is eligible for Continue Watching:
    /// - `evaluation.trackingStatus == .watching` (library member, not abandoned, not Watch Later, not completed)
    /// - excludes specials (`seasonNumber == 0`) and future episodes (`airDate > today`)
    /// - requires at least one watched trackable regular episode AND at least one unwatched trackable regular episode
    /// - `nextEpisode`: earliest unwatched trackable regular episode by `(seasonNumber ASC, episodeNumber ASC)`
    /// - `lastWatched`: most recently watched trackable regular episode by exact `(epochSeconds DESC, nanoseconds DESC)`,
    ///   tie-breaking equal instants by highest `(seasonNumber DESC, episodeNumber DESC)`
    public static func selectEpisodes(
        evaluation: SeriesProgressEvaluation,
        episodes: [ContinueWatchingEpisodeCandidate],
        today: CivilDate
    ) -> (nextEpisode: ContinueWatchingEpisodeSummary, lastWatched: ContinueWatchingLastWatched)? {
        guard evaluation.trackingStatus == .watching else { return nil }

        var earliestUnwatched: ContinueWatchingEpisodeSummary?
        var latestWatched: ContinueWatchingLastWatched?

        for candidate in episodes {
            let summary = candidate.summary
            guard summary.seasonNumber.value > 0 else { continue }
            guard EpisodeTrackabilityPolicy.isTrackable(airDate: summary.airDate, today: today) else { continue }

            if let watchedAt = candidate.watchedAt {
                if let current = latestWatched {
                    let isNewerInstant = watchedAt > current.watchedAt
                    let isEqualInstantHigherPosition = watchedAt == current.watchedAt
                        && (summary.seasonNumber, summary.episodeNumber)
                            > (current.episode.seasonNumber, current.episode.episodeNumber)
                    if isNewerInstant || isEqualInstantHigherPosition {
                        latestWatched = ContinueWatchingLastWatched(episode: summary, watchedAt: watchedAt)
                    }
                } else {
                    latestWatched = ContinueWatchingLastWatched(episode: summary, watchedAt: watchedAt)
                }
            } else {
                if let current = earliestUnwatched {
                    if (summary.seasonNumber, summary.episodeNumber)
                        < (current.seasonNumber, current.episodeNumber)
                    {
                        earliestUnwatched = summary
                    }
                } else {
                    earliestUnwatched = summary
                }
            }
        }

        guard let nextEpisode = earliestUnwatched, let lastWatched = latestWatched else {
            return nil
        }
        return (nextEpisode, lastWatched)
    }

    /// DOMAIN-CONTINUE-001 / R-01 ordering:
    /// 1. `lastWatched.watchedAt` descending by exact signed `(epochSeconds, nanoseconds)`
    /// 2. Case-folded series title ascending
    /// 3. Exact series title ascending
    /// 4. Stable qualified `seriesReference` ascending
    public static func domainOrder(_ lhs: ContinueWatchingEntry, _ rhs: ContinueWatchingEntry) -> Bool {
        if lhs.lastWatched.watchedAt != rhs.lastWatched.watchedAt {
            return lhs.lastWatched.watchedAt > rhs.lastWatched.watchedAt
        }
        return CollectionProjectionPolicy.compareTitleAndIdentity(
            lhsTitle: lhs.title,
            lhsRef: lhs.seriesReference,
            rhsTitle: rhs.title,
            rhsRef: rhs.seriesReference
        )
    }
}

/// Specific reason why an atomic Continue Watching mark-next action was rejected without mutating state.
public enum ContinueWatchingMarkNextRejection: Hashable, Sendable {
    case staleRestoreGeneration(expected: Int64, actual: Int64)
    case staleMutationRevision(expected: Int64, actual: Int64)
    case seriesNotEligible
    case targetEpisodeMismatch(expected: EpisodeReference, actual: EpisodeReference)
}

/// Atomic outcome of executing Continue Watching mark-next against a displayed snapshot entry.
public enum ContinueWatchingMarkNextOutcome: Hashable, Sendable {
    case marked(EpisodeMarkResult)
    case rejected(ContinueWatchingMarkNextRejection)
}
