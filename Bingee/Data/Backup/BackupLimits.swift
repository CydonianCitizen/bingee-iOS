import Foundation

/// Contract limits from BACKUP-001 / BACKUP-002 plus documented defensive parser bounds.
enum BackupLimits {
    // MARK: - Portable Backup Contract Limits

    /// Inclusive UTF-8 encoded byte ceiling for both import and export (50 MiB).
    static let maxEncodedBytes = 52_428_800

    /// Maximum UTF-16 code units for general portable strings (titles, overviews, IDs, etc.).
    static let maxStringUTF16Units = 8_192

    /// Maximum UTF-16 code units for portable artwork URLs (`posterUrl`, `stillUrl`).
    static let maxURLUTF16Units = 2_048

    /// Maximum external alias references on a single media entry.
    static let maxExternalRefsPerMedia = 50_000

    /// Maximum ordered genres on a single media entry.
    static let maxGenresPerMedia = 100

    /// Top-level portable array caps shared across v1, v2, and v3.
    static let maxMedia = 50_000
    static let maxSeasons = 100_000
    static let maxLibrary = 50_000
    static let maxMovieProgress = 50_000
    static let maxSeriesProgress = 50_000
    static let maxAbandonedSeries = 50_000
    static let maxRatings = 50_000

    /// Version-specific episode and episode-progress caps.
    static let maxV3Episodes = 100_000
    static let maxV3EpisodeProgress = 100_000
    static let maxLegacyEpisodes = 500_000
    static let maxLegacyEpisodeProgress = 500_000

    static func maxEpisodes(for version: PortableStore.ImportVersion) -> Int {
        version == .v3 ? maxV3Episodes : maxLegacyEpisodes
    }

    static func maxEpisodeProgress(for version: PortableStore.ImportVersion) -> Int {
        version == .v3 ? maxV3EpisodeProgress : maxLegacyEpisodeProgress
    }

    // MARK: - Documented Defensive Parser Bounds (Beyond Android Gson)

    /// Valid Bingee backup JSON reaches depth 6; 64 preserves wide forward-compatible headroom
    /// for unknown additive objects while blocking hostile nesting-depth exhaustion.
    static let maxNestingDepth = 64

    /// Maximum raw byte length of a single JSON number token anywhere in the document.
    /// Prevents excessive-length numeric token attacks while comfortably accommodating any
    /// reasonable decimal or scientific-notation representation of signed 64-bit integers.
    static let maxNumericTokenBytes = 1_024

    /// Maximum UTF-16 code units for a JSON object member name.
    static let maxObjectKeyUTF16Units = 8_192

    /// Maximum unknown (ignored) member keys tracked on a single JSON object.
    static let maxUnknownKeysPerObject = 4_096

    /// Maximum JSON values scanned across the entire document.
    /// Exceeds any valid 50 MiB Bingee backup while bounding dense adversarial token floods.
    static let maxTotalJSONValues = 12_000_000

    /// Maximum JSON values permitted inside ignored unknown fields across a document.
    static let maxSkippedUnknownValues = 1_000_000

    /// Maximum individual normalization notices retained in memory before summarizing counts only.
    static let maxDetailedNormalizationNotices = 256

    /// Default chunk size for bounded incremental file/stream acquisition.
    static let defaultReadChunkBytes = 65_536
}
