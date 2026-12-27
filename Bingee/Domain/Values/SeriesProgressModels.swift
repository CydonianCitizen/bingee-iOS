import Foundation

/// Pure trackability predicate for episodes under DOMAIN-PROGRESS-001.
/// Missing `airDate` or `airDate <= today` is trackable; `airDate > today` is future.
public enum EpisodeTrackabilityPolicy {
    public static func isTrackable(airDate: CivilDate?, today: CivilDate) -> Bool {
        guard let airDate else { return true }
        return airDate <= today
    }

    public static func isFuture(airDate: CivilDate?, today: CivilDate) -> Bool {
        guard let airDate else { return false }
        return airDate > today
    }
}

/// Coverage classification for a single season, independent of cache freshness (R-07 / DOMAIN-PROGRESS-002).
public enum SeasonCoverageStatus: Hashable, Sendable {
    /// No stored episodes and no explicit known-empty evidence (including declared count 0 without `isKnownEmpty`).
    case unknown
    /// Stored episodes exist, but declared count is missing or does not match the stored episode count.
    case partial
    /// Positive declared episode count matches the exact stored episode count.
    case complete
    /// Declared count is 0 with explicit `isKnownEmpty == true` and 0 stored episodes.
    case knownEmpty

    public var isComplete: Bool {
        self == .complete || self == .knownEmpty
    }

    /// Watched episodes the provider has withdrawn stay stored, so a watched surplus does not reduce coverage.
    public init(declared: SeasonCoverage?, storedEpisodeCount: Int, watchedEpisodeCount: Int = 0) {
        let surplus = max(0, storedEpisodeCount - Int(declared?.declaredEpisodeCount ?? 0))
        let currentEpisodeCount = watchedEpisodeCount >= surplus ? storedEpisodeCount - surplus : storedEpisodeCount
        if let declared, declared.isKnownEmpty, storedEpisodeCount == 0 {
            self = .knownEmpty
        } else if let declared, declared.hasCompleteCoverage(storedEpisodeCount: currentEpisodeCount) {
            self = .complete
        } else {
            self = storedEpisodeCount == 0 ? .unknown : .partial
        }
    }
}

/// Pure per-episode input for season and series progress evaluation.
public struct EpisodeProgressInput: Hashable, Sendable {
    public let airDate: CivilDate?
    public let isWatched: Bool

    public init(airDate: CivilDate?, isWatched: Bool) {
        self.airDate = airDate
        self.isWatched = isWatched
    }
}

/// Pure per-season input for coverage, completion, and tracking-status evaluation.
public struct SeasonProgressInput: Hashable, Sendable {
    public let seasonNumber: SeasonNumber
    public let declaredCoverage: SeasonCoverage?
    public let episodes: [EpisodeProgressInput]

    public init(
        seasonNumber: SeasonNumber,
        declaredCoverage: SeasonCoverage?,
        episodes: [EpisodeProgressInput]
    ) {
        self.seasonNumber = seasonNumber
        self.declaredCoverage = declaredCoverage
        self.episodes = episodes
    }
}

/// Derived coverage and episode progress summary for a single season at a specific civil day.
public struct SeasonProgressSummary: Hashable, Sendable {
    public let seasonNumber: SeasonNumber
    public let declaredEpisodeCount: Int32?
    public let isKnownEmpty: Bool
    public let storedEpisodeCount: Int
    public let coverageStatus: SeasonCoverageStatus
    public let futureEpisodeCount: Int
    public let trackableEpisodeCount: Int
    /// Total stored episodes with a watched record, including any previously-watched future-dated episodes.
    public let watchedEpisodeCount: Int
    /// Stored episodes that are currently trackable (`airDate == nil || airDate <= today`) and watched.
    public let watchedTrackableEpisodeCount: Int
    /// Previously-watched stored episodes whose current `airDate > today`.
    public let watchedFutureEpisodeCount: Int

    public var isSpecial: Bool { seasonNumber.value == 0 }
    public var hasCompleteCoverage: Bool { coverageStatus.isComplete }

