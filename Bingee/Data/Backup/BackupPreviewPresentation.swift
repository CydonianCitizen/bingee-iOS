import Foundation

struct BackupPreviewPresentation: Equatable, Sendable {
    let replaceWarning: String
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
    let incomingListTexts: [String]
    let currentTexts: [String]
}

enum BackupPreviewPresenter {
    /// Product version shown in the app. The interoperable JSON still uses schemaVersion 4.
    static let displayVersion = 1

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

        return BackupPreviewPresentation(
            replaceWarning: localizedString("backup.preview.replace_warning", bundle: locBundle),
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
            incomingListTexts: listTexts(preview.incoming, bundle: locBundle, locale: locale),
            currentTexts: summaryTexts(preview.current, bundle: locBundle, locale: locale)
        )
    }

    private static func listTexts(_ summary: BackupContentsSummary?, bundle: Bundle, locale: Locale) -> [String] {
        guard let summary else { return [] }
        return [("backup.preview.count.lists", summary.lists),
                ("backup.preview.count.list_items", summary.items),
                ("backup.preview.count.list_only", summary.listOnly)].map {
            formatCount($0.0, $0.1, bundle: bundle, locale: locale)
        }
    }

    private static func summaryTexts(_ summary: BackupContentsSummary?, bundle: Bundle, locale: Locale) -> [String] {
        guard let summary else { return [] }
        let counts = [("titles", summary.titles), ("library", summary.library),
                      ("favorites", summary.favorites), ("ratings", summary.ratings),
                      ("movie_progress", summary.movieWatches), ("series_progress", summary.completions),
                      ("episode_progress", summary.episodes), ("abandoned_series", summary.abandoned)]
        return counts.map { formatCount("backup.preview.count." + $0.0, $0.1, bundle: bundle, locale: locale) }
            + listTexts(summary, bundle: bundle, locale: locale)
    }

    static func describeFailure(_ failure: BackupV4Error, language: PortablePreferences.Language,
                                bundle: Bundle = .main) -> String {
        let key = switch failure {
        case .unreadable: "backup.error.unreadable"
        case .sizeLimitExceeded: "backup.error.too_large"
        case .invalidUTF8: "backup.error.invalid_utf8"
        case .malformedJSON: "backup.error.malformed_json"
        case .duplicateProperty: "backup.error.duplicate_property"
        case .invalidFormatID: "backup.error.wrong_format"
        case .unsupportedVersion: "backup.error.unsupported_version"
        case .invalidStructure: "backup.error.invalid_structure"
        case .invalidTimestamp: "backup.error.invalid_timestamp"
        case .invalidCivilDate: "backup.error.invalid_date"
        case .limitExceeded: "backup.error.parser_limit_exceeded"
        case .duplicateIdentity: "backup.error.duplicate_identity"
        case .conflictingReference: "backup.error.conflicting_reference"
        }
        return localizedString(key, bundle: localizedBundle(for: language, in: bundle))
    }

    static func exportError(_ error: Error, language: PortablePreferences.Language) -> String {
        let key = switch error as? BackupV4OperationalError {
        case .invalidYear: "backup.export.year"
        case .invalidData: "backup.export.data"
        case .limitExceeded: "backup.export.limit"
        default: "Unable to export backup."
        }
        return localizedString(key, bundle: localizedBundle(for: language, in: .main))
    }

    static func describeStalePlan(
        language: PortablePreferences.Language,
        bundle: Bundle = .main
    ) -> String {
        localizedString("backup.restore.stale_plan", bundle: localizedBundle(for: language, in: bundle))
    }

    // MARK: - Helpers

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

}
