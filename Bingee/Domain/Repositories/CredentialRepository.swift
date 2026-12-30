import Foundation

/// Atomic snapshot of the locally stored TMDB bearer credential and its monotonic change revision.
/// Custom descriptions strictly redact secret token material.
public struct CredentialSnapshot: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let token: String?
    public let revision: UInt64

    public init(token: String?, revision: UInt64) {
        self.token = token
        self.revision = revision
    }

    public var hasToken: Bool { token != nil }

    public var description: String {
        "CredentialSnapshot(hasToken: \(hasToken), revision: \(revision))"
    }

    public var debugDescription: String { description }
}

public protocol CredentialRepository: Sendable {
    var credentialRevision: UInt64 { get }
    func hasStoredToken() -> Bool
    func readToken() throws -> String?
    func readCredentialSnapshot() throws -> CredentialSnapshot
    func observeCredentialChanges() -> AsyncStream<UInt64>
    func saveValidatedToken(_ rawToken: String) async throws
    func revalidate() async throws
    func clearToken() throws
    /// TMDB refused or accepted these credentials. A successful check after a refusal counts as a change.
    func recordRejection(_ rejected: Bool, revision: UInt64)
}

public extension CredentialRepository {
    var credentialRevision: UInt64 { 0 }

    func recordRejection(_ rejected: Bool, revision: UInt64) {}

    func readCredentialSnapshot() throws -> CredentialSnapshot {
        CredentialSnapshot(token: try readToken(), revision: credentialRevision)
    }

    func observeCredentialChanges() -> AsyncStream<UInt64> {
        let initial = credentialRevision
        return AsyncStream { continuation in
            continuation.yield(initial)
            continuation.finish()
        }
    }
}