    public init(
        seasonNumber: SeasonNumber,
        declaredEpisodeCount: Int32?,
        isKnownEmpty: Bool,
        storedEpisodeCount: Int,
        coverageStatus: SeasonCoverageStatus,
        futureEpisodeCount: Int,
        trackableEpisodeCount: Int,
        watchedEpisodeCount: Int,
        watchedTrackableEpisodeCount: Int,
        watchedFutureEpisodeCount: Int
    ) {
        self.seasonNumber = seasonNumber
        self.declaredEpisodeCount = declaredEpisodeCount
        self.isKnownEmpty = isKnownEmpty
        self.storedEpisodeCount = storedEpisodeCount
        self.coverageStatus = coverageStatus
        self.futureEpisodeCount = futureEpisodeCount
        self.trackableEpisodeCount = trackableEpisodeCount
        self.watchedEpisodeCount = watchedEpisodeCount
        self.watchedTrackableEpisodeCount = watchedTrackableEpisodeCount
        self.watchedFutureEpisodeCount = watchedFutureEpisodeCount
    }
}

/// Derived collection shelf status for a library-member TV series (DOMAIN-LIB-003).
/// Series outside the library have `nil` tracking status.
public enum SeriesTrackingStatus: String, Hashable, Sendable {
    case watchLater
    case watching
    case watched
    case abandoned
}

/// Pure derived series coverage, completion, and tracking-status projection at a given civil day.
/// Keeps current derived completion (`isDerivedComplete`) strictly separate from historical completion
/// evidence (`historicalCompletion`).
public struct SeriesProgressEvaluation: Hashable, Sendable {
    public let regularSeasons: [SeasonProgressSummary]
    public let specialSeason: SeasonProgressSummary?

    /// Total declared episodes across known regular seasons when every regular season has a declared count; `nil` otherwise.
    public let declaredRegularEpisodeCount: Int?
    public let storedRegularEpisodeCount: Int
    public let futureRegularEpisodeCount: Int
    public let trackableRegularEpisodeCount: Int
    /// Total watched regular episodes (including any previously-watched future-dated regular episodes).
    public let watchedRegularEpisodeCount: Int
    /// Watched regular episodes that are currently trackable (`airDate == nil || airDate <= today`).
    public let watchedTrackableRegularEpisodeCount: Int
    /// Previously-watched regular episodes whose current `airDate > today`.
    public let watchedFutureRegularEpisodeCount: Int

    public let storedSpecialEpisodeCount: Int
    public let futureSpecialEpisodeCount: Int
    public let trackableSpecialEpisodeCount: Int
    public let watchedSpecialEpisodeCount: Int

    /// True when at least one regular season is known and every known regular season has complete coverage
    /// (stored count matches positive declared count, or declared count is 0 with explicit `isKnownEmpty == true`).
    public let hasSufficientCoverage: Bool
    /// True when `hasSufficientCoverage`, `trackableRegularEpisodeCount >= 1`, and all trackable regular episodes are watched.
    public let isDerivedComplete: Bool

    /// Persisted historical completion evidence, preserved independently of derived status.
    public let historicalCompletion: SeriesCompletion?
    public let isInLibrary: Bool
    public let isAbandoned: Bool
    /// Derived shelf status per DOMAIN-LIB-003 precedence (`nil` when outside library).
    public let trackingStatus: SeriesTrackingStatus?

    public init(
        regularSeasons: [SeasonProgressSummary],
        specialSeason: SeasonProgressSummary?,
        declaredRegularEpisodeCount: Int?,
        storedRegularEpisodeCount: Int,
        futureRegularEpisodeCount: Int,
        trackableRegularEpisodeCount: Int,
        watchedRegularEpisodeCount: Int,
        watchedTrackableRegularEpisodeCount: Int,
        watchedFutureRegularEpisodeCount: Int,
        storedSpecialEpisodeCount: Int,
        futureSpecialEpisodeCount: Int,
        trackableSpecialEpisodeCount: Int,
        watchedSpecialEpisodeCount: Int,
        hasSufficientCoverage: Bool,
        isDerivedComplete: Bool,
        historicalCompletion: SeriesCompletion?,
        isInLibrary: Bool,
        isAbandoned: Bool,
        trackingStatus: SeriesTrackingStatus?
    ) {
        self.regularSeasons = regularSeasons
        self.specialSeason = specialSeason
        self.declaredRegularEpisodeCount = declaredRegularEpisodeCount
        self.storedRegularEpisodeCount = storedRegularEpisodeCount
        self.futureRegularEpisodeCount = futureRegularEpisodeCount
        self.trackableRegularEpisodeCount = trackableRegularEpisodeCount
        self.watchedRegularEpisodeCount = watchedRegularEpisodeCount
        self.watchedTrackableRegularEpisodeCount = watchedTrackableRegularEpisodeCount
        self.watchedFutureRegularEpisodeCount = watchedFutureRegularEpisodeCount
        self.storedSpecialEpisodeCount = storedSpecialEpisodeCount
        self.futureSpecialEpisodeCount = futureSpecialEpisodeCount
        self.trackableSpecialEpisodeCount = trackableSpecialEpisodeCount
        self.watchedSpecialEpisodeCount = watchedSpecialEpisodeCount
        self.hasSufficientCoverage = hasSufficientCoverage
        self.isDerivedComplete = isDerivedComplete
        self.historicalCompletion = historicalCompletion
        self.isInLibrary = isInLibrary
        self.isAbandoned = isAbandoned
        self.trackingStatus = trackingStatus
    }
}

