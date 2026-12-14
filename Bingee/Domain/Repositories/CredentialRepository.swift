import Foundation

public protocol CredentialRepository: Sendable {
    func hasStoredToken() -> Bool
    func readToken() throws -> String?
    func saveValidatedToken(_ rawToken: String) async throws
    func revalidate() async throws
    func clearToken() throws
}
