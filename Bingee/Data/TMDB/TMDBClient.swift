import Foundation

/// Isolated TMDB API v3 client. DTOs and networking details stay strictly inside `Data/TMDB/`.
struct TMDBClient: Sendable {
    private let session: URLSession
    private let baseURL: URL

    init(
        session: URLSession = .shared,
        baseURL: URL = URL(string: "https://api.themoviedb.org/3")!
    ) {
        self.session = session
        self.baseURL = baseURL
    }

    func validateReadAccessToken(_ token: String) async throws {
        let url = baseURL.appendingPathComponent("authentication")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (_, response): (Data, URLResponse)
        do {
            (_, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BingeeError.networkUnavailable
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw BingeeError.networkUnavailable
        }

        switch httpResponse.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw BingeeError.unauthorizedToken
        default:
            throw BingeeError.networkUnavailable
        }
    }
}

struct DefaultCredentialRepository: CredentialRepository {
    private let tokenStore: KeychainTokenStore
    private let tmdbClient: TMDBClient

    init(
        tokenStore: KeychainTokenStore = KeychainTokenStore(),
        tmdbClient: TMDBClient = TMDBClient()
    ) {
        self.tokenStore = tokenStore
        self.tmdbClient = tmdbClient
    }

    func hasStoredToken() -> Bool {
        (try? tokenStore.readToken()) != nil
    }

    func readToken() throws -> String? {
        try tokenStore.readToken()
    }

    func saveValidatedToken(_ rawToken: String) async throws {
        let sanitized = try KeychainTokenStore.sanitizeAndValidateFormat(rawToken)
        try await tmdbClient.validateReadAccessToken(sanitized)
        try tokenStore.saveToken(sanitized)
    }

    func clearToken() throws {
        try tokenStore.deleteToken()
    }
}
