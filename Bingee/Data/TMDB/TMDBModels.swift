import Foundation

/// Approved TMDB image sizes matching BACKUP-002 / `TMDBArtworkPolicy`.
enum TMDBArtworkSize: String, CaseIterable, Sendable {
    case w300
    case w342
    case w500
    case w780
}

enum TMDBPaginationLimits {
    static let minPage = 1
    static let maxPage = 500

    static func clampRequestedPage(_ page: Int) -> Int {
        min(max(page, minPage), maxPage)
    }

    static func clampTotalPages(_ totalPages: Int) -> Int {
        min(max(totalPages, 0), maxPage)
    }
}

/// Validates a relative TMDB artwork path (e.g. `"/abc123.jpg"`) into an approved BACKUP-002 URL.
enum TMDBArtworkURLBuilder {
    static func build(path: String?, size: TMDBArtworkSize) -> ExactText? {
        guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("/")
        else {
            return nil
        }
        let filename = String(raw.dropFirst())
        guard !filename.isEmpty,
              filename != ".",
              filename != "..",
              !filename.contains(".."),
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains("?"),
              !filename.contains("#")
        else {
            return nil
        }
        let candidate = ExactText("https://image.tmdb.org/t/p/\(size.rawValue)/\(filename)")
        switch TMDBArtworkPolicy.evaluate(candidate) {
        case .retained(let url):
            return url
        case .absent, .strippedUnsupported, .oversized:
            return nil
        }
    }
}

/// Domain-level TMDB search or discover item mapped from provider DTOs.
struct TMDBSearchResultItem: Identifiable, Hashable, Sendable {
    var id: MediaReference { reference }

    let reference: MediaReference
    let metadata: MediaItem.PortableMetadata
    let backdropURL: ExactText?
    let originalLanguage: String?
    let genreIDs: [Int64]

    var kind: MediaKind { reference.kind }
    var title: ExactText { metadata.title }
    var originalTitle: ExactText? { metadata.originalTitle }
    var overview: ExactText? { metadata.overview }
    var posterURL: ExactText? { metadata.posterURL }
    var releaseDate: CivilDate? { metadata.releaseDate }
}

/// Domain-level paginated search/discover response with provider-order-preserving deduplication.
struct TMDBPagedResults: Equatable, Sendable {
    let page: Int
    let totalPages: Int
    let totalResults: Int
    let results: [TMDBSearchResultItem]

    var effectiveTotalPages: Int {
        TMDBPaginationLimits.clampTotalPages(totalPages)
    }

    var hasNextPage: Bool {
        page < effectiveTotalPages && page < TMDBPaginationLimits.maxPage
    }
}

/// Domain-level movie detail payload mapped from `GET /3/movie/{movie_id}`.
struct TMDBMovieDetails: Equatable, Sendable {
    let reference: MediaReference
    let metadata: MediaItem.PortableMetadata
    let productionStatus: ProductionStatus
    let backdropURL: ExactText?
    let originalLanguage: String?
    var clearReleaseDate = false
}

/// Domain-level season summary mapped from `GET /3/tv/{series_id}`.
struct TMDBSeasonSummary: Equatable, Sendable {
    let identity: SeasonIdentity
    let metadata: PortableStore.SeasonMetadata
    let declaredEpisodeCount: Int32?
    var retainDate = false

    func toSeasonResponse() -> SeasonResponse {
        SeasonResponse(
            identity: identity,
            metadata: metadata,
            declared: declaredEpisodeCount,
            episodes: nil, retainDate: retainDate
        )
    }
}

/// Domain-level series detail payload mapped from `GET /3/tv/{series_id}`.
struct TMDBSeriesDetails: Equatable, Sendable {
    let reference: MediaReference
    let metadata: MediaItem.PortableMetadata
    let productionStatus: ProductionStatus
    let backdropURL: ExactText?
    let originalLanguage: String?
    let numberOfSeasons: Int32?
    let numberOfEpisodes: Int32?
    let seasons: [TMDBSeasonSummary]
}

/// Domain-level episode detail payload mapped from `GET /3/tv/{series_id}/season/{season_number}`.
struct TMDBEpisodeDetails: Equatable, Sendable {
    let identity: EpisodeIdentity
    let metadata: PortableStore.EpisodeMetadata

    var retainDate = false

    func toEpisodeResponse() -> EpisodeResponse {
        EpisodeResponse(identity: identity, metadata: metadata, retainDate: retainDate)
    }
}

/// Explicitly preserves missing `"episodes"` key vs explicit `null` vs explicit JSON array (R-07).
enum TMDBEpisodeListPresence: Equatable, Sendable {
    case missing
    case nullValue
    case present([TMDBEpisodeDetails])

    var isExplicitlyEmpty: Bool {
        if case .present(let items) = self { return items.isEmpty }
        return false
    }

    var episodesOrNil: [TMDBEpisodeDetails]? {
        if case .present(let items) = self { return items }
        return nil
    }
}

/// Domain-level season detail payload mapped from `GET /3/tv/{series_id}/season/{season_number}`.
struct TMDBSeasonDetails: Equatable, Sendable {
    let identity: SeasonIdentity
    let metadata: PortableStore.SeasonMetadata
    let episodeList: TMDBEpisodeListPresence
    var retainDate = false

    /// Converts into M2.4 `SeasonResponse`, preserving `nil` for missing/null episode arrays
    /// so known-empty evidence can only be established by an explicit `[]` array (R-07).
    func toSeasonResponse(declaredCount: Int32? = nil) -> SeasonResponse {
        let mappedEpisodes: [EpisodeResponse]? = switch episodeList {
        case .missing, .nullValue:
            nil
        case .present(let episodes):
            episodes.map { $0.toEpisodeResponse() }
        }
        return SeasonResponse(
            identity: identity,
            metadata: metadata,
            declared: declaredCount,
            episodes: mappedEpisodes, retainDate: retainDate
        )
    }
}
