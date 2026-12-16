import Foundation

// MARK: - Internal Wire DTOs (Strictly Confined to Data/TMDB/)

private struct TMDBPagedDTO<Item: Decodable>: Decodable {
    let page: Int?
    let totalPages: Int?
    let totalResults: Int?
    let results: [Item]?

    private enum CodingKeys: String, CodingKey {
        case page
        case totalPages = "total_pages"
        case totalResults = "total_results"
        case results
    }
}

private struct TMDBMovieSummaryDTO: Decodable {
    let id: Int64?
    let title: String?
    let originalTitle: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let originalLanguage: String?
    let genreIDs: [Int64]?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case originalTitle = "original_title"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case originalLanguage = "original_language"
        case genreIDs = "genre_ids"
    }
}

private struct TMDBSeriesSummaryDTO: Decodable {
    let id: Int64?
    let name: String?
    let originalName: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let firstAirDate: String?
    let originalLanguage: String?
    let genreIDs: [Int64]?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case originalName = "original_name"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case firstAirDate = "first_air_date"
        case originalLanguage = "original_language"
        case genreIDs = "genre_ids"
    }
}

private struct TMDBGenreDTO: Decodable {
    let id: Int64?
    let name: String?
}

// A missing date retains local knowledge. An explicit null or empty date withdraws it.
private enum ProviderDate: Decodable {
    case omitted, clear, value(String)

    init(from decoder: any Decoder) throws {
        let field = try decoder.singleValueContainer()
        if field.decodeNil() { self = .clear; return }
        let text = try field.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        self = text.isEmpty ? .clear : (CivilDate(iso8601: text) == nil ? .omitted : .value(text))
    }

    var date: CivilDate? {
        if case .value(let text) = self { return CivilDate(iso8601: text) }
        return nil
    }
    var omitted: Bool { if case .omitted = self { return true }; return false }
    var clears: Bool { if case .clear = self { return true }; return false }
}

private extension KeyedDecodingContainer {
    func decode(_ type: ProviderDate.Type, forKey key: Key) throws -> ProviderDate {
        guard contains(key) else { return .omitted }
        return try ProviderDate(from: superDecoder(forKey: key))
    }
}

private struct TMDBMovieDetailsDTO: Decodable {
    let id: Int64?
    let title: String?
    let originalTitle: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: ProviderDate
    let runtime: Int32?
    let status: String?
    let originalLanguage: String?
    let genres: [TMDBGenreDTO]?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case originalTitle = "original_title"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case runtime
        case status
        case originalLanguage = "original_language"
        case genres
    }
}

private struct TMDBSeasonSummaryDTO: Decodable {
    let id: Int64?
    let seasonNumber: Int32?
    let name: String?
    let overview: String?
    let posterPath: String?
    let airDate: ProviderDate
    let episodeCount: Int32?

    private enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case name
        case overview
        case posterPath = "poster_path"
        case airDate = "air_date"
        case episodeCount = "episode_count"
    }
}

private struct TMDBSeriesDetailsDTO: Decodable {
    let id: Int64?
    let name: String?
    let originalName: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let firstAirDate: String?
    let status: String?
    let originalLanguage: String?
    let numberOfSeasons: Int32?
    let numberOfEpisodes: Int32?
    let genres: [TMDBGenreDTO]?
    let seasons: [TMDBSeasonSummaryDTO]?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case originalName = "original_name"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case firstAirDate = "first_air_date"
        case status
        case originalLanguage = "original_language"
        case numberOfSeasons = "number_of_seasons"
        case numberOfEpisodes = "number_of_episodes"
        case genres
        case seasons
    }
}

private struct TMDBEpisodeDTO: Decodable {
    let id: Int64?
    let seasonNumber: Int32?
    let episodeNumber: Int32?
    let name: String?
    let overview: String?
    let airDate: ProviderDate
    let runtime: Int32?
    let stillPath: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case name
        case overview
        case airDate = "air_date"
        case runtime
        case stillPath = "still_path"
    }
}

private enum RawEpisodeArrayField {
    case missing
    case nullValue
    case present([TMDBEpisodeDTO])
}

private struct TMDBSeasonDetailsDTO: Decodable {
    let id: Int64?
    let seasonNumber: Int32?
    let name: String?
    let overview: String?
    let posterPath: String?
    let airDate: ProviderDate
    let episodes: RawEpisodeArrayField

