import Foundation
import os
import Security
import Testing
@testable import Bingee

@Suite(.serialized)
struct TMDBClientTests {
    private final class StubTMDBURLProtocol: URLProtocol {
        typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
        static let routeHeader = "X-Bingee-Test-Session"
        static let handlers = OSAllocatedUnfairLock<[String: Handler]>(initialState: [:])

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let id = request.value(forHTTPHeaderField: Self.routeHeader),
                  let handler = Self.handlers.withLock({ $0[id] }) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    // A cancelled task can enter startLoading after its awaiting test has finished.
    // Bind routing to the originating configuration for the entire request lifetime.
    private struct StubSession {
        private let id: String
        let session: URLSession

        init(_ handler: @escaping StubTMDBURLProtocol.Handler) {
            let route = UUID().uuidString
            id = route
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubTMDBURLProtocol.self]
            config.httpAdditionalHeaders = [StubTMDBURLProtocol.routeHeader: route]
            StubTMDBURLProtocol.handlers.withLock { $0[route] = handler }
            session = URLSession(configuration: config)
        }

        func close() {
            StubTMDBURLProtocol.handlers.withLock { $0[id] = nil }
            session.invalidateAndCancel()
        }
    }

    private final class OpenBody: URLProtocol {
        static let stopped = AsyncStream<Void>.makeStream()
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            // Without a MIME type CFNetwork buffers small chunks for content sniffing.
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(count: 9))
            // Deliberately leave the response open. Reading to EOF would hang.
        }
        override func stopLoading() { Self.stopped.continuation.yield() }
    }

    @Test(.timeLimit(.minutes(1)))
    func firstExcessByteCancelsOpenBodyAndRedirectsStayBlocked() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpenBody.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = TMDBClient(session: session, maxResponseBytes: 8)
        await #expect(throws: BingeeError.invalidRemoteResponse) {
            try await client.validateReadAccessToken("header.payload.signature")
        }
        for await _ in OpenBody.stopped.stream { break }
        let redirect = HTTPURLResponse(url: client.baseURL, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let next: URLRequest? = await withCheckedContinuation { continuation in
            BlockRedirects().urlSession(session, task: session.dataTask(with: client.baseURL),
                willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: URL(string: "https://example.org")!)) {
                continuation.resume(returning: $0)
            }
        }
        #expect(next == nil)
    }

    @Test func streamedBoundaryWithoutContentLength() async throws {
        let payload = Data("{\"success\":true}".utf8)
        let stub = StubSession { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, payload)
        }
        defer { stub.close() }
        let exact = TMDBClient(session: stub.session, maxResponseBytes: payload.count)
        try await exact.validateReadAccessToken("header.payload.signature")
        let small = TMDBClient(session: stub.session, maxResponseBytes: payload.count - 1)
        await #expect(throws: BingeeError.invalidRemoteResponse) {
            try await small.validateReadAccessToken("header.payload.signature")
        }
    }

    @Test func validateReadAccessTokenSendsBearerHeaderAndHandlesResponses() async throws {
        let observedAuth = OSAllocatedUnfairLock<String?>(initialState: nil)
        let observedPath = OSAllocatedUnfairLock<String?>(initialState: nil)
        let statusCode = OSAllocatedUnfairLock<Int>(initialState: 200)

        let stub = StubSession { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.absoluteString == "https://api.themoviedb.org/3/authentication")
            #expect(request.timeoutInterval == 15)
            #expect(request.httpBody == nil)
            observedAuth.withLock { $0 = request.value(forHTTPHeaderField: "Authorization") }
            observedPath.withLock { $0 = request.url?.path }
            let code = statusCode.withLock { $0 }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: code,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data("{\"success\":true}".utf8))
        }
        defer { stub.close() }

        let client = TMDBClient(session: stub.session)
        try await client.validateReadAccessToken("header.payload.signature")
        #expect(observedAuth.withLock { $0 } == "Bearer header.payload.signature")
        #expect(observedPath.withLock { $0 } == "/3/authentication")

        for unauthorized in [401, 403] {
            statusCode.withLock { $0 = unauthorized }
            await #expect(throws: BingeeError.unauthorizedToken) {
                try await client.validateReadAccessToken("header.payload.signature")
            }
        }

        statusCode.withLock { $0 = 500 }
        await #expect(throws: BingeeError.remoteServiceFailure) {
            try await client.validateReadAccessToken("header.payload.signature")
        }
    }

    @Test func validateReadAccessTokenMapsTransportErrorsAndPropagatesCancellation() async throws {
        let transportErrorSession = StubSession { _ in
            throw URLError(.notConnectedToInternet)
        }
        defer { transportErrorSession.close() }

        let client = TMDBClient(session: transportErrorSession.session)
        await #expect(throws: BingeeError.networkUnavailable) {
            try await client.validateReadAccessToken("header.payload.signature")
        }

        let cancelled = StubSession { _ in throw URLError(.cancelled) }
        defer { cancelled.close() }
        let cancelledClient = TMDBClient(session: cancelled.session)
        await #expect(throws: CancellationError.self) {
            try await cancelledClient.validateReadAccessToken("header.payload.signature")
        }

        let preCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await cancelledClient.validateReadAccessToken("header.payload.signature")
        }
        await #expect(throws: CancellationError.self) {
            try await preCancelled.value
        }
    }

    private func cleanUp(_ store: KeychainTokenStore) {
        do {
            try store.deleteToken()
            #expect(try store.readToken() == nil)
        } catch {
            Issue.record("Synthetic Keychain cleanup failed: \(error)")
        }
    }

    @Test func defaultCredentialRepositoryRejectsInvalidFormatAndUnauthorizedWithoutSaving() async throws {
        let hitCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        let stub = StubSession { request in
            hitCount.withLock { $0 += 1 }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data())
        }
        defer { stub.close() }

        let store = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "tmdb-client-test"
        )
        defer { cleanUp(store) }
        #expect(try store.readToken() == nil)
        let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: stub.session))

        await #expect(throws: BingeeError.invalidTokenFormat) {
            try await repo.saveValidatedToken("not-a-jwt")
        }
        #expect(hitCount.withLock { $0 } == 0)

        await #expect(throws: BingeeError.unauthorizedToken) {
            try await repo.saveValidatedToken("header.payload.signature")
        }
        #expect(hitCount.withLock { $0 } == 1)

        #expect(try repo.readToken() == nil)
        #expect(!repo.hasStoredToken())

        // Validated 200 response saves sanitized token into isolated namespace and clearToken removes only it.
        let siblingStore = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "tmdb-client-sibling"
        )
        defer { cleanUp(siblingStore) }
        #expect(try siblingStore.readToken() == nil)
        try siblingStore.saveToken("sibling.token.sig")

        let successSession = StubSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data("{\"success\":true}".utf8))
        }
        defer { successSession.close() }
        let validRepo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: successSession.session))
        try await validRepo.saveValidatedToken("  header.payload.signature \n")
        #expect(validRepo.hasStoredToken())
        #expect(try validRepo.readToken() == "header.payload.signature")

        try validRepo.clearToken()
        #expect(!validRepo.hasStoredToken())
        #expect(try validRepo.readToken() == nil)
        #expect(try siblingStore.readToken() == "sibling.token.sig")
    }

    @Test func rejectsUntrustedOriginsBeforeTransport() async throws {
        let stub = StubSession { _ in
            Issue.record("Unexpected transport call")
            throw URLError(.badURL)
        }
        defer { stub.close() }
        for origin in ["http://api.themoviedb.org/3", "https://api.themoviedb.org.example.org/3",
                       "https://api.themoviedb.org:8080/3", "https://user@api.themoviedb.org/3"] {
            let client = TMDBClient(session: stub.session, baseURL: try #require(URL(string: origin)))
            await #expect(throws: BingeeError.invalidRemoteResponse) {
                try await client.validateReadAccessToken("test.synthetic.token")
            }
        }
    }

    @Test func offlineReplacementPreservesStoredCredential() async throws {
        let store = KeychainTokenStore(service: "m31.\(UUID())")
        defer { cleanUp(store) }
        try store.saveToken("old.synthetic.token")
        let stub = StubSession { _ in throw URLError(.notConnectedToInternet) }
        defer { stub.close() }
        let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: stub.session))
        await #expect(throws: BingeeError.networkUnavailable) {
            try await repo.saveValidatedToken("new.synthetic.token")
        }
        #expect(try store.readToken() == "old.synthetic.token")
    }

    @Test func overlappingSessionsRouteOnlyToTheirOwnHandlers() async throws {
        let first = StubSession { _ in throw URLError(.cancelled) }
        defer { first.close() }
        let second = StubSession { request in
            (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { second.close() }

        await #expect(throws: CancellationError.self) {
            try await TMDBClient(session: first.session).validateReadAccessToken("header.payload.signature")
        }
        await #expect(throws: BingeeError.unauthorizedToken) {
            try await TMDBClient(session: second.session).validateReadAccessToken("header.payload.signature")
        }
    }

    @Test func failedReplacementAndRevalidationNeverOverwriteKeychain() async throws {
        let store = KeychainTokenStore(service: "m31.\(UUID())")
        defer { cleanUp(store) }
        try store.saveToken("old.synthetic.token")
        let failures: [(Int, String, BingeeError)] = [
            (200, "", .invalidRemoteResponse), (200, "{}", .invalidRemoteResponse),
            (200, #"{"success":1}"#, .invalidRemoteResponse),
            (200, #"{"success":false}"#, .unauthorizedToken),
            (401, "", .unauthorizedToken), (429, "", .rateLimited),
            (400, "", .invalidRemoteResponse), (422, "", .invalidRemoteResponse),
            (404, "", .missingData), (503, "", .remoteServiceFailure), (418, "", .unknown),
            (0, "", .networkUnavailable)
        ]
        for (code, body, expected) in failures {
            let stub = StubSession { request in
                #expect(request.url?.absoluteString == "https://api.themoviedb.org/3/authentication")
                #expect(request.httpMethod == "GET" && request.timeoutInterval == 15)
                if code == 0 { throw URLError(.timedOut) }
                return (HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!,
                        Data(body.utf8))
            }
            defer { stub.close() }
            let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: stub.session))
            await #expect(throws: expected) { try await repo.saveValidatedToken("new.synthetic.token") }
            await #expect(throws: expected) { try await repo.revalidate() }
            #expect(try store.readToken() == "old.synthetic.token")
        }
    }

    @Test func successfulCheckChangesTheRevisionOnlyAfterARejection() async throws {
        let store = KeychainTokenStore(service: "m31.\(UUID())")
        defer { cleanUp(store) }
        try store.saveToken("old.synthetic.token")
        let stub = StubSession { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
             Data(#"{"success":true}"#.utf8))
        }
        defer { stub.close() }
        let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: stub.session))
        // A new revision would interrupt a running import.
        try await repo.revalidate()
        #expect(repo.credentialRevision == 0)
        repo.recordRejection(true, revision: 0)
        try await repo.revalidate()
        #expect(repo.credentialRevision == 1)
        try await repo.revalidate()
        #expect(repo.credentialRevision == 1)
        // A later accepted request also ends the rejection.
        repo.recordRejection(true, revision: 1)
        repo.recordRejection(false, revision: 1)
        try await repo.revalidate()
        #expect(repo.credentialRevision == 1)
    }

    @Test func inFlightValidationCannotReviveDeletedOrSupersededCredentials() async throws {
        for action in ["delete", "supersede", "cancel"] {
            let store = KeychainTokenStore(service: "m31.\(UUID())")
            defer { cleanUp(store) }
            try store.saveToken("old.synthetic.token")
            let started = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            let stub = StubSession { request in
                started.continuation.yield()
                started.continuation.finish()
                guard release.wait(timeout: .now() + 10) == .success else { throw URLError(.timedOut) }
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                        Data(#"{"success":true}"#.utf8))
            }
            defer { stub.close() }
            let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: stub.session))
            let task = Task { try await repo.saveValidatedToken("late.synthetic.token") }
            for await _ in started.stream { break }
            switch action {
            case "delete": try repo.clearToken()
            case "cancel": task.cancel()
            default:
                await #expect(throws: BingeeError.invalidTokenFormat) { try await repo.saveValidatedToken("a.=.b") }
            }
            release.signal()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try store.readToken() == (action == "delete" ? nil : "old.synthetic.token"))
        }
    }
}