/// Pure reusable domain policy for season coverage, series completion, and DOMAIN-LIB-003 status precedence.
public enum SeriesProgressPolicy {
    public static func evaluateSeason(_ input: SeasonProgressInput, today: CivilDate) -> SeasonProgressSummary {
        let storedCount = input.episodes.count
        var futureCount = 0
        var trackableCount = 0
        var watchedCount = 0
        var watchedTrackableCount = 0
        var watchedFutureCount = 0

        for episode in input.episodes {
            let isFuture = EpisodeTrackabilityPolicy.isFuture(airDate: episode.airDate, today: today)
            if isFuture {
                futureCount += 1
            } else {
                trackableCount += 1
            }
            if episode.isWatched {
                watchedCount += 1
                if isFuture {
                    watchedFutureCount += 1
                } else {
                    watchedTrackableCount += 1
                }
            }
        }

        return summarizeSeason(
            seasonNumber: input.seasonNumber,
            declaredCoverage: input.declaredCoverage,
            storedEpisodeCount: storedCount,
            futureEpisodeCount: futureCount,
            trackableEpisodeCount: trackableCount,
            watchedEpisodeCount: watchedCount,
            watchedTrackableEpisodeCount: watchedTrackableCount,
            watchedFutureEpisodeCount: watchedFutureCount
        )
    }

    public static func summarizeSeason(
        seasonNumber: SeasonNumber,
        declaredCoverage: SeasonCoverage?,
        storedEpisodeCount: Int,
        futureEpisodeCount: Int,
        trackableEpisodeCount: Int,
        watchedEpisodeCount: Int,
        watchedTrackableEpisodeCount: Int,
        watchedFutureEpisodeCount: Int
    ) -> SeasonProgressSummary {
        let coverageStatus = SeasonCoverageStatus(
            declared: declaredCoverage,
            storedEpisodeCount: storedEpisodeCount,
            watchedEpisodeCount: watchedEpisodeCount
        )

        return SeasonProgressSummary(
            seasonNumber: seasonNumber,
            declaredEpisodeCount: declaredCoverage?.declaredEpisodeCount,
            isKnownEmpty: declaredCoverage?.isKnownEmpty ?? false,
            storedEpisodeCount: storedEpisodeCount,
            coverageStatus: coverageStatus,
            futureEpisodeCount: futureEpisodeCount,
            trackableEpisodeCount: trackableEpisodeCount,
            watchedEpisodeCount: watchedEpisodeCount,
            watchedTrackableEpisodeCount: watchedTrackableEpisodeCount,
            watchedFutureEpisodeCount: watchedFutureEpisodeCount
        )
    }

    public static func evaluateSeries(
        seasons: [SeasonProgressInput],
        isInLibrary: Bool,
        isAbandoned: Bool,
        historicalCompletion: SeriesCompletion?,
        today: CivilDate
    ) -> SeriesProgressEvaluation {
        let summaries = seasons
            .sorted { $0.seasonNumber < $1.seasonNumber }
            .map { evaluateSeason($0, today: today) }
        return evaluateSeries(
            seasonSummaries: summaries,
            isInLibrary: isInLibrary,
            isAbandoned: isAbandoned,
            historicalCompletion: historicalCompletion
        )
    }

