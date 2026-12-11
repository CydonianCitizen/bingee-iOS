import Foundation

/// Explicit clock and device-local civil-date context for restore-time `watchedDate` validation.
struct RestoreValidationContext: Equatable, Sendable {
    let restoreInstant: PortableInstant
    let restoreLocalDate: CivilDate

    init(restoreInstant: PortableInstant, restoreLocalDate: CivilDate) {
        self.restoreInstant = restoreInstant
        self.restoreLocalDate = restoreLocalDate
    }

    /// Derives the restore-device local civil date from an injected `PortableInstant` and `TimeZone`.
    static func make(restoreInstant: PortableInstant, timeZone: TimeZone) -> RestoreValidationContext {
        let offsetSeconds = Int64(
            timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(restoreInstant.epochSeconds)))
        )
        let localSeconds = restoreInstant.epochSeconds + offsetSeconds
        let localDay = GregorianDate.floorDivide(localSeconds, by: GregorianDate.secondsPerDay)
        let clampedDay = min(max(localDay, CivilDate.min.epochDay), CivilDate.max.epochDay)
        let localDate = CivilDate(epochDay: clampedDay) ?? .min
        return RestoreValidationContext(restoreInstant: restoreInstant, restoreLocalDate: localDate)
    }
}

/// Unvalidated domain-level portable graph supplied to export validation (e.g. from persistence or tests).
struct PortableBackupGraph: Equatable, Sendable {
    struct MediaInput: Equatable, Sendable {
        let metadata: MediaItem.PortableMetadata
        let facts: PortableStore.MediaFacts
        let retention: PortableStore.ImportRetention?

        init(
            metadata: MediaItem.PortableMetadata,
            facts: PortableStore.MediaFacts = .init(),
            retention: PortableStore.ImportRetention? = nil
        ) {
            self.metadata = metadata
            self.facts = facts
            self.retention = retention
        }
    }

    struct SeasonInput: Equatable, Sendable {
        let identity: SeasonIdentity
        let metadata: PortableStore.SeasonMetadata
        let coverage: SeasonCoverage

        init(
            identity: SeasonIdentity,
            metadata: PortableStore.SeasonMetadata = .init(),
            coverage: SeasonCoverage
        ) {
            self.identity = identity
            self.metadata = metadata
            self.coverage = coverage
        }
    }

    struct EpisodeInput: Equatable, Sendable {
        let identity: EpisodeIdentity
        let metadata: PortableStore.EpisodeMetadata
        let viewing: EpisodeViewing?

        init(
            identity: EpisodeIdentity,
            metadata: PortableStore.EpisodeMetadata,
            viewing: EpisodeViewing? = nil
        ) {
            self.identity = identity
            self.metadata = metadata
            self.viewing = viewing
        }
    }

    let media: [MediaInput]
    let seasons: [SeasonInput]
    let episodes: [EpisodeInput]
    let preferences: PortablePreferences

    init(
        media: [MediaInput],
        seasons: [SeasonInput] = [],
        episodes: [EpisodeInput] = [],
        preferences: PortablePreferences
    ) {
        self.media = media
        self.seasons = seasons
        self.episodes = episodes
        self.preferences = preferences
    }
}

/// Validated media record inside an immutable backup snapshot.
struct ValidatedMediaEntry: Equatable, Sendable {
    let metadata: MediaItem.PortableMetadata
    let facts: PortableStore.MediaFacts
    let retention: PortableStore.ImportRetention?
    let hasPersonalFacts: Bool
}

/// Validated season record inside an immutable backup snapshot.
struct ValidatedSeasonEntry: Equatable, Sendable {
    let identity: SeasonIdentity
    let metadata: PortableStore.SeasonMetadata
    let coverage: SeasonCoverage
}

/// Validated episode record inside an immutable backup snapshot.
struct ValidatedEpisodeEntry: Equatable, Sendable {
    let identity: EpisodeIdentity
    let metadata: PortableStore.EpisodeMetadata
    let viewing: EpisodeViewing?
}

/// Headless import preview derived from a validated snapshot, independent of SwiftUI presentation copy.
struct BackupImportPreview: Equatable, Sendable {
    let sourceVersion: PortableStore.ImportVersion
    let exportedAt: PortableInstant
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let preferences: PortablePreferences
    let normalizations: BackupNormalizationSummary
    let exportEligibility: BackupExportEligibility

    /// True when D-02 Option A requires explicit user confirmation before committing an import-only backup.
    var requiresImportOnlyConfirmation: Bool {
        !exportEligibility.isExportable
    }
}

/// Immutable, `Sendable`, fully validated portable backup snapshot.
/// Construction is sealed to `BackupGraphValidator` so invalid or partially validated inputs
/// cannot be passed accidentally into future restore execution or canonical v3 export.
struct ValidatedBackupSnapshot: Equatable, Sendable {
    let sourceVersion: PortableStore.ImportVersion
    let exportedAt: PortableInstant
    let media: [ValidatedMediaEntry]
    let seasons: [ValidatedSeasonEntry]
    let episodes: [ValidatedEpisodeEntry]
    let preferences: PortablePreferences
    let counts: PortableStore.PortableRecordCounts
    let favoriteCount: Int
    let normalizations: BackupNormalizationSummary
    let exportEligibility: BackupExportEligibility

    var preview: BackupImportPreview {
        BackupImportPreview(
            sourceVersion: sourceVersion,
            exportedAt: exportedAt,
            counts: counts,
            favoriteCount: favoriteCount,
            preferences: preferences,
            normalizations: normalizations,
            exportEligibility: exportEligibility
        )
    }

    init(
        seal _: BackupValidationSeal,
        sourceVersion: PortableStore.ImportVersion,
        exportedAt: PortableInstant,
        media: [ValidatedMediaEntry],
        seasons: [ValidatedSeasonEntry],
        episodes: [ValidatedEpisodeEntry],
        preferences: PortablePreferences,
        counts: PortableStore.PortableRecordCounts,
        favoriteCount: Int,
        normalizations: BackupNormalizationSummary,
        exportEligibility: BackupExportEligibility
    ) {
        self.sourceVersion = sourceVersion
        self.exportedAt = exportedAt
        self.media = media
        self.seasons = seasons
        self.episodes = episodes
        self.preferences = preferences
        self.counts = counts
        self.favoriteCount = favoriteCount
        self.normalizations = normalizations
        self.exportEligibility = exportEligibility
    }
}