    private enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case name
        case overview
        case posterPath = "poster_path"
        case airDate = "air_date"
        case episodes
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(Int64.self, forKey: .id)
        self.seasonNumber = try container.decodeIfPresent(Int32.self, forKey: .seasonNumber)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.overview = try container.decodeIfPresent(String.self, forKey: .overview)
        self.posterPath = try container.decodeIfPresent(String.self, forKey: .posterPath)
        self.airDate = try container.decode(ProviderDate.self, forKey: .airDate)

        if !container.contains(.episodes) {
            self.episodes = .missing
        } else if try container.decodeNil(forKey: .episodes) {
            self.episodes = .nullValue
        } else {
            let decoded = try container.decode([TMDBEpisodeDTO].self, forKey: .episodes)
            self.episodes = .present(decoded)
        }
    }
}

// MARK: - Pure DTO-to-Domain Mappers

private enum TMDBMapper {
    static func positiveTMDBIdentifier(_ id: Int64?) -> ExternalIdentifier? {
        guard let id, id > 0 else { return nil }
        return ExternalIdentifier(provider: .tmdb, literal: String(id))
    }

    static func positiveTMDBID(from reference: MediaReference, expectedKind: MediaKind) throws -> Int64 {
        guard reference.kind == expectedKind,
              reference.identifier.provider == .tmdb,
              let id = Int64(reference.identifier.canonical.string),
              id > 0
        else {
            throw BingeeError.invalidRemoteResponse
        }
        return id
    }

    static func normalizeTitlePair(localized: String?, original: String?) -> (title: ExactText, originalTitle: ExactText?)? {
        let cleanLocalized = localized.flatMap { raw -> ExactText? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let exact = ExactText(trimmed)
            return exact.isPortableLabel ? exact : nil
        }
        let cleanOriginal = original.flatMap { raw -> ExactText? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let exact = ExactText(trimmed)
            return exact.isPortableLabel ? exact : nil
        }

        if let title = cleanLocalized {
            let distinctOriginal = (cleanOriginal != nil && cleanOriginal != title) ? cleanOriginal : nil
            return (title, distinctOriginal)
        }
        if let fallback = cleanOriginal {
            return (fallback, nil)
        }
        return nil
    }

