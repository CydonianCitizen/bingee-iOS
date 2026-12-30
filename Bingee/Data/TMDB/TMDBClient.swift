import Foundation
import os

final class BlockRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Isolated TMDB API v3 client. DTOs and networking details stay strictly inside `Data/TMDB/`.
struct TMDBClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    static let approvedHost = "api.themoviedb.org"
    static let defaultTimeoutInterval: TimeInterval = 15
    static let defaultMaxResponseBytes: Int = 16 * 1024 * 1024

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private let session: URLSession
    let baseURL: URL
    let timeoutInterval: TimeInterval
    let maxResponseBytes: Int

    init(
        session: URLSession = Self.transport,
        baseURL: URL = URL(string: "https://api.themoviedb.org/3")!,
        timeoutInterval: TimeInterval = Self.defaultTimeoutInterval,
        maxResponseBytes: Int = Self.defaultMaxResponseBytes
    ) {
        self.session = session
        self.baseURL = baseURL
        self.timeoutInterval = max(1, timeoutInterval)
        self.maxResponseBytes = max(1, maxResponseBytes)
    }

    var description: String {
        "TMDBClient(host: \(baseURL.host ?? "<invalid>"), timeout: \(timeoutInterval)s)"
    }

    var debugDescription: String { description }

    /// Builds a validated HTTPS URL on the approved TMDB API host using `URLComponents`.
    func buildURL(endpointPath: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard let baseComponents = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              baseComponents.scheme?.lowercased() == "https",
              baseComponents.host?.lowercased() == Self.approvedHost,
              baseComponents.port == nil,
              baseComponents.user == nil,
              baseComponents.password == nil,
              baseComponents.query == nil,
              baseComponents.fragment == nil
        else {
            throw BingeeError.invalidRemoteResponse
        }

        let normalizedBasePath = baseComponents.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard normalizedBasePath.isEmpty || normalizedBasePath == "3" else {
            throw BingeeError.invalidRemoteResponse
        }

        let trimmedEndpoint = endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedEndpoint.isEmpty,
              !trimmedEndpoint.contains(".."),
              !trimmedEndpoint.contains("?"),
              !trimmedEndpoint.contains("#")
        else {
            throw BingeeError.invalidRemoteResponse
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.approvedHost
        components.path = "/3/\(trimmedEndpoint)"
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components.url,
              url.scheme == "https",
              url.host == Self.approvedHost
        else {
            throw BingeeError.invalidRemoteResponse
        }
        return url
    }

    /// Executes a single non-retried, redirect-blocked GET request against TMDB v3.
    /// Never logs or exposes credential material or raw provider error bodies.
    func performGET(
        endpointPath: String,
        queryItems: [URLQueryItem] = [],
        token: String
    ) async throws -> Data {
        try Task.checkCancellation()
        let sanitizedToken = try KeychainTokenStore.sanitizeAndValidateFormat(token)
        let url = try buildURL(endpointPath: endpointPath, queryItems: queryItems)

        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeoutInterval
        )
        request.httpMethod = "GET"
        request.setValue("Bearer \(sanitizedToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            let (bytes, headers) = try await session.bytes(for: request, delegate: BlockRedirects())
            defer { bytes.task.cancel() }
            response = headers
            // Appending single bytes to Data costs several times more than to an array.
            var body: [UInt8] = []
            if let http = headers as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                guard headers.expectedContentLength <= maxResponseBytes else { throw BingeeError.invalidRemoteResponse }
                for try await byte in bytes {
                    guard body.count < maxResponseBytes else { throw BingeeError.invalidRemoteResponse }
                    if body.count.isMultiple(of: 16384) { try Task.checkCancellation() }
                    body.append(byte)
                }
            }
            data = Data(body)
            try Task.checkCancellation()
        } catch let error as BingeeError {
            throw error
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
            guard !data.isEmpty else {
                throw BingeeError.invalidRemoteResponse
            }
            return data
        case 400, 422:
            throw BingeeError.invalidRemoteResponse
        case 401, 403:
            throw BingeeError.unauthorizedToken
        case 404:
            throw BingeeError.missingData
        case 429:
            if let clock = TMDBRetryAdvice.clock {
                throw TMDBRetryAdvice(cause: .rateLimited, header: httpResponse.value(forHTTPHeaderField: "Retry-After"), now: clock())
            }
            throw BingeeError.rateLimited
        case 500...599:
            if httpResponse.statusCode == 503, let clock = TMDBRetryAdvice.clock,
               let header = httpResponse.value(forHTTPHeaderField: "Retry-After") {
                throw TMDBRetryAdvice(cause: .remoteServiceFailure, header: header, now: clock())
            }
            throw BingeeError.remoteServiceFailure
        default:
            throw BingeeError.unknown
        }
    }

    /// Decodes a JSON response safely, converting any decoding failure to `.invalidRemoteResponse`
    /// without exposing raw provider payloads.
    func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw BingeeError.invalidRemoteResponse
        }
    }

    func validateReadAccessToken(_ token: String) async throws {
        let data = try await performGET(endpointPath: "authentication", token: token)
        struct Authentication: Decodable { let success: Bool }
        let result = try decodeJSON(Authentication.self, from: data)
        guard result.success else { throw BingeeError.unauthorizedToken }
    }
}

