import Foundation

/// Headless localized presentation data for import previews, D-02 import-only notices,
/// normalization disclosures, and operational diagnostics. Independent of SwiftUI.
struct BackupPreviewPresentation: Equatable, Sendable {
    let replaceWarning: String
    let importOnlyWarning: String?
    let titleCountText: String
    let seasonCountText: String
    let episodeCountText: String
    let libraryCountText: String
    let favoriteCountText: String
    let ratingCountText: String
    let movieProgressCountText: String
    let seriesProgressCountText: String
    let episodeProgressCountText: String
    let abandonedSeriesCountText: String
    let blockingReasonDescriptions: [String]
    let normalizationDescriptions: [String]
}

enum BackupPreviewPresenter {
    static func localExportTime(_ instant: PortableInstant, locale: Locale, timeZone: TimeZone) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(instant.epochSeconds))
        guard date >= Date.distantPast, date <= Date.distantFuture else { return instant.iso8601 }
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
            .timeZone(.localizedGMT(.short)).locale(locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func present(
        _ preview: BackupImportPreview,
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> BackupPreviewPresentation {
        let locBundle = localizedBundle(for: language, in: bundle)
        let locale = Locale(identifier: languageCode(for: language))
        let counts = preview.counts

        let blockingDescriptions = preview.exportEligibility.importOnlyReasons.map {
            describeBlockingReason($0, bundle: locBundle, locale: locale)
        }

        var normalizationDescriptions: [String] = []
        let norm = preview.normalizations
        if norm.legacyPreferencesDefaulted {
            normalizationDescriptions.append(
                localizedString("backup.normalization.legacy_preferences_defaulted", bundle: locBundle)
            )
        }
        if norm.tmdbLeadingZerosCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.tmdb_leading_zeros", norm.tmdbLeadingZerosCount, bundle: locBundle, locale: locale)
            )
        }
        if norm.nonCanonicalNumericCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.non_canonical_numeric", norm.nonCanonicalNumericCount, bundle: locBundle, locale: locale)
            )
        }
        if norm.nonCanonicalInstantCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.non_canonical_instant", norm.nonCanonicalInstantCount, bundle: locBundle, locale: locale)
            )
        }
        if norm.unsupportedArtworkStrippedCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.unsupported_artwork_stripped", norm.unsupportedArtworkStrippedCount, bundle: locBundle, locale: locale)
            )
        }
        if norm.legacyGenreIdentityOmittedCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.legacy_genre_identity_omitted", norm.legacyGenreIdentityOmittedCount, bundle: locBundle, locale: locale)
            )
        }
        if norm.unknownFieldsIgnoredCount > 0 {
            normalizationDescriptions.append(
                formatCount("backup.normalization.unknown_fields_ignored", norm.unknownFieldsIgnoredCount, bundle: locBundle, locale: locale)
            )
        }

        return BackupPreviewPresentation(
            replaceWarning: localizedString("backup.preview.replace_warning", bundle: locBundle),
            importOnlyWarning: preview.requiresImportOnlyConfirmation
                ? localizedString("backup.preview.import_only_warning", bundle: locBundle)
                : nil,
            titleCountText: formatCount("backup.preview.count.titles", counts.media, bundle: locBundle, locale: locale),
            seasonCountText: formatCount("backup.preview.count.seasons", counts.seasons, bundle: locBundle, locale: locale),
            episodeCountText: formatCount("backup.preview.count.episodes", counts.episodes, bundle: locBundle, locale: locale),
            libraryCountText: formatCount("backup.preview.count.library", counts.library, bundle: locBundle, locale: locale),
            favoriteCountText: formatCount("backup.preview.count.favorites", preview.favoriteCount, bundle: locBundle, locale: locale),
            ratingCountText: formatCount("backup.preview.count.ratings", counts.ratings, bundle: locBundle, locale: locale),
            movieProgressCountText: formatCount("backup.preview.count.movie_progress", counts.movieProgress, bundle: locBundle, locale: locale),
            seriesProgressCountText: formatCount("backup.preview.count.series_progress", counts.seriesProgress, bundle: locBundle, locale: locale),
            episodeProgressCountText: formatCount("backup.preview.count.episode_progress", counts.episodeProgress, bundle: locBundle, locale: locale),
            abandonedSeriesCountText: formatCount("backup.preview.count.abandoned_series", counts.abandonedSeries, bundle: locBundle, locale: locale),
            blockingReasonDescriptions: blockingDescriptions,
            normalizationDescriptions: normalizationDescriptions
        )
    }

    static func describeBlockingReason(
        _ reason: BackupExportBlockingReason,
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> String {
        let locBundle = localizedBundle(for: language, in: bundle)
        let locale = Locale(identifier: languageCode(for: language))
        return describeBlockingReason(reason, bundle: locBundle, locale: locale)
    }

    static func describeFailure(
        _ failure: BackupFailure,
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> String {
        if failure.code.isDefensiveParserLimit {
            let locBundle = localizedBundle(for: language, in: bundle)
            return localizedString("backup.error.parser_limit_exceeded", bundle: locBundle)
        }
        return describeErrorCategory(failure.category, language: language, bundle: bundle)
    }

    static func describeErrorCategory(
        _ category: BackupErrorCategory,
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> String {
        let locBundle = localizedBundle(for: language, in: bundle)
        let key: String
        switch category {
        case .unreadable: key = "backup.error.unreadable"
        case .tooLarge: key = "backup.error.too_large"
        case .invalidUTF8: key = "backup.error.invalid_utf8"
        case .malformedJSON: key = "backup.error.malformed_json"
        case .wrongFormat: key = "backup.error.wrong_format"
        case .unsupportedVersion: key = "backup.error.unsupported_version"
        case .invalidStructure: key = "backup.error.invalid_structure"
        case .validation: key = "backup.error.validation"
        case .duplicateIdentity: key = "backup.error.duplicate_identity"
        case .conflictingReference: key = "backup.error.conflicting_reference"
        case .missingReference: key = "backup.error.missing_reference"
        }
        return localizedString(key, bundle: locBundle)
    }

    static func describeStalePlan(
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> String {
        localizedString("backup.restore.stale_plan", bundle: localizedBundle(for: language, in: bundle))
    }

    // MARK: - Helpers

    private static func describeBlockingReason(
        _ reason: BackupExportBlockingReason,
        bundle: Bundle,
        locale: Locale
    ) -> String {
        switch reason {
        case .episodesExceedV3Limit(let actual, let limit):
            return formatTwoInts("backup.blocking.episodes_exceed_v3_limit", actual, limit, bundle: bundle, locale: locale)
        case .episodeProgressExceedV3Limit(let actual, let limit):
            return formatTwoInts("backup.blocking.episode_progress_exceed_v3_limit", actual, limit, bundle: bundle, locale: locale)
        case .recordCapExceeded(_, let actual, let limit):
            return formatTwoInts("backup.blocking.record_cap_exceeded", actual, limit, bundle: bundle, locale: locale)
        case .metadataOnlyMedia(let entries):
            return formatCount("backup.blocking.metadata_only_media", entries.count, bundle: bundle, locale: locale)
        case .positiveSeriesRuntime(let entries):
            return formatCount("backup.blocking.positive_series_runtime", entries.count, bundle: bundle, locale: locale)
        case .watchedDateCutoff(_, let earliestSafeExportAt):
            let format = localizedString("backup.blocking.watched_date_cutoff", bundle: bundle)
            return String(format: format, locale: locale, earliestSafeExportAt.iso8601)
        case .encodedBytesExceedLimit(let limit, let minimumObservedBytes):
            return formatTwoInts("backup.blocking.encoded_bytes_exceed_limit", limit, minimumObservedBytes, bundle: bundle, locale: locale)
        case .unsupportedExternalProvider:
            return localizedString("backup.blocking.unsupported_provider", bundle: bundle)
        }
    }

    private static func languageCode(for language: PortablePreferences.Language) -> String {
        switch language {
        case .english: return "en"
        case .italian: return "it"
        }
    }

    private static func localizedBundle(for language: PortablePreferences.Language, in bundle: Bundle) -> Bundle {
        let code = languageCode(for: language)
        if let path = bundle.path(forResource: code, ofType: "lproj"),
           let subBundle = Bundle(path: path)
        {
            return subBundle
        }
        return bundle
    }

    private static func localizedString(_ key: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    private static func formatCount(_ key: String, _ count: Int, bundle: Bundle, locale: Locale) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: locale, Int64(count))
    }

    private static func formatTwoInts(_ key: String, _ first: Int, _ second: Int, bundle: Bundle, locale: Locale) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: locale, Int64(first), Int64(second))
    }
}
