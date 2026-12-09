import Foundation

public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case movie
    case tvSeries
}

public enum WatchStatus: String, Codable, Sendable, CaseIterable {
    case planned
    case watching
    case completed
}

/// Immutable domain model exposed to Feature UI and Domain use cases.
/// Persistence entities (`Data/`) and TMDB DTOs never cross into `Features/`.
public struct MediaItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: MediaKind
    public let title: String
    public let releaseYear: Int?
    public let status: WatchStatus
    public let personalRating: Int?
    public let updatedAt: Date

    public init(
        id: String,
        kind: MediaKind,
        title: String,
        releaseYear: Int? = nil,
        status: WatchStatus = .planned,
        personalRating: Int? = nil,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.releaseYear = releaseYear
        self.status = status
        self.personalRating = personalRating
        self.updatedAt = updatedAt
    }
}
