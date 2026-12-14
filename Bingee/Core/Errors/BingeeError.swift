import Foundation

public enum BingeeError: Error, Equatable, Sendable {
    case invalidTokenFormat
    case unauthorizedToken
    case networkUnavailable
    case keychainFailure(Int32)
}
