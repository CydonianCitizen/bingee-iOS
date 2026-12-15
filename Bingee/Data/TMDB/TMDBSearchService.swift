import Foundation

/// Authenticated TMDB search facade used by Search presentation without leaking DTOs or URLSession details.
protocol TMDBSearchProviding: Sendable {
    func search(
        query: String,
        kind: MediaKind,
        language: PortablePreferences.Language,
        page: Int,
        expectedCredentialRevision: UInt64
    ) async throws -> TMDBPagedResults
}

struct TMDBSearchService: TMDBSearchProviding {
    private let client: TMDBClient
    private let credentialRepository: any CredentialRepository

    init(
        client: TMDBClient,
        credentialRepository: any CredentialRepository
    ) {
        self.client = client
        self.credentialRepository = credentialRepository
    }

    func search(
        query: String,
        kind: MediaKind,
        language: PortablePreferences.Language,
        page: Int,
        expectedCredentialRevision: UInt64
    ) async throws -> TMDBPagedResults {
        try Task.checkCancellation()
        let snapshot = try credentialRepository.readCredentialSnapshot()
        guard snapshot.revision == expectedCredentialRevision else {
            throw CancellationError()
        }
        guard let token = snapshot.token else {
            throw BingeeError.missingCredentials
        }

        let results: TMDBPagedResults
        switch kind {
        case .movie:
            results = try await client.searchMovies(
                query: query,
                language: language,
                page: page,
                token: token
            )
        case .tvSeries:
            results = try await client.searchTVSeries(
                query: query,
                language: language,
                page: page,
                token: token
            )
        }

        try Task.checkCancellation()
        guard credentialRepository.credentialRevision == expectedCredentialRevision else {
            throw CancellationError()
        }
        return results
    }
}

extension TMDBSearchService {
    func discover(kind: MediaKind, language: PortablePreferences.Language,
                  expectedCredentialRevision: UInt64) async throws -> [TMDBSearchResultItem] {
        try Task.checkCancellation()
        let snapshot = try credentialRepository.readCredentialSnapshot()
        guard snapshot.revision == expectedCredentialRevision else { throw CancellationError() }
        guard let token = snapshot.token else { return [] }
        let page: TMDBPagedResults
        switch kind {
        case .movie: page = try await client.discoverMovies(language: language, token: token)
        case .tvSeries: page = try await client.discoverTVSeries(language: language, token: token)
        }
        try Task.checkCancellation()
        guard credentialRepository.credentialRevision == expectedCredentialRevision else { throw CancellationError() }
        return Array(page.results.prefix(20))
    }
}
