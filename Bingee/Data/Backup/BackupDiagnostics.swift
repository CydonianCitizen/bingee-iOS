import Foundation

/// Canonical error categories defined by BACKUP-002.
enum BackupErrorCategory: String, CaseIterable, Hashable, Sendable {
    case unreadable = "UNREADABLE"
    case tooLarge = "TOO_LARGE"
    case invalidUTF8 = "INVALID_UTF8"
    case malformedJSON = "MALFORMED_JSON"
    case wrongFormat = "WRONG_FORMAT"
    case unsupportedVersion = "UNSUPPORTED_VERSION"
    case invalidStructure = "INVALID_STRUCTURE"
    case validation = "VALIDATION"
    case duplicateIdentity = "DUPLICATE_IDENTITY"
    case conflictingReference = "CONFLICTING_REFERENCE"
    case missingReference = "MISSING_REFERENCE"
}

/// Processing boundary where a backup failure occurred.
enum BackupFailureStage: String, Hashable, Sendable {
    case acquisition = "ACQUISITION"
    case parse = "PARSE"
    case decode = "DECODE"
    case validation = "VALIDATION"
    case exportValidation = "EXPORT_VALIDATION"
    case encode = "ENCODE"
}

/// Machine-readable diagnostic codes kept independent of UI presentation copy.
enum BackupDiagnosticCode: String, Hashable, Sendable {
    // Acquisition
    case fileUnreadable = "FILE_UNREADABLE"
    case byteLimitExceeded = "BYTE_LIMIT_EXCEEDED"
    case invalidUTF8Sequence = "INVALID_UTF8_SEQUENCE"

    // Strict JSON parsing
    case jsonSyntaxError = "JSON_SYNTAX_ERROR"
    case truncatedInput = "TRUNCATED_INPUT"
    case trailingData = "TRAILING_DATA"
    case duplicateObjectMember = "DUPLICATE_OBJECT_MEMBER"
    case invalidStringEscape = "INVALID_STRING_ESCAPE"
    case unescapedControlCharacter = "UNESCAPED_CONTROL_CHARACTER"
    case unpairedSurrogate = "UNPAIRED_SURROGATE"
    case nestingDepthExceeded = "NESTING_DEPTH_EXCEEDED"
    case tokenComplexityExceeded = "TOKEN_COMPLEXITY_EXCEEDED"
    case numericTokenTooLong = "NUMERIC_TOKEN_TOO_LONG"
    case objectKeyTooLong = "OBJECT_KEY_TOO_LONG"
    case tooManyUnknownKeys = "TOO_MANY_UNKNOWN_KEYS"

    // Envelope & Wire structure
    case wrongFormatID = "WRONG_FORMAT_ID"
    case unsupportedSchemaVersion = "UNSUPPORTED_SCHEMA_VERSION"
    case missingRequiredField = "MISSING_REQUIRED_FIELD"
    case unexpectedNull = "UNEXPECTED_NULL"
    case wrongValueType = "WRONG_VALUE_TYPE"
    case nonIntegralNumber = "NON_INTEGRAL_NUMBER"
    case integerOverflow = "INTEGER_OVERFLOW"
    case excessiveExponent = "EXCESSIVE_EXPONENT"
    case unknownEnumValue = "UNKNOWN_ENUM_VALUE"
    case invalidTimestamp = "INVALID_TIMESTAMP"
    case invalidCivilDate = "INVALID_CIVIL_DATE"
    case stringTooLong = "STRING_TOO_LONG"
    case recordLimitExceeded = "RECORD_LIMIT_EXCEEDED"
    case tooManyExternalRefs = "TOO_MANY_EXTERNAL_REFS"
    case tooManyGenres = "TOO_MANY_GENRES"