    public static func evaluateSeries(
        seasonSummaries: [SeasonProgressSummary],
        isInLibrary: Bool,
        isAbandoned: Bool,
        historicalCompletion: SeriesCompletion?
    ) -> SeriesProgressEvaluation {
        let summaries = seasonSummaries.sorted { $0.seasonNumber < $1.seasonNumber }

        let specialSeason = summaries.first(where: \.isSpecial)
        let regularSeasons = summaries.filter { !$0.isSpecial }

        var allRegularDeclared = !regularSeasons.isEmpty
        var declaredSum = 0
        var storedRegular = 0
        var futureRegular = 0
        var trackableRegular = 0
        var watchedRegular = 0
        var watchedTrackableRegular = 0
        var watchedFutureRegular = 0

        for season in regularSeasons {
            if let declared = season.declaredEpisodeCount {
                declaredSum += Int(declared)
            } else {
                allRegularDeclared = false
            }
            storedRegular += season.storedEpisodeCount
            futureRegular += season.futureEpisodeCount
            trackableRegular += season.trackableEpisodeCount
            watchedRegular += season.watchedEpisodeCount
            watchedTrackableRegular += season.watchedTrackableEpisodeCount
            watchedFutureRegular += season.watchedFutureEpisodeCount
        }

        let hasSufficientCoverage = !regularSeasons.isEmpty && regularSeasons.allSatisfy(\.hasCompleteCoverage)
        let isDerivedComplete = hasSufficientCoverage
            && trackableRegular > 0
            && watchedTrackableRegular == trackableRegular

        // DOMAIN-LIB-003 tracking-state precedence:
        // 1. Outside library: nil
        // 2. Abandonment override: .abandoned
        // 3. Zero watched regular episodes: .watchLater
        // 4. Sufficient coverage + >=1 trackable regular episode + all trackable regular episodes watched: .watched
        // 5. Otherwise: .watching
        let trackingStatus: SeriesTrackingStatus?
        if !isInLibrary {
            trackingStatus = nil
        } else if isAbandoned {
            trackingStatus = .abandoned
        } else if watchedRegular == 0 {
            trackingStatus = .watchLater
        } else if isDerivedComplete {
            trackingStatus = .watched
        } else {
            trackingStatus = .watching
        }

        return SeriesProgressEvaluation(
            regularSeasons: regularSeasons,
            specialSeason: specialSeason,
            declaredRegularEpisodeCount: allRegularDeclared ? declaredSum : nil,
            storedRegularEpisodeCount: storedRegular,
            futureRegularEpisodeCount: futureRegular,
            trackableRegularEpisodeCount: trackableRegular,
            watchedRegularEpisodeCount: watchedRegular,
            watchedTrackableRegularEpisodeCount: watchedTrackableRegular,
            watchedFutureRegularEpisodeCount: watchedFutureRegular,
            storedSpecialEpisodeCount: specialSeason?.storedEpisodeCount ?? 0,
            futureSpecialEpisodeCount: specialSeason?.futureEpisodeCount ?? 0,
            trackableSpecialEpisodeCount: specialSeason?.trackableEpisodeCount ?? 0,
            watchedSpecialEpisodeCount: specialSeason?.watchedEpisodeCount ?? 0,
            hasSufficientCoverage: hasSufficientCoverage,
            isDerivedComplete: isDerivedComplete,
            historicalCompletion: historicalCompletion,
            isInLibrary: isInLibrary,
            isAbandoned: isInLibrary && isAbandoned,
            trackingStatus: trackingStatus
        )
    }
}

/// Snapshot projection of one episode and its current tracking/viewing status.
public struct EpisodeProgressEntry: Hashable, Sendable {
    public let localID: EpisodeLocalID
    public let reference: EpisodeReference
    public let seasonReference: SeasonReference
    public let seasonNumber: SeasonNumber
    public let episodeNumber: EpisodeNumber
    public let title: ExactText
    public let airDate: CivilDate?
    public let viewing: EpisodeViewing?
    public let isTrackable: Bool
    public let isFuture: Bool

    public var isWatched: Bool { viewing != nil }

    public init(
        localID: EpisodeLocalID,
        reference: EpisodeReference,
        seasonReference: SeasonReference,
        seasonNumber: SeasonNumber,
        episodeNumber: EpisodeNumber,
        title: ExactText,
        airDate: CivilDate?,
        viewing: EpisodeViewing?,
        isTrackable: Bool,
        isFuture: Bool
    ) {
        self.localID = localID
        self.reference = reference
        self.seasonReference = seasonReference
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.title = title
        self.airDate = airDate
        self.viewing = viewing
        self.isTrackable = isTrackable
        self.isFuture = isFuture
    }
}

