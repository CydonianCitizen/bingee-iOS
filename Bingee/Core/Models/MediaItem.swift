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

extension MediaItem {
    /// Portable title metadata can exist independently of any library or viewing facts.
    public struct PortableMetadata: Hashable, Sendable {
        public let aliases: MediaAliases
        public let title: ExactText
        public let originalTitle: ExactText?
        public let overview: ExactText?
        public let posterURL: ExactText?
        public let releaseDate: CivilDate?
        public let releaseYear: Int?
        public let runtime: RuntimeMinutes?
        public let genres: [GenreLabel]

        public init?(
            aliases: MediaAliases,
            title: ExactText,
            originalTitle: ExactText? = nil,
            overview: ExactText? = nil,
            posterURL: ExactText? = nil,
            releaseDate: CivilDate? = nil,
            releaseYear: Int? = nil,
            runtime: RuntimeMinutes? = nil,
            genres: [GenreLabel] = []
        ) {
            guard title.isPortableLabel, (originalTitle?.utf16Count ?? 0) <= 8192,
                  (overview?.utf16Count ?? 0) <= 8192, (posterURL?.utf16Count ?? 0) <= 2048,
                  genres.count <= 100,
                  releaseYear == nil || (releaseDate == nil && (1...9999).contains(releaseYear!))
            else { return nil }
            self.aliases = aliases
            self.title = title
            self.originalTitle = originalTitle
            self.overview = overview
            self.posterURL = posterURL
            self.releaseDate = releaseDate
            self.releaseYear = releaseYear
            self.runtime = runtime
            self.genres = genres
        }
    }
}