    static func normalizeOptionalText(_ raw: String?) -> ExactText? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let exact = ExactText(trimmed)
        return exact.utf16Count <= 8192 ? exact : nil
    }

    static func normalizeEpisodeTitle(_ raw: String?) -> ExactText {
        guard let raw else { return ExactText("") }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let exact = ExactText(trimmed)
        return exact.utf16Count <= 8192 ? exact : ExactText("")
    }

    static func normalizeCivilDate(_ raw: String?) -> CivilDate? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CivilDate(iso8601: trimmed)
    }

    static func normalizeLanguageCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func normalizeRuntime(_ raw: Int32?) -> RuntimeMinutes? {
        raw.flatMap(RuntimeMinutes.init)
    }

    static func normalizeNonNegativeInt32(_ raw: Int32?) -> Int32? {
        guard let raw, raw >= 0 else { return nil }
        return raw
    }

    static func mapGenreIDs(_ raw: [Int64]?) -> [Int64] {
        guard let raw else { return [] }
        var seen = Set<Int64>()
        var result: [Int64] = []
        for id in raw where id > 0 {
            if seen.insert(id).inserted {
                result.append(id)
                if result.count == 100 { break }
            }
        }
        return result
    }

    static func mapGenres(_ raw: [TMDBGenreDTO]?) -> [GenreLabel] {
        guard let raw else { return [] }
        var seenIDs = Set<Int64>()
        var result: [GenreLabel] = []
        for dto in raw {
            guard let id = dto.id,
                  let identity = GenreIdentity(provider: .tmdb, id: id),
                  let rawName = dto.name
            else {
                continue
            }
            let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let label = GenreLabel(name: ExactText(trimmedName), identity: identity) else {
                continue
            }
            if seenIDs.insert(id).inserted {
                result.append(label)
                if result.count == 100 { break }
            }
        }
        return result
    }

    static func mapMovieSummary(_ dto: TMDBMovieSummaryDTO) -> TMDBSearchResultItem? {
        guard let identifier = positiveTMDBIdentifier(dto.id),
              let titles = normalizeTitlePair(localized: dto.title, original: dto.originalTitle)
        else {
            return nil
        }
        let reference = MediaReference(kind: .movie, identifier: identifier)
        guard let aliases = MediaAliases([reference]),
              let metadata = MediaItem.PortableMetadata(
                aliases: aliases,
                title: titles.title,
                originalTitle: titles.originalTitle,
                overview: normalizeOptionalText(dto.overview),
                posterURL: TMDBArtworkURLBuilder.build(path: dto.posterPath, size: .w500),
                releaseDate: normalizeCivilDate(dto.releaseDate),
                runtime: nil,
                genres: []
              )
        else {
            return nil
        }
        return TMDBSearchResultItem(
            reference: reference,
            metadata: metadata,
            backdropURL: TMDBArtworkURLBuilder.build(path: dto.backdropPath, size: .w780),
            originalLanguage: normalizeLanguageCode(dto.originalLanguage),
            genreIDs: mapGenreIDs(dto.genreIDs)
        )
    }

    static func mapSeriesSummary(_ dto: TMDBSeriesSummaryDTO) -> TMDBSearchResultItem? {
        guard let identifier = positiveTMDBIdentifier(dto.id),
              let titles = normalizeTitlePair(localized: dto.name, original: dto.originalName)
        else {
            return nil
        }
        let reference = MediaReference(kind: .tvSeries, identifier: identifier)
        guard let aliases = MediaAliases([reference]),
              let metadata = MediaItem.PortableMetadata(
                aliases: aliases,
                title: titles.title,
                originalTitle: titles.originalTitle,
                overview: normalizeOptionalText(dto.overview),
                posterURL: TMDBArtworkURLBuilder.build(path: dto.posterPath, size: .w500),
                releaseDate: normalizeCivilDate(dto.firstAirDate),
                runtime: nil,
                genres: []
              )
        else {
            return nil
        }
        return TMDBSearchResultItem(
            reference: reference,
            metadata: metadata,
            backdropURL: TMDBArtworkURLBuilder.build(path: dto.backdropPath, size: .w780),
            originalLanguage: normalizeLanguageCode(dto.originalLanguage),
            genreIDs: mapGenreIDs(dto.genreIDs)
        )
    }

    static func mapPaged<DTO>(
        _ dto: TMDBPagedDTO<DTO>,
        requestedPage: Int,
        mapItem: (DTO) -> TMDBSearchResultItem?
    ) throws -> TMDBPagedResults {
        guard let rawResults = dto.results else {
            throw BingeeError.invalidRemoteResponse
        }
        let page = dto.page ?? requestedPage
        let totalPages = dto.totalPages ?? (rawResults.isEmpty ? 0 : page)
        let totalResults = dto.totalResults ?? rawResults.count
        guard page >= 1, totalPages >= 0, totalResults >= 0 else {
            throw BingeeError.invalidRemoteResponse
        }

        var seen = Set<MediaReference>()
        var mapped: [TMDBSearchResultItem] = []
        mapped.reserveCapacity(rawResults.count)
        for item in rawResults {
            guard let domainItem = mapItem(item) else { continue }
            if seen.insert(domainItem.reference).inserted {
                mapped.append(domainItem)
            }
        }
        return TMDBPagedResults(
            page: page,
            totalPages: totalPages,
            totalResults: totalResults,
            results: mapped
        )
    }

    static func mapMovieDetails(
        _ dto: TMDBMovieDetailsDTO,
        requestedID: Int64
    ) throws -> TMDBMovieDetails {
        guard let responseID = dto.id,
              responseID > 0,
              responseID == requestedID,
              let identifier = positiveTMDBIdentifier(responseID),
              let titles = normalizeTitlePair(localized: dto.title, original: dto.originalTitle)
        else {
            throw BingeeError.invalidRemoteResponse
        }

        let reference = MediaReference(kind: .movie, identifier: identifier)
        guard let aliases = MediaAliases([reference]),
              let metadata = MediaItem.PortableMetadata(
                aliases: aliases,
                title: titles.title,
                originalTitle: titles.originalTitle,
                overview: normalizeOptionalText(dto.overview),
                posterURL: TMDBArtworkURLBuilder.build(path: dto.posterPath, size: .w500),
                releaseDate: dto.releaseDate.date,
                runtime: normalizeRuntime(dto.runtime),
                genres: mapGenres(dto.genres)
              )
        else {
            throw BingeeError.invalidRemoteResponse
        }

        return TMDBMovieDetails(
            reference: reference,
            metadata: metadata,
            productionStatus: ProductionStatus(tmdbStatus: dto.status),
            backdropURL: TMDBArtworkURLBuilder.build(path: dto.backdropPath, size: .w780),
            originalLanguage: normalizeLanguageCode(dto.originalLanguage),
            clearReleaseDate: dto.releaseDate.clears
        )
    }

    static func mapSeriesDetails(
        _ dto: TMDBSeriesDetailsDTO,
        requestedID: Int64
    ) throws -> TMDBSeriesDetails {
        guard let responseID = dto.id,
              responseID > 0,
              responseID == requestedID,
              let identifier = positiveTMDBIdentifier(responseID),
              let titles = normalizeTitlePair(localized: dto.name, original: dto.originalName)
        else {
            throw BingeeError.invalidRemoteResponse
        }

        let reference = MediaReference(kind: .tvSeries, identifier: identifier)
        guard let aliases = MediaAliases([reference]),
              let metadata = MediaItem.PortableMetadata(
                aliases: aliases,
                title: titles.title,
                originalTitle: titles.originalTitle,
                overview: normalizeOptionalText(dto.overview),
                posterURL: TMDBArtworkURLBuilder.build(path: dto.posterPath, size: .w500),
                releaseDate: normalizeCivilDate(dto.firstAirDate),
                runtime: nil,
                genres: mapGenres(dto.genres)
              )
        else {
            throw BingeeError.invalidRemoteResponse
        }

        var mappedSeasons: [TMDBSeasonSummary] = []
        if let rawSeasons = dto.seasons {
            var seenSeasonIDs = Set<Int64>()
            var seenSeasonNumbers = Set<Int32>()
            mappedSeasons.reserveCapacity(rawSeasons.count)
            for seasonDTO in rawSeasons {
                guard let seasonID = seasonDTO.id,
                      let seasonIdentifier = positiveTMDBIdentifier(seasonID),
                      let rawNumber = seasonDTO.seasonNumber,
                      let seasonNumber = SeasonNumber(rawNumber),
                      seenSeasonIDs.insert(seasonID).inserted,
                      seenSeasonNumbers.insert(rawNumber).inserted
                else {
                    throw BingeeError.invalidRemoteResponse
                }
                let seasonRef = SeasonReference(identifier: seasonIdentifier)
                guard let identity = SeasonIdentity(
                    reference: seasonRef,
                    series: reference,
                    number: seasonNumber
                ) else {
                    throw BingeeError.invalidRemoteResponse
                }
                let seasonMetadata = PortableStore.SeasonMetadata(
                    name: normalizeOptionalText(seasonDTO.name),
                    overview: normalizeOptionalText(seasonDTO.overview),
                    posterURL: TMDBArtworkURLBuilder.build(path: seasonDTO.posterPath, size: .w500),
                    airDate: seasonDTO.airDate.date
                )
                mappedSeasons.append(
                    TMDBSeasonSummary(
                        identity: identity,
                        metadata: seasonMetadata,
                        declaredEpisodeCount: normalizeNonNegativeInt32(seasonDTO.episodeCount),
                        retainDate: seasonDTO.airDate.omitted
                    )
                )
            }
        }

        return TMDBSeriesDetails(
            reference: reference,
            metadata: metadata,
            productionStatus: ProductionStatus(tmdbStatus: dto.status),
            backdropURL: TMDBArtworkURLBuilder.build(path: dto.backdropPath, size: .w780),
            originalLanguage: normalizeLanguageCode(dto.originalLanguage),
            numberOfSeasons: normalizeNonNegativeInt32(dto.numberOfSeasons),
            numberOfEpisodes: normalizeNonNegativeInt32(dto.numberOfEpisodes),
            seasons: mappedSeasons
        )
    }

    static func mapSeasonDetails(
        _ dto: TMDBSeasonDetailsDTO,
        seriesReference: MediaReference,
        requestedSeasonNumber: SeasonNumber
    ) throws -> TMDBSeasonDetails {
        guard let seasonID = dto.id,
              let seasonIdentifier = positiveTMDBIdentifier(seasonID),
              let responseSeasonNumber = dto.seasonNumber,
              responseSeasonNumber == requestedSeasonNumber.value
        else {
            throw BingeeError.invalidRemoteResponse
        }

        let seasonRef = SeasonReference(identifier: seasonIdentifier)
        guard let seasonIdentity = SeasonIdentity(
            reference: seasonRef,
            series: seriesReference,
            number: requestedSeasonNumber
        ) else {
            throw BingeeError.invalidRemoteResponse
        }

        let seasonMetadata = PortableStore.SeasonMetadata(
            name: normalizeOptionalText(dto.name),
            overview: normalizeOptionalText(dto.overview),
            posterURL: TMDBArtworkURLBuilder.build(path: dto.posterPath, size: .w500),
            airDate: dto.airDate.date
        )

        let episodeList: TMDBEpisodeListPresence
        switch dto.episodes {
        case .missing:
            episodeList = .missing
        case .nullValue:
            episodeList = .nullValue
        case .present(let rawEpisodes):
            var seenEpisodeIDs = Set<Int64>()
            var seenEpisodeNumbers = Set<Int32>()
            var mappedEpisodes: [TMDBEpisodeDetails] = []
            mappedEpisodes.reserveCapacity(rawEpisodes.count)
            for episodeDTO in rawEpisodes {
                if let reportedSeason = episodeDTO.seasonNumber,
                   reportedSeason != requestedSeasonNumber.value
                {
                    throw BingeeError.invalidRemoteResponse
                }
                guard let episodeID = episodeDTO.id,
                      let episodeIdentifier = positiveTMDBIdentifier(episodeID),
                      let rawEpisodeNumber = episodeDTO.episodeNumber,
                      let episodeNumber = EpisodeNumber(rawEpisodeNumber),
                      seenEpisodeIDs.insert(episodeID).inserted,
                      seenEpisodeNumbers.insert(rawEpisodeNumber).inserted
                else {
                    throw BingeeError.invalidRemoteResponse
                }
                let episodeRef = EpisodeReference(identifier: episodeIdentifier)
                let episodeIdentity = EpisodeIdentity(
                    reference: episodeRef,
                    season: seasonRef,
                    number: episodeNumber
                )
                let episodeMetadata = PortableStore.EpisodeMetadata(
                    title: normalizeEpisodeTitle(episodeDTO.name),
                    overview: normalizeOptionalText(episodeDTO.overview),
                    airDate: episodeDTO.airDate.date,
                    runtime: normalizeRuntime(episodeDTO.runtime),
                    stillURL: TMDBArtworkURLBuilder.build(path: episodeDTO.stillPath, size: .w500)
                )
                mappedEpisodes.append(
                    TMDBEpisodeDetails(identity: episodeIdentity, metadata: episodeMetadata, retainDate: episodeDTO.airDate.omitted)
                )
            }
            episodeList = .present(mappedEpisodes)
        }

        return TMDBSeasonDetails(
            identity: seasonIdentity,
            metadata: seasonMetadata,
            episodeList: episodeList, retainDate: dto.airDate.omitted
        )
    }
}

