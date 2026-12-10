public struct RuntimeMinutes: Hashable, Sendable {
    public let value: Int32

    public init?(_ value: Int32) {
        guard value > 0 else { return nil }
        self.value = value
    }
}

public struct GenreIdentity: Hashable, Sendable {
    public let provider: ExternalProvider
    public let id: Int64

    public init?(provider: ExternalProvider, id: Int64) {
        guard id > 0 else { return nil }
        self.provider = provider
        self.id = id
    }
}

public struct GenreLabel: Hashable, Sendable {
    public let name: ExactText
    public let identity: GenreIdentity?

    public init?(name: ExactText, identity: GenreIdentity?) {
        guard name.isPortableLabel else { return nil }
        self.name = name
        self.identity = identity
    }
}

public struct LibraryMembership: Hashable, Sendable {
    public let addedAt: PortableInstant

    public init(addedAt: PortableInstant) {
        self.addedAt = addedAt
    }
}

/// A present favorite may have an unknown time in older data.
public struct Favorite: Hashable, Sendable {
    public let addedAt: PortableInstant?

    public init(addedAt: PortableInstant?) {
        self.addedAt = addedAt
    }
}

public struct PersonalRating: Hashable, Sendable {
    public let value: Int32
    public let ratedAt: PortableInstant
    public let updatedAt: PortableInstant

    public init?(value: Int32, ratedAt: PortableInstant, updatedAt: PortableInstant) {
        guard (1...10).contains(value), ratedAt <= updatedAt else { return nil }
        self.value = value
        self.ratedAt = ratedAt
        self.updatedAt = updatedAt
    }
}

public struct MovieViewing: Hashable, Sendable {
    public let watchedAt: PortableInstant
    public let watchedDate: CivilDate?

    public init(watchedAt: PortableInstant, watchedDate: CivilDate? = nil) {
        self.watchedAt = watchedAt
        self.watchedDate = watchedDate
    }
}

public struct EpisodeViewing: Hashable, Sendable {
    public let watchedAt: PortableInstant

    public init(watchedAt: PortableInstant) {
        self.watchedAt = watchedAt
    }
}

/// Historical completion remains independent of current season coverage and membership.
public struct SeriesCompletion: Hashable, Sendable {
    public let completedAt: PortableInstant
    public let watchedDate: CivilDate?

    public init(completedAt: PortableInstant, watchedDate: CivilDate? = nil) {
        self.completedAt = completedAt
        self.watchedDate = watchedDate
    }
}

public struct SeasonCoverage: Hashable, Sendable {
    public let declaredEpisodeCount: Int32
    public let isKnownEmpty: Bool

    public init?(declaredEpisodeCount: Int32, isKnownEmpty: Bool = false) {
        guard declaredEpisodeCount >= 0, !isKnownEmpty || declaredEpisodeCount == 0 else { return nil }
        self.declaredEpisodeCount = declaredEpisodeCount
        self.isKnownEmpty = isKnownEmpty
    }

    public func hasCompleteCoverage(storedEpisodeCount: Int) -> Bool {
        storedEpisodeCount == Int(declaredEpisodeCount) && (declaredEpisodeCount > 0 || isKnownEmpty)
    }
}
