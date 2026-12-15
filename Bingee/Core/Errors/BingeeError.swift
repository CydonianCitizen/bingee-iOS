import Foundation

public enum BingeeError: Error, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    case missingCredentials
    case invalidTokenFormat
    case unauthorizedToken
    case invalidRemoteResponse, missingData, rateLimited, remoteServiceFailure, unknown
    case networkUnavailable
    case keychainFailure(Int32)

    public var description: String {
        switch self {
        case .missingCredentials: "BingeeError.missingCredentials"
        case .invalidTokenFormat: "BingeeError.invalidTokenFormat"
        case .unauthorizedToken: "BingeeError.unauthorizedToken"
        case .invalidRemoteResponse: "BingeeError.invalidRemoteResponse"
        case .missingData: "BingeeError.missingData"
        case .rateLimited: "BingeeError.rateLimited"
        case .remoteServiceFailure: "BingeeError.remoteServiceFailure"
        case .unknown: "BingeeError.unknown"
        case .networkUnavailable: "BingeeError.networkUnavailable"
        case .keychainFailure(let status): "BingeeError.keychainFailure(\(status))"
        }
    }

    public var debugDescription: String { description }
}
