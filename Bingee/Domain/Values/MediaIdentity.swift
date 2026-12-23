public enum ExternalProvider: String, Sendable {
    case tmdb = "TMDB"
    case imdb = "IMDB"
    case tvdb = "TVDB"
    case tvTime = "TV_TIME"
}

public struct ExternalIdentifier: Hashable, Comparable, Sendable {
    public let provider: ExternalProvider
    public let canonical: ExactText

    public init?(provider: ExternalProvider, literal: String) {
        guard !literal.isEmpty else { return nil }
        if provider == .tmdb {
            guard literal.utf16.count <= 8192,
                  literal.utf8.allSatisfy({ (48...57).contains($0) })
            else { return nil }
            let digits = String(decoding: literal.utf8.drop(while: { $0 == 48 }), as: UTF8.self)
            guard Int64(digits) != nil else { return nil }
            canonical = ExactText(digits)
        } else {
            canonical = ExactText(literal)
        }
        self.provider = provider
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.provider.rawValue, lhs.canonical) < (rhs.provider.rawValue, rhs.canonical)
    }
}

/// Retains the received spelling alongside the normalized identifier for diagnostics.
public struct ExternalIDSpelling: Hashable, Sendable {
    public let literal: ExactText
    public let identifier: ExternalIdentifier

    public init?(provider: ExternalProvider, literal: String) {
        guard let identifier = ExternalIdentifier(provider: provider, literal: literal) else { return nil }
        self.literal = ExactText(literal)
        self.identifier = identifier
    }
}

public extension MediaKind {
    init?(portableName: String) {
        switch portableName {
        case "MOVIE": self = .movie
        case "SERIES": self = .tvSeries
        default: return nil
        }
    }

    var portableName: String { self == .movie ? "MOVIE" : "SERIES" }
}

public struct MediaReference: Hashable, Comparable, Sendable {
    public let kind: MediaKind
    public let identifier: ExternalIdentifier

    public init(kind: MediaKind, identifier: ExternalIdentifier) {
        self.kind = kind
        self.identifier = identifier
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.identifier, lhs.kind.portableName) < (rhs.identifier, rhs.kind.portableName)
    }
}

public struct MediaAliases: Hashable, Sendable {
    public let primary: MediaReference
    public let references: [MediaReference]

    // Unmarked references (including legacy backups) retain their canonical text order.
    public init?(_ references: [MediaReference]) {
        guard let primary = references.min() else { return nil }
        self.init(references, primary: primary)
    }

    init?(_ references: [MediaReference], primary: MediaReference) {
        let sorted = references.sorted()
        guard sorted.contains(primary),
              sorted.allSatisfy({ $0.kind == primary.kind }),
              Set(sorted).count == sorted.count
        else { return nil }
        self.primary = primary
        self.references = sorted
    }
}

public enum MediaIDNamespace {}
public enum SeasonIDNamespace {}
public enum EpisodeIDNamespace {}

public struct LocalID<Namespace>: Hashable, Sendable {
    public let value: Int64

    public init(_ value: Int64) {
        self.value = value
    }
}

public typealias MediaLocalID = LocalID<MediaIDNamespace>
public typealias SeasonLocalID = LocalID<SeasonIDNamespace>
public typealias EpisodeLocalID = LocalID<EpisodeIDNamespace>

public struct ChildReference<Namespace>: Hashable, Comparable, Sendable {
    public let identifier: ExternalIdentifier

    public init(identifier: ExternalIdentifier) {
        self.identifier = identifier
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.identifier < rhs.identifier
    }
}

public typealias SeasonReference = ChildReference<SeasonIDNamespace>
public typealias EpisodeReference = ChildReference<EpisodeIDNamespace>

public struct SeasonNumber: Hashable, Comparable, Sendable {
    public let value: Int32

    public init?(_ value: Int32) {
        guard value >= 0 else { return nil }
        self.value = value
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

public struct EpisodeNumber: Hashable, Comparable, Sendable {
    public let value: Int32

    public init?(_ value: Int32) {
        guard value > 0 else { return nil }
        self.value = value
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

public struct SeasonIdentity: Hashable, Sendable {
    public let reference: SeasonReference
    public let series: MediaReference
    public let number: SeasonNumber

    public init?(reference: SeasonReference, series: MediaReference, number: SeasonNumber) {
        guard series.kind == .tvSeries else { return nil }
        self.reference = reference
        self.series = series
        self.number = number
    }
}

public struct EpisodeIdentity: Hashable, Sendable {
    public let reference: EpisodeReference
    public let season: SeasonReference
    public let number: EpisodeNumber

    public init(reference: EpisodeReference, season: SeasonReference, number: EpisodeNumber) {
        self.reference = reference
        self.season = season
        self.number = number
    }
}
