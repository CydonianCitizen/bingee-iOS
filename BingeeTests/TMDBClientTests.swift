import Foundation
import os
import Security
import Testing
@testable import Bingee

@Suite(.serialized)
struct TMDBClientTests {
    private final class StubTMDBURLProtocol: URLProtocol {
        typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
        static let handler = OSAllocatedUnfairLock<Handler?>(initialState: nil)

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler.withLock({ $0 }) else {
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

    private func makeStubbedSession(
        _ handler: @escaping StubTMDBURLProtocol.Handler
    ) -> URLSession {
        StubTMDBURLProtocol.handler.withLock { $0 = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubTMDBURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test func validateReadAccessTokenSendsBearerHeaderAndHandlesResponses() async throws {
        let observedAuth = OSAllocatedUnfairLock<String?>(initialState: nil)
        let observedPath = OSAllocatedUnfairLock<String?>(initialState: nil)
        let statusCode = OSAllocatedUnfairLock<Int>(initialState: 200)

        let session = makeStubbedSession { request in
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
        defer {
            StubTMDBURLProtocol.handler.withLock { $0 = nil }
            session.invalidateAndCancel()
        }

        let client = TMDBClient(session: session)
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
        await #expect(throws: BingeeError.networkUnavailable) {
            try await client.validateReadAccessToken("header.payload.signature")
        }
    }

    @Test func validateReadAccessTokenMapsTransportErrorsAndPropagatesCancellation() async throws {
        let transportErrorSession = makeStubbedSession { _ in
            throw URLError(.notConnectedToInternet)
        }
        defer {
            StubTMDBURLProtocol.handler.withLock { $0 = nil }
            transportErrorSession.invalidateAndCancel()
        }

        let client = TMDBClient(session: transportErrorSession)
        await #expect(throws: BingeeError.networkUnavailable) {
            try await client.validateReadAccessToken("header.payload.signature")
        }

        StubTMDBURLProtocol.handler.withLock {
            $0 = { _ in throw URLError(.cancelled) }
        }
        await #expect(throws: CancellationError.self) {
            try await client.validateReadAccessToken("header.payload.signature")
        }

        let preCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await client.validateReadAccessToken("header.payload.signature")
        }
        await #expect(throws: CancellationError.self) {
            try await preCancelled.value
        }
    }

    @Test func defaultCredentialRepositoryRejectsInvalidFormatAndUnauthorizedWithoutSaving() async throws {
        let hitCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        let session = makeStubbedSession { request in
            hitCount.withLock { $0 += 1 }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data())
        }
        defer {
            StubTMDBURLProtocol.handler.withLock { $0 = nil }
            session.invalidateAndCancel()
        }

        let store = KeychainTokenStore(
            service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
            account: "tmdb-client-test"
        )
        defer { try? store.deleteToken() }
        let repo = DefaultCredentialRepository(tokenStore: store, tmdbClient: TMDBClient(session: session))

        await #expect(throws: BingeeError.invalidTokenFormat) {
            try await repo.saveValidatedToken("not-a-jwt")
        }
        #expect(hitCount.withLock { $0 } == 0)

        await #expect(throws: BingeeError.unauthorizedToken) {
            try await repo.saveValidatedToken("header.payload.signature")
        }
        #expect(hitCount.withLock { $0 } == 1)

        do {
            #expect(try repo.readToken() == nil)
        } catch BingeeError.keychainFailure(errSecMissingEntitlement) {
            // Host sandbox without Keychain entitlement cannot read live SecItem entries.
        }
    }
}
