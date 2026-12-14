import Foundation

/// Pure domain policy governing episode spoiler visibility across rows, detail screens,
/// next-episode summaries, still placeholders, and VoiceOver labels/values/hints (F-18 / DOMAIN-PREF-001).
public enum EpisodeSpoilerPolicy {
    /// Unwatched episodes (regular, future, and specials) hide spoilers when `hideEpisodeSpoilers` is enabled.
    /// Watched episodes keep their title, overview, and still artwork visible.
    public static func shouldHideDetails(hideEpisodeSpoilers: Bool, isWatched: Bool) -> Bool {
        hideEpisodeSpoilers && !isWatched
    }

    /// Canonical compact episode identifier (`S1 E3` for regular episodes, `Special E1` for season 0).
    public static func episodeCode(seasonNumber: SeasonNumber, episodeNumber: EpisodeNumber) -> String {
        if seasonNumber.value == 0 {
            return "Special E\(episodeNumber.value)"
        }
        return "S\(seasonNumber.value) E\(episodeNumber.value)"
    }

    /// Returns the displayable episode title or `nil` when spoilers are hidden or the raw title is empty.
    public static func visibleTitle(
        rawTitle: ExactText,
        hideEpisodeSpoilers: Bool,
        isWatched: Bool
    ) -> String? {
        guard !shouldHideDetails(hideEpisodeSpoilers: hideEpisodeSpoilers, isWatched: isWatched) else {
            return nil
        }
        let trimmed = rawTitle.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : rawTitle.string
    }

    /// Returns the displayable episode overview or `nil` when spoilers are hidden or no overview exists.
    public static func visibleOverview(
        rawOverview: ExactText?,
        hideEpisodeSpoilers: Bool,
        isWatched: Bool
    ) -> String? {
        guard !shouldHideDetails(hideEpisodeSpoilers: hideEpisodeSpoilers, isWatched: isWatched),
              let rawOverview
        else {
            return nil
        }
        let trimmed = rawOverview.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : rawOverview.string
    }

    /// True when the episode still image must remain spoiler-masked (unwatched + hideEpisodeSpoilers).
    public static func shouldHideStill(hideEpisodeSpoilers: Bool, isWatched: Bool) -> Bool {
        shouldHideDetails(hideEpisodeSpoilers: hideEpisodeSpoilers, isWatched: isWatched)
    }

    /// Builds an accessibility label that never leaks hidden titles or overviews when spoiler protection is active.
    public static func accessibleEpisodeLabel(
        seasonNumber: SeasonNumber,
        episodeNumber: EpisodeNumber,
        rawTitle: ExactText,
        isWatched: Bool,
        isFuture: Bool,
        hideEpisodeSpoilers: Bool,
        airDateText: String?,
        hiddenSpoilerLabel: String,
        watchedStatusLabel: String,
        unwatchedStatusLabel: String,
        upcomingStatusLabel: String
    ) -> String {
        var parts: [String] = [episodeCode(seasonNumber: seasonNumber, episodeNumber: episodeNumber)]
        if shouldHideDetails(hideEpisodeSpoilers: hideEpisodeSpoilers, isWatched: isWatched) {
            parts.append(hiddenSpoilerLabel)
        } else if let title = visibleTitle(
            rawTitle: rawTitle,
            hideEpisodeSpoilers: hideEpisodeSpoilers,
            isWatched: isWatched
        ) {
            parts.append(title)
        }
        if let airDateText, !airDateText.isEmpty {
            parts.append(airDateText)
        }
        if isWatched {
            parts.append(watchedStatusLabel)
        } else if isFuture {
            parts.append(upcomingStatusLabel)
        } else {
            parts.append(unwatchedStatusLabel)
        }
        return parts.joined(separator: ", ")
    }
}

/// UTC-pinned proleptic Gregorian bridge between domain `CivilDate` values and SwiftUI `DatePicker` / formatting.
/// Uses UTC noon (12:00:00Z) to guarantee timezone-invariant civil-day round-trips without local-midnight shifts.
public enum CivilDatePickerBridge {
    public static let utcTimeZone = TimeZone(secondsFromGMT: 0)!