/// Snapshot projection of one season's coverage, counts, and ordered episode progress.
public struct SeasonProgressSnapshot: Hashable, Sendable {
    public let localID: SeasonLocalID
    public let reference: SeasonReference
    public let seriesLocalID: MediaLocalID
    public let seriesReference: MediaReference
    public let summary: SeasonProgressSummary
    public let episodes: [EpisodeProgressEntry]
    public let evaluatedOn: CivilDate

    public init(
        localID: SeasonLocalID,
        reference: SeasonReference,
        seriesLocalID: MediaLocalID,
        seriesReference: MediaReference,
        summary: SeasonProgressSummary,
        episodes: [EpisodeProgressEntry],
        evaluatedOn: CivilDate
    ) {
        self.localID = localID
        self.reference = reference
        self.seriesLocalID = seriesLocalID
        self.seriesReference = seriesReference
        self.summary = summary
        self.episodes = episodes
        self.evaluatedOn = evaluatedOn
    }
}

/// Snapshot projection of a series' coverage, derived completion, historical completion, and tracking status.
public struct SeriesProgressSnapshot: Hashable, Sendable {
    public let localID: MediaLocalID
    public let primaryReference: MediaReference
    public let evaluation: SeriesProgressEvaluation
    public let evaluatedOn: CivilDate

    public init(
        localID: MediaLocalID,
        primaryReference: MediaReference,
        evaluation: SeriesProgressEvaluation,
        evaluatedOn: CivilDate
    ) {
        self.localID = localID
        self.primaryReference = primaryReference
        self.evaluation = evaluation
        self.evaluatedOn = evaluatedOn
    }
}

/// Outcome of bulk marking eligible stored episodes (season bulk mark or mark-previous).
public struct BulkEpisodeMarkResult: Hashable, Sendable {
    public let markedCount: Int
    public let sampledAt: PortableInstant
    public let markedEpisodes: [EpisodeReference]
    public let seriesCompletion: SeriesCompletion?

    public init(
        markedCount: Int,
        sampledAt: PortableInstant,
        markedEpisodes: [EpisodeReference],
        seriesCompletion: SeriesCompletion?
    ) {
        self.markedCount = markedCount
        self.sampledAt = sampledAt
        self.markedEpisodes = markedEpisodes
        self.seriesCompletion = seriesCompletion
    }
}

/// Reusable domain authorization token for conditional Undo of a single newly inserted episode mark (R-13).
public struct EpisodeMarkUndoToken: Hashable, Sendable {
    public let episode: EpisodeReference
    public let watchedAt: PortableInstant
    public let restoreGeneration: Int64
    public let mutationRevision: Int64
    public let priorSeriesCompletion: SeriesCompletion?

    public init(
        episode: EpisodeReference,
        watchedAt: PortableInstant,
        restoreGeneration: Int64,
        mutationRevision: Int64,
        priorSeriesCompletion: SeriesCompletion? = nil
    ) {
        self.episode = episode
        self.watchedAt = watchedAt
        self.restoreGeneration = restoreGeneration
        self.mutationRevision = mutationRevision
        self.priorSeriesCompletion = priorSeriesCompletion
    }
}

/// Result of marking a single episode watched.
/// `undoToken` is issued ONLY when `didInsert == true` (never for an already-watched repeat mark).
public struct EpisodeMarkResult: Hashable, Sendable {
    public let viewing: EpisodeViewing
    public let didInsert: Bool
    public let undoToken: EpisodeMarkUndoToken?

    public init(
        viewing: EpisodeViewing,
        didInsert: Bool,
        undoToken: EpisodeMarkUndoToken?
    ) {
        self.viewing = viewing
        self.didInsert = didInsert
        self.undoToken = undoToken
    }
}

/// Specific reason why a conditional Undo was rejected without modifying persisted state.
public enum EpisodeUndoRejectionReason: Hashable, Sendable {
    case staleRestoreGeneration(expected: Int64, actual: Int64)
    case staleMutationRevision(expected: Int64, actual: Int64)
    case episodeNotFound
    case viewingMissing
    case watchedInstantMismatch(expected: PortableInstant, actual: PortableInstant)
}

/// Atomic outcome of attempting a conditional episode mark Undo.
public enum EpisodeUndoOutcome: Hashable, Sendable {
    case undone(episode: EpisodeReference, removedWatchedAt: PortableInstant)
    case rejected(EpisodeUndoRejectionReason)
}