// MARK: - M4.03 Typed TMDB Provider Endpoints

extension TMDBClient {
    /// `GET /3/search/movie`
    func searchMovies(
        query: String,
        language: PortablePreferences.Language,
        page: Int = 1,
        primaryReleaseYear: Int? = nil,
        token: String
    ) async throws -> TMDBPagedResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BingeeError.invalidRemoteResponse
        }
        let clampedPage = TMDBPaginationLimits.clampRequestedPage(page)
        var items = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "language", value: language.tmdbLanguageTag),
            URLQueryItem(name: "page", value: String(clampedPage))
        ]
        if let year = primaryReleaseYear, year > 0 {
            items.append(URLQueryItem(name: "primary_release_year", value: String(year)))
        }

        let data = try await performGET(endpointPath: "search/movie", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBPagedDTO<TMDBMovieSummaryDTO>.self, from: data)
        return try TMDBMapper.mapPaged(dto, requestedPage: clampedPage, mapItem: TMDBMapper.mapMovieSummary)
    }

    /// `GET /3/search/tv`
    func searchTVSeries(
        query: String,
        language: PortablePreferences.Language,
        page: Int = 1,
        firstAirDateYear: Int? = nil,
        token: String
    ) async throws -> TMDBPagedResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BingeeError.invalidRemoteResponse
        }
        let clampedPage = TMDBPaginationLimits.clampRequestedPage(page)
        var items = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "language", value: language.tmdbLanguageTag),
            URLQueryItem(name: "page", value: String(clampedPage))
        ]
        if let year = firstAirDateYear, year > 0 {
            items.append(URLQueryItem(name: "first_air_date_year", value: String(year)))
        }

        let data = try await performGET(endpointPath: "search/tv", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBPagedDTO<TMDBSeriesSummaryDTO>.self, from: data)
        return try TMDBMapper.mapPaged(dto, requestedPage: clampedPage, mapItem: TMDBMapper.mapSeriesSummary)
    }

    /// `GET /3/discover/movie`
    func discoverMovies(
        language: PortablePreferences.Language,
        page: Int = 1,
        token: String
    ) async throws -> TMDBPagedResults {
        let clampedPage = TMDBPaginationLimits.clampRequestedPage(page)
        let items = [
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "vote_count.gte", value: "10"),
            URLQueryItem(name: "language", value: language.tmdbLanguageTag),
            URLQueryItem(name: "page", value: String(clampedPage))
        ]
        let data = try await performGET(endpointPath: "discover/movie", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBPagedDTO<TMDBMovieSummaryDTO>.self, from: data)
        return try TMDBMapper.mapPaged(dto, requestedPage: clampedPage, mapItem: TMDBMapper.mapMovieSummary)
    }

    /// `GET /3/discover/tv`
    func discoverTVSeries(
        language: PortablePreferences.Language,
        page: Int = 1,
        token: String
    ) async throws -> TMDBPagedResults {
        let clampedPage = TMDBPaginationLimits.clampRequestedPage(page)
        let items = [
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "vote_count.gte", value: "5"),
            URLQueryItem(name: "language", value: language.tmdbLanguageTag),
            URLQueryItem(name: "page", value: String(clampedPage))
        ]
        let data = try await performGET(endpointPath: "discover/tv", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBPagedDTO<TMDBSeriesSummaryDTO>.self, from: data)
        return try TMDBMapper.mapPaged(dto, requestedPage: clampedPage, mapItem: TMDBMapper.mapSeriesSummary)
    }

    /// `GET /3/movie/{movie_id}`
    func fetchMovieDetails(
        reference: MediaReference,
        language: PortablePreferences.Language,
        token: String
    ) async throws -> TMDBMovieDetails {
        let movieID = try TMDBMapper.positiveTMDBID(from: reference, expectedKind: .movie)
        let items = [
            URLQueryItem(name: "language", value: language.tmdbLanguageTag)
        ]
        let data = try await performGET(endpointPath: "movie/\(movieID)", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBMovieDetailsDTO.self, from: data)
        return try TMDBMapper.mapMovieDetails(dto, requestedID: movieID)
    }

    /// `GET /3/tv/{series_id}`
    func fetchSeriesDetails(
        reference: MediaReference,
        language: PortablePreferences.Language,
        token: String
    ) async throws -> TMDBSeriesDetails {
        let seriesID = try TMDBMapper.positiveTMDBID(from: reference, expectedKind: .tvSeries)
        let items = [
            URLQueryItem(name: "language", value: language.tmdbLanguageTag)
        ]
        let data = try await performGET(endpointPath: "tv/\(seriesID)", queryItems: items, token: token)
        let dto = try decodeJSON(TMDBSeriesDetailsDTO.self, from: data)
        return try TMDBMapper.mapSeriesDetails(dto, requestedID: seriesID)
    }

    /// `GET /3/tv/{series_id}/season/{season_number}`
    func fetchSeasonDetails(
        series: MediaReference,
        seasonNumber: SeasonNumber,
        language: PortablePreferences.Language,
        token: String
    ) async throws -> TMDBSeasonDetails {
        let seriesID = try TMDBMapper.positiveTMDBID(from: series, expectedKind: .tvSeries)
        let items = [
            URLQueryItem(name: "language", value: language.tmdbLanguageTag)
        ]
        let data = try await performGET(
            endpointPath: "tv/\(seriesID)/season/\(seasonNumber.value)",
            queryItems: items,
            token: token
        )
        let dto = try decodeJSON(TMDBSeasonDetailsDTO.self, from: data)
        return try TMDBMapper.mapSeasonDetails(
            dto,
            seriesReference: series,
            requestedSeasonNumber: seasonNumber
        )
    }
}