    public static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utcTimeZone
        return calendar
    }

    /// Converts a `CivilDate` in standard Gregorian picker years (1...9999) to UTC noon `Date`.
    public static func date(from civilDate: CivilDate) -> Date? {
        guard (1...9999).contains(civilDate.year) else { return nil }
        var components = DateComponents()
        components.calendar = utcCalendar
        components.timeZone = utcTimeZone
        components.year = Int(civilDate.year)
        components.month = Int(civilDate.month)
        components.day = Int(civilDate.day)
        components.hour = 12
        components.minute = 0
        components.second = 0
        return utcCalendar.date(from: components)
    }

    /// Extracts the exact UTC Gregorian `CivilDate` from a `Date` selected in a UTC-pinned `DatePicker`.
    public static func civilDate(from date: Date) -> CivilDate? {
        let components = utcCalendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day
        else {
            return nil
        }
        return CivilDate(year: Int32(year), month: Int32(month), day: Int32(day))
    }

    /// Builds a valid closed `Date` range for `DatePicker` bounded by optional `lowerBound` and `upperBound`.
    public static func pickerRange(lowerBound: CivilDate?, upperBound: CivilDate) -> ClosedRange<Date>? {
        guard let upper = date(from: upperBound) else { return nil }
        if let lowerBound {
            let effectiveLower = min(lowerBound, upperBound)
            guard let lower = date(from: effectiveLower) else { return nil }
            return lower...upper
        }
        guard let fallbackLower = date(from: CivilDate(year: 1900, month: 1, day: 1)!) else {
            return nil
        }
        return min(fallbackLower, upper)...upper
    }

    /// Formats a `CivilDate` without shifting by the device local timezone; falls back to ISO-8601 outside 1...9999.
    public static func formattedDate(
        _ civilDate: CivilDate,
        style: Date.FormatStyle.DateStyle = .abbreviated,
        locale: Locale
    ) -> String {
        guard let instant = date(from: civilDate) else { return civilDate.iso8601 }
        let formatStyle = Date.FormatStyle(
            date: style,
            time: .omitted,
            locale: locale,
            calendar: utcCalendar,
            timeZone: utcTimeZone
        )
        return instant.formatted(formatStyle)
    }

    /// Formats a known positive runtime in minutes without fabricating absent runtimes.
    public static func formattedRuntime(_ runtime: RuntimeMinutes, locale: Locale) -> String {
        let total = Int(runtime.value)
        let hours = total / 60
        let minutes = total % 60
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = hours > 0 ? (minutes > 0 ? [.hour, .minute] : [.hour]) : [.minute]
        var components = DateComponents()
        if hours > 0 { components.hour = hours }
        if minutes > 0 || hours == 0 { components.minute = minutes }
        return formatter.string(from: components) ?? "\(total) min"
    }
}

/// Pure mapping between the five collections, applicable media filters, and the six fixed portable
/// display-preference slots (DOMAIN-PREF-001 / F-21). Never introduces new portable preference slots.
public enum CollectionDisplayModePolicy {
    /// Only Watch Later, Watched, and Favorites can contain both movies and TV series.
    /// Watching and Abandoned are TV-series-only collections.
    public static func supportsMediaFilter(for collection: CollectionKind) -> Bool {
        switch collection {
        case .watchLater, .watched, .favorites:
            true
        case .watching, .abandoned:
            false
        }
    }

    /// Returns the portable preference slot(s) governed by `(collection, mediaFilter)`.
    /// Returns an empty array for series-only Watching/Abandoned (which have no portable slot).
    public static func portableSlots(
        for collection: CollectionKind,
        mediaFilter: CollectionMediaFilter
    ) -> [PortablePreferences.CollectionDisplayPreference] {
        switch (collection, mediaFilter) {
        case (.watched, .moviesOnly):
            [.watchedMovies]
        case (.watched, .seriesOnly):
            [.watchedTvSeries]
        case (.watched, .all):
            [.watchedMovies, .watchedTvSeries]
        case (.watchLater, .moviesOnly):
            [.watchLaterMovies]
        case (.watchLater, .seriesOnly):
            [.watchLaterTvSeries]
        case (.watchLater, .all):
            [.watchLaterMovies, .watchLaterTvSeries]
        case (.favorites, .moviesOnly):
            [.favoritesMovies]
        case (.favorites, .seriesOnly):
            [.favoritesTvSeries]
        case (.favorites, .all):
            [.favoritesMovies, .favoritesTvSeries]
        case (.watching, _), (.abandoned, _):
            []
        }
    }

    /// Resolves the effective display mode from the six portable slots (or ephemeral fallback when
    /// no single portable slot applies).
    public static func effectiveDisplayMode(
        for collection: CollectionKind,
        mediaFilter: CollectionMediaFilter,
        portableModes: PortablePreferences.DisplayModes,
        ephemeralMode: PortablePreferences.DisplayMode
    ) -> PortablePreferences.DisplayMode {
        let slots = portableSlots(for: collection, mediaFilter: mediaFilter)
        switch slots.count {
        case 1:
            return portableModes[slots[0]]
        case 2:
            let first = portableModes[slots[0]]
            let second = portableModes[slots[1]]
            return first == second ? first : ephemeralMode
        default:
            return ephemeralMode
        }
    }
}

/// Pure wording selector for series completion status per DOMAIN-PROGRESS-003.
/// Uses neutral wording when production status is unknown (offline portable metadata).
public enum SeriesCompletionWording: Hashable, Sendable {
    case neutral
    case endedSeries
    case ongoingCaughtUp

    public init(productionStatus: String?) {
        guard let normalized = productionStatus?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !normalized.isEmpty
        else {
            self = .neutral
            return
        }
        switch normalized {
        case "ended", "canceled", "cancelled":
            self = .endedSeries
        case "returning series", "in production", "planned", "pilot":
            self = .ongoingCaughtUp
        default:
            self = .neutral
        }
    }
}
