import Foundation

/// Typed production status independent of localized provider wire strings (M4.03 / specs/TMDB.md).
public enum ProductionStatus: String, Hashable, CaseIterable, Sendable {
    case rumored = "Rumored"
    case planned = "Planned"
    case inProduction = "In Production"
    case postProduction = "Post Production"
    case released = "Released"
    case returningSeries = "Returning Series"
    case pilot = "Pilot"
    case ended = "Ended"
    case canceled = "Canceled"
    case unknown = "Unknown"

    public init(tmdbStatus raw: String?) {
        guard let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !normalized.isEmpty
        else {
            self = .unknown
            return
        }
        switch normalized {
        case "rumored":
            self = .rumored
        case "planned":
            self = .planned
        case "in production":
            self = .inProduction
        case "post production":
            self = .postProduction
        case "released":
            self = .released
        case "returning series":
            self = .returningSeries
        case "pilot":
            self = .pilot
        case "ended":
            self = .ended
        case "canceled", "cancelled":
            self = .canceled
        default:
            self = .unknown
        }
    }

    public var canonicalTMDBName: String? {
        self == .unknown ? nil : rawValue
    }

    public var completionWording: SeriesCompletionWording {
        SeriesCompletionWording(productionStatus: canonicalTMDBName)
    }
}

public extension PortablePreferences.Language {
    /// Effective TMDB v3 `language` query parameter (`en-US` or `it-IT`).
    var tmdbLanguageTag: String {
        switch self {
        case .english: "en-US"
        case .italian: "it-IT"
        }
    }
}
