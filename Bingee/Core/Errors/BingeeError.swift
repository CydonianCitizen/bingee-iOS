import Foundation

public enum BingeeError: Error, Equatable, Sendable {
    case invalidTokenFormat
    case unauthorizedToken
    case invalidRemoteResponse, missingData, rateLimited, remoteServiceFailure, unknown
    case networkUnavailable
    case keychainFailure(Int32)
}
