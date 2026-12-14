import Foundation

/// Typed domain errors for M2 offline library, favorites, ratings, movie, and series/episode tracking operations.
public enum PersonalTrackingError: Error, Equatable, Sendable {
    case unsupportedProvider(ExternalProvider)
    case titleNotFound(MediaReference)
    case seasonNotFound(SeasonReference)
    case episodeNotFound(EpisodeReference)
    case episodeNotWatched(EpisodeReference)
    case conflictingMediaIdentity
    case invalidMediaKind(expected: MediaKind, actual: MediaKind)
    case invalidMetadata
    case invalidRating(Int32)
    case missingReleaseDate
    case watchedDateBeforeReleaseDate(date: CivilDate, releaseDate: CivilDate)
    case watchedDateBeforeAirDate(date: CivilDate, airDate: CivilDate)
    case watchedDateInFuture(date: CivilDate, today: CivilDate)
    case futureEpisodeNotTrackable(airDate: CivilDate, today: CivilDate)
    case unresolvableEpisodeLocalDate(date: CivilDate)
    case staleEpisodeWatchedInstant(expected: PortableInstant, actual: PortableInstant)
    case seriesCompletionNotFound(MediaReference)
    case libraryMembershipRequired(MediaReference)
    case clockOutOfCivilDateRange
}

/// Domain-level manual viewing/completion date choices for movies and completed series (DOMAIN-PROGRESS-003/004).
public enum MovieWatchedDateSelection: Hashable, Sendable {
    case today
    case releaseDate
    case custom(CivilDate)

    /// Resolves and validates the selected civil date against known `releaseDate` and local `today`.
    public func resolve(releaseDate: CivilDate?, today: CivilDate) throws -> CivilDate {
        let candidate: CivilDate
        switch self {
        case .today:
            candidate = today
        case .releaseDate:
            guard let releaseDate else {
                throw PersonalTrackingError.missingReleaseDate
            }
            candidate = releaseDate
        case .custom(let date):
            candidate = date
        }

        if candidate > today {
            throw PersonalTrackingError.watchedDateInFuture(date: candidate, today: today)
        }
        if let releaseDate, candidate < releaseDate {
            throw PersonalTrackingError.watchedDateBeforeReleaseDate(date: candidate, releaseDate: releaseDate)
        }
        return candidate
    }
}

/// Manual completion civil-date choices for an existing series completion record (DOMAIN-PROGRESS-003/004).
public typealias SeriesCompletionDateSelection = MovieWatchedDateSelection

/// Summary projection of a library member ordered by recency and stable identity.
public struct LibraryMemberEntry: Hashable, Sendable {
    public let localID: MediaLocalID
    public let primaryReference: MediaReference
    public let title: ExactText
    public let membership: LibraryMembership

    public init(
        localID: MediaLocalID,
        primaryReference: MediaReference,
        title: ExactText,
        membership: LibraryMembership
    ) {
        self.localID = localID
        self.primaryReference = primaryReference
        self.title = title
        self.membership = membership
    }
}

/// Summary projection of an independent favorite ordered per DOMAIN-LIB-002.
public struct FavoriteEntry: Hashable, Sendable {
    public let localID: MediaLocalID
    public let primaryReference: MediaReference
    public let title: ExactText
    public let favorite: Favorite

    public init(
        localID: MediaLocalID,
        primaryReference: MediaReference,
        title: ExactText,
        favorite: Favorite
    ) {
        self.localID = localID
        self.primaryReference = primaryReference
        self.title = title
        self.favorite = favorite
    }

    /// DOMAIN-LIB-002: known newest first, then unknown timestamp, then case-folded title and stable identity.
    public static func domainOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        switch (lhs.favorite.addedAt, rhs.favorite.addedAt) {
        case (let lhsAdded?, let rhsAdded?) where lhsAdded != rhsAdded:
            return lhsAdded > rhsAdded
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            let lhsFolded = lhs.title.string.lowercased()
            let rhsFolded = rhs.title.string.lowercased()
            if lhsFolded != rhsFolded { return lhsFolded < rhsFolded }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            if lhs.primaryReference != rhs.primaryReference { return lhs.primaryReference < rhs.primaryReference }
            return lhs.localID.value < rhs.localID.value
        }
    }
}

public extension PortableInstant {
    /// Projects this exact instant into a proleptic Gregorian civil date in `timeZone`
    /// without rounding sub-second nanoseconds through `Foundation.Date`.
    func civilDate(in timeZone: TimeZone) -> CivilDate? {
        let offset = Int64(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(epochSeconds))))
        let (localSeconds, overflow) = epochSeconds.addingReportingOverflow(offset)
        guard !overflow else { return nil }
        return CivilDate(epochDay: GregorianDate.floorDivide(localSeconds, by: GregorianDate.secondsPerDay))
    }
}
