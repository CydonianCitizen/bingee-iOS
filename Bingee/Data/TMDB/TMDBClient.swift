import Foundation
import os

private final class BlockRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Isolated TMDB API v3 client. DTOs and networking details stay strictly inside `Data/TMDB/`.
struct TMDBClient: Sendable {
    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()
    private let session: URLSession
    private let baseURL: URL

    init(
        session: URLSession = Self.transport,
        baseURL: URL = URL(string: "https://api.themoviedb.org/3")!
    ) {
        self.session = session
        self.baseURL = baseURL
    }

    func validateReadAccessToken(_ token: String) async throws {
        try Task.checkCancellation()
        let token = try KeychainTokenStore.sanitizeAndValidateFormat(token)
        guard baseURL.scheme == "https", baseURL.host == "api.themoviedb.org",
              baseURL.port == nil, baseURL.user == nil, baseURL.password == nil,
              baseURL.query == nil, baseURL.fragment == nil else { throw BingeeError.invalidRemoteResponse }
        let url = baseURL.appendingPathComponent("authentication")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request, delegate: BlockRedirects())
            try Task.checkCancellation()
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw BingeeError.networkUnavailable
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw BingeeError.invalidRemoteResponse
        }

        switch httpResponse.statusCode {
        case 200..<300:
            struct Authentication: Decodable { let success: Bool }
            guard let result = try? JSONDecoder().decode(Authentication.self, from: data) else {
                throw BingeeError.invalidRemoteResponse
            }
            guard result.success else { throw BingeeError.unauthorizedToken }
        case 400, 422: throw BingeeError.invalidRemoteResponse
        case 404: throw BingeeError.missingData
        case 429: throw BingeeError.rateLimited
        case 500...599: throw BingeeError.remoteServiceFailure
        case 401, 403:
            throw BingeeError.unauthorizedToken
        default:
            throw BingeeError.unknown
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

    // Copies of this session share one linearization point for admission, commit and deletion.
    private let generation = OSAllocatedUnfairLock(initialState: UUID())

    func saveValidatedToken(_ rawToken: String) async throws {
        try await validate(candidate: rawToken)
    }

    func revalidate() async throws {
        try await validate(candidate: nil)
    }

    private func validate(candidate: String?) async throws {
        try Task.checkCancellation()
        let ticket = UUID()
        let token = try generation.withLock { current in
            current = ticket
            guard let raw = try candidate ?? tokenStore.readToken() else { throw BingeeError.unauthorizedToken }
            return try KeychainTokenStore.sanitizeAndValidateFormat(raw)
        }
        do {
            try await tmdbClient.validateReadAccessToken(token)
        } catch {
            guard generation.withLock({ $0 == ticket }), !Task.isCancelled else { throw CancellationError() }
            throw error
        }
        try generation.withLock { current in
            try Task.checkCancellation()
            guard current == ticket else { throw CancellationError() }
            if candidate != nil { try tokenStore.saveToken(token) }
        }
    }

    func clearToken() throws {
        try generation.withLock { current in
            current = UUID()
            try tokenStore.deleteToken()
        }
    }
}