    // Semantic validation & graph resolution
    case urlTooLong = "URL_TOO_LONG"
    case blankLabel = "BLANK_LABEL"
    case invalidTMDBIdentifier = "INVALID_TMDB_IDENTIFIER"
    case emptyExternalRefs = "EMPTY_EXTERNAL_REFS"
    case primaryNotInAliases = "PRIMARY_NOT_IN_ALIASES"
    case duplicateAliasWithinMedia = "DUPLICATE_ALIAS_WITHIN_MEDIA"
    case duplicateMediaDeclaration = "DUPLICATE_MEDIA_DECLARATION"
    case duplicateSeasonReference = "DUPLICATE_SEASON_REFERENCE"
    case duplicateSeasonPosition = "DUPLICATE_SEASON_POSITION"
    case duplicateEpisodeReference = "DUPLICATE_EPISODE_REFERENCE"
    case duplicateEpisodePosition = "DUPLICATE_EPISODE_POSITION"
    case duplicatePersonalFact = "DUPLICATE_PERSONAL_FACT"
    case ambiguousUntypedReference = "AMBIGUOUS_UNTYPED_REFERENCE"
    case mediaKindMismatch = "MEDIA_KIND_MISMATCH"
    case missingMediaReference = "MISSING_MEDIA_REFERENCE"
    case missingSeasonReference = "MISSING_SEASON_REFERENCE"
    case missingEpisodeReference = "MISSING_EPISODE_REFERENCE"
    case abandonedSeriesNotInLibrary = "ABANDONED_SERIES_NOT_IN_LIBRARY"
    case favoriteTimestampWithoutFavorite = "FAVORITE_TIMESTAMP_WITHOUT_FAVORITE"
    case nonPositiveRuntime = "NON_POSITIVE_RUNTIME"
    case negativeSeasonNumber = "NEGATIVE_SEASON_NUMBER"
    case negativeEpisodeCount = "NEGATIVE_EPISODE_COUNT"
    case nonPositiveEpisodeNumber = "NON_POSITIVE_EPISODE_NUMBER"
    case knownEmptySeasonInconsistent = "KNOWN_EMPTY_SEASON_INCONSISTENT"
    case knownEmptySeasonHasEpisodes = "KNOWN_EMPTY_SEASON_HAS_EPISODES"
    case invalidRatingRange = "INVALID_RATING_RANGE"
    case invalidRatingOrder = "INVALID_RATING_ORDER"
    case invalidNotificationLeadDays = "INVALID_NOTIFICATION_LEAD_DAYS"
    case futureWatchedDate = "FUTURE_WATCHED_DATE"
    case invalidGenreIdentityPair = "INVALID_GENRE_IDENTITY_PAIR"
    case nonPositiveGenreID = "NON_POSITIVE_GENRE_ID"
    case unsupportedExternalProvider = "UNSUPPORTED_EXTERNAL_PROVIDER"

    // Export blocking
    case exportBlocked = "EXPORT_BLOCKED"
    case encodedBytesExceedLimit = "ENCODED_BYTES_EXCEED_LIMIT"

    /// True for D-02.1 defensive parser resource limits, distinct from malformed JSON syntax.
    var isDefensiveParserLimit: Bool {
        switch self {
        case .nestingDepthExceeded,
             .tokenComplexityExceeded,
             .numericTokenTooLong,
             .objectKeyTooLong,
             .tooManyUnknownKeys:
            return true
        default:
            return false
        }
    }
}

/// Typed, non-sensitive diagnostic failure produced by the backup codec, validator, or writer.
struct BackupFailure: Error, Equatable, Sendable, CustomStringConvertible {
    let category: BackupErrorCategory
    let stage: BackupFailureStage
    let code: BackupDiagnosticCode
    let path: String
    let detail: String

    init(
        category: BackupErrorCategory,
        stage: BackupFailureStage,
        code: BackupDiagnosticCode,
        path: String = "$",
        detail: String
    ) {
        self.category = category
        self.stage = stage
        self.code = code
        self.path = path
        self.detail = detail
    }

    var description: String {
        "[\(category.rawValue)/\(stage.rawValue)/\(code.rawValue)] at \(path): \(detail)"
    }
}

/// Authorized deterministic normalization applied while decoding/validating a noncanonical backup.
enum BackupNormalizationNotice: Hashable, Sendable {
    case tmdbLeadingZerosNormalized(path: String, canonical: ExternalIdentifier)
    case nonCanonicalNumericInteger(path: String)
    case nonCanonicalInstantSpelling(path: String)
    case unsupportedArtworkStripped(path: String)
    case legacyGenreIdentityOmitted(path: String)
    case legacyPreferencesDefaulted(sourceVersion: PortableStore.ImportVersion)
    case unknownFieldIgnored(path: String)
}

/// Bounded summary of authorized normalizations recorded during import decode and validation.
struct BackupNormalizationSummary: Equatable, Sendable {
    var tmdbLeadingZerosCount = 0
    var nonCanonicalNumericCount = 0
    var nonCanonicalInstantCount = 0
    var unsupportedArtworkStrippedCount = 0
    var legacyGenreIdentityOmittedCount = 0
    var legacyPreferencesDefaulted = false
    var unknownFieldsIgnoredCount = 0
    var notices: [BackupNormalizationNotice] = []
    var truncatedNoticeCount = 0