struct DefaultCredentialRepository: CredentialRepository {
    private struct LockState {
        var ticket = UUID()
        var revision: UInt64 = 0
        var rejected: UInt64?
        var observers: [UUID: AsyncStream<UInt64>.Continuation] = [:]
    }

    private let tokenStore: KeychainTokenStore
    private let tmdbClient: TMDBClient

    // Copies of this repository share one linearization point for admission, commit, deletion, and observation.
    private let state = OSAllocatedUnfairLock(initialState: LockState())

    init(
        tokenStore: KeychainTokenStore = KeychainTokenStore(),
        tmdbClient: TMDBClient = TMDBClient()
    ) {
        self.tokenStore = tokenStore
        self.tmdbClient = tmdbClient
    }

    var credentialRevision: UInt64 {
        state.withLock { $0.revision }
    }

    func recordRejection(_ rejected: Bool, revision: UInt64) {
        state.withLock { current in
            if rejected { current.rejected = revision }
            else if current.rejected == revision { current.rejected = nil }
        }
    }

    func hasStoredToken() -> Bool {
        (try? readToken()) != nil
    }

    func readToken() throws -> String? {
        try state.withLock { _ in
            try tokenStore.readToken()
        }
    }

    func readCredentialSnapshot() throws -> CredentialSnapshot {
        try state.withLock { current in
            CredentialSnapshot(token: try tokenStore.readToken(), revision: current.revision)
        }
    }

    func observeCredentialChanges() -> AsyncStream<UInt64> {
        let observerID = UUID()
        let lock = self.state
        return AsyncStream { continuation in
            let currentRevision = lock.withLock { current -> UInt64 in
                current.observers[observerID] = continuation
                return current.revision
            }
            continuation.yield(currentRevision)
            continuation.onTermination = { _ in
                lock.withLock { current in
                    _ = current.observers.removeValue(forKey: observerID)
                }
            }
        }
    }

    func saveValidatedToken(_ rawToken: String) async throws {
        try await validate(candidate: rawToken)
    }

    func revalidate() async throws {
        try await validate(candidate: nil)
    }

    private func validate(candidate: String?) async throws {
        try Task.checkCancellation()
        let ticket = UUID()
        let token = try state.withLock { current in
            current.ticket = ticket
            guard let raw = try candidate ?? tokenStore.readToken() else { throw BingeeError.unauthorizedToken }
            return try KeychainTokenStore.sanitizeAndValidateFormat(raw)
        }
        do {
            try await tmdbClient.validateReadAccessToken(token)
        } catch {
            guard state.withLock({ $0.ticket == ticket }), !Task.isCancelled else { throw CancellationError() }
            throw error
        }
        let notification: (UInt64, [AsyncStream<UInt64>.Continuation])? = try state.withLock { current in
            try Task.checkCancellation()
            guard current.ticket == ticket else { throw CancellationError() }
            if candidate != nil { try tokenStore.saveToken(token) }
            // A new revision interrupts running refreshes, so a check of accepted credentials keeps it.
            guard candidate != nil || current.rejected == current.revision else { return nil }
            current.revision &+= 1
            return (current.revision, Array(current.observers.values))
        }
        if let (newRevision, continuations) = notification {
            for continuation in continuations {
                continuation.yield(newRevision)
            }
        }
    }

    func clearToken() throws {
        let notification: (UInt64, [AsyncStream<UInt64>.Continuation]) = try state.withLock { current in
            current.ticket = UUID()
            try tokenStore.deleteToken()
            current.revision &+= 1
            return (current.revision, Array(current.observers.values))
        }
        for continuation in notification.1 {
            continuation.yield(notification.0)
        }
    }
}

struct TMDBRetryAdvice: Error, Sendable {
    @TaskLocal static var clock: (@Sendable () -> Date)?
    let cause: BingeeError
    let earliest: Date?

    init(cause: BingeeError, earliest: Date?) {
        self.cause = cause
        self.earliest = earliest
    }

    init(cause: BingeeError, header: String?, now: Date) {
        self.cause = cause
        let value = header?.trimmingCharacters(in: .whitespaces)
        if let value, let seconds = Int32(value), seconds >= 0 {
            earliest = now.addingTimeInterval(TimeInterval(seconds))
        } else if let value {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .gmt
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            earliest = formatter.date(from: value)
        } else {
            earliest = nil
        }
    }
}