    var hasAnyNormalization: Bool {
        tmdbLeadingZerosCount > 0 ||
            nonCanonicalNumericCount > 0 ||
            nonCanonicalInstantCount > 0 ||
            unsupportedArtworkStrippedCount > 0 ||
            legacyGenreIdentityOmittedCount > 0 ||
            legacyPreferencesDefaulted ||
            unknownFieldsIgnoredCount > 0
    }

    mutating func record(_ notice: BackupNormalizationNotice) {
        switch notice {
        case .tmdbLeadingZerosNormalized:
            tmdbLeadingZerosCount += 1
        case .nonCanonicalNumericInteger:
            nonCanonicalNumericCount += 1
        case .nonCanonicalInstantSpelling:
            nonCanonicalInstantCount += 1
        case .unsupportedArtworkStripped:
            unsupportedArtworkStrippedCount += 1
        case .legacyGenreIdentityOmitted:
            legacyGenreIdentityOmittedCount += 1
        case .legacyPreferencesDefaulted:
            legacyPreferencesDefaulted = true
        case .unknownFieldIgnored:
            unknownFieldsIgnoredCount += 1
        }
        if notices.count < BackupLimits.maxDetailedNormalizationNotices {
            notices.append(notice)
        } else {
            truncatedNoticeCount += 1
        }
    }
}

/// Portable top-level array collection identifier for record-cap diagnostics.
enum PortableRecordCollection: String, CaseIterable, Hashable, Sendable {
    case media
    case seasons
    case episodes
    case library
    case movieProgress
    case seriesProgress
    case abandonedSeries
    case episodeProgress
    case ratings
}

/// Per-entity detail for a metadata-only title blocking lossless v3 export.
struct MetadataOnlyBlockingEntry: Hashable, Sendable {
    let reference: MediaReference
    let sourceVersion: PortableStore.ImportVersion

    init(
        reference: MediaReference,
        sourceVersion: PortableStore.ImportVersion
    ) {
        self.reference = reference
        self.sourceVersion = sourceVersion
    }
}

/// Per-entity detail for a series carrying positive runtime that canonical v3 cannot emit.
struct PositiveSeriesRuntimeBlockingEntry: Hashable, Sendable {
    let reference: MediaReference
    let runtime: RuntimeMinutes
    let sourceVersion: PortableStore.ImportVersion?

    init(
        reference: MediaReference,
        runtime: RuntimeMinutes,
        sourceVersion: PortableStore.ImportVersion? = nil
    ) {
        self.reference = reference
        self.runtime = runtime
        self.sourceVersion = sourceVersion
    }
}

/// Typed reasons a valid portable state cannot be safely exported as canonical v3.
enum BackupExportBlockingReason: Equatable, Sendable {
    case episodesExceedV3Limit(actual: Int, limit: Int)
    case episodeProgressExceedV3Limit(actual: Int, limit: Int)
    case recordCapExceeded(collection: PortableRecordCollection, actual: Int, limit: Int)
    case metadataOnlyMedia([MetadataOnlyBlockingEntry])
    case positiveSeriesRuntime([PositiveSeriesRuntimeBlockingEntry])
    case watchedDateCutoff(exportedAt: PortableInstant, earliestSafeExportAt: PortableInstant)
    case encodedBytesExceedLimit(limit: Int, minimumObservedBytes: Int)
    case unsupportedExternalProvider(path: String, provider: ExternalProvider)
}

/// Export eligibility verdict separating valid import acceptance from lossless v3 exportability.
struct BackupExportEligibility: Equatable, Sendable {
    let blockingReasons: [BackupExportBlockingReason]
    let estimatedEncodedBytes: Int?

    init(blockingReasons: [BackupExportBlockingReason], estimatedEncodedBytes: Int? = nil) {
        self.blockingReasons = blockingReasons
        self.estimatedEncodedBytes = estimatedEncodedBytes
    }

    var isExportable: Bool { blockingReasons.isEmpty }
    var importOnlyReasons: [BackupExportBlockingReason] {
        blockingReasons.filter { reason in
            if case .watchedDateCutoff = reason { return false }
            return true
        }
    }

    var temporaryReasons: [BackupExportBlockingReason] {
        blockingReasons.filter { reason in
            if case .watchedDateCutoff = reason { return true }
            return false
        }
    }

    var isImportOnly: Bool { !importOnlyReasons.isEmpty }
    var isTemporarilyBlocked: Bool { !temporaryReasons.isEmpty }
}

/// Error thrown by canonical v3 export when pre-encode validation fails or export is blocked.
enum BackupExportError: Error, Equatable, Sendable {
    case invalidGraph(BackupFailure)
    case blocked(BackupExportEligibility)
}
