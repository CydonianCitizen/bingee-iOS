import Foundation

// MARK: - D-02 Option A Export Eligibility Evaluator

/// Evaluates whether a validated backup graph can be represented losslessly by the canonical v3 writer.
enum BackupExportEligibilityEvaluator {
    static func evaluate(
        media: [ValidatedMediaEntry],
        seasons: [ValidatedSeasonEntry],
        episodes: [ValidatedEpisodeEntry],
        preferences: PortablePreferences,
        counts: PortableStore.PortableRecordCounts,
        exportedAt: PortableInstant,
        extraBlockers: [BackupExportBlockingReason] = [],
        enforceWatchedDateCutoff: Bool = true,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        measureByteLimit: Bool = true
    ) throws -> BackupExportEligibility {
        let effectiveMaxEncodedBytes = min(maxEncodedBytes, BackupLimits.maxEncodedBytes)
        var blockers = extraBlockers
        appendRecordCapBlockers(counts: counts, to: &blockers)

        var metadataOnlyEntries: [MetadataOnlyBlockingEntry] = []
        var positiveSeriesRuntimes: [PositiveSeriesRuntimeBlockingEntry] = []

        for entry in media {
            let primary = entry.metadata.aliases.primary
            if !entry.hasPersonalFacts {
                let version = entry.retention?.sourceVersion ?? .v3
                metadataOnlyEntries.append(MetadataOnlyBlockingEntry(
                    reference: primary,
                    sourceVersion: version
                ))
            }
            if primary.kind == .tvSeries, let runtime = entry.metadata.runtime {
                positiveSeriesRuntimes.append(PositiveSeriesRuntimeBlockingEntry(
                    reference: primary,
                    runtime: runtime,
                    sourceVersion: entry.retention?.sourceVersion
                ))
            }
        }

        if !metadataOnlyEntries.isEmpty {
            blockers.append(.metadataOnlyMedia(metadataOnlyEntries))
        }
        if !positiveSeriesRuntimes.isEmpty {
            blockers.append(.positiveSeriesRuntime(positiveSeriesRuntimes))
        }
        let earliestSafeExportAt = earliestSafeExportAt(for: media)
        if enforceWatchedDateCutoff, exportedAt < earliestSafeExportAt {
            blockers.append(.watchedDateCutoff(exportedAt: exportedAt, earliestSafeExportAt: earliestSafeExportAt))
        }

        var measuredBytes: Int?
        if measureByteLimit {
            switch try CanonicalBackupV3Encoder.measureEncodedBytes(
                media: media,
                seasons: seasons,
                episodes: episodes,
                preferences: preferences,
                exportedAt: max(exportedAt, earliestSafeExportAt),
                maxEncodedBytes: effectiveMaxEncodedBytes
            ) {
            case .withinLimit(let byteCount):
                if !enforceWatchedDateCutoff || exportedAt >= earliestSafeExportAt {
                    measuredBytes = byteCount
                }
            case .exceededLimit(let minimumObserved):
                blockers.append(.encodedBytesExceedLimit(
                    limit: effectiveMaxEncodedBytes,
                    minimumObservedBytes: minimumObserved
                ))
            }
        }

        return BackupExportEligibility(
            blockingReasons: blockers,
            estimatedEncodedBytes: measuredBytes
        )
    }

    static func earliestSafeExportAt(for media: [ValidatedMediaEntry]) -> PortableInstant {
        var cutoff = PortableInstant.min
        for entry in media {
            if let date = entry.facts.movieViewing?.watchedDate ?? entry.facts.seriesCompletion?.watchedDate {
                cutoff = max(cutoff, date.utcPlus14Midnight)
            }
        }
        return cutoff
    }

    private static func appendRecordCapBlockers(
        counts: PortableStore.PortableRecordCounts,
        to blockers: inout [BackupExportBlockingReason]
    ) {
        if counts.media > BackupLimits.maxMedia {
            blockers.append(.recordCapExceeded(collection: .media, actual: counts.media, limit: BackupLimits.maxMedia))
        }
        if counts.seasons > BackupLimits.maxSeasons {
            blockers.append(.recordCapExceeded(collection: .seasons, actual: counts.seasons, limit: BackupLimits.maxSeasons))
        }
        if counts.episodes > BackupLimits.maxV3Episodes {
            blockers.append(.episodesExceedV3Limit(actual: counts.episodes, limit: BackupLimits.maxV3Episodes))
        }
        if counts.library > BackupLimits.maxLibrary {
            blockers.append(.recordCapExceeded(collection: .library, actual: counts.library, limit: BackupLimits.maxLibrary))
        }
        if counts.movieProgress > BackupLimits.maxMovieProgress {
            blockers.append(.recordCapExceeded(collection: .movieProgress, actual: counts.movieProgress, limit: BackupLimits.maxMovieProgress))
        }
        if counts.seriesProgress > BackupLimits.maxSeriesProgress {
            blockers.append(.recordCapExceeded(collection: .seriesProgress, actual: counts.seriesProgress, limit: BackupLimits.maxSeriesProgress))
        }
        if counts.abandonedSeries > BackupLimits.maxAbandonedSeries {
            blockers.append(.recordCapExceeded(collection: .abandonedSeries, actual: counts.abandonedSeries, limit: BackupLimits.maxAbandonedSeries))
        }
        if counts.episodeProgress > BackupLimits.maxV3EpisodeProgress {
            blockers.append(.episodeProgressExceedV3Limit(actual: counts.episodeProgress, limit: BackupLimits.maxV3EpisodeProgress))
        }
        if counts.ratings > BackupLimits.maxRatings {
            blockers.append(.recordCapExceeded(collection: .ratings, actual: counts.ratings, limit: BackupLimits.maxRatings))
        }
    }
}

// MARK: - Canonical Compact UTF-8 V3 Writer

/// Deterministic canonical compact UTF-8 v3 JSON writer implementing BACKUP-003 and D-02 lossless gating.
enum CanonicalBackupV3Encoder {
    enum ByteMeasurement: Equatable, Sendable {
        case withinLimit(Int)
        case exceededLimit(minimumObservedBytes: Int)
    }

    /// Encodes a validated snapshot to canonical compact UTF-8 v3 JSON using an explicit export timestamp.
    /// Blocks export for lossless eligibility, civil-date cutoff, or v3 byte-limit failures.
    static func encode(
        _ snapshot: ValidatedBackupSnapshot,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        onEncoding: (@Sendable () -> Void)? = nil
    ) throws -> Data {
        let effectiveMaxEncodedBytes = min(maxEncodedBytes, BackupLimits.maxEncodedBytes)

        // Check non-byte blockers first so the exportable path serializes only once into DataByteSink.
        let extraBlockers = persistentGraphBlockers(from: snapshot.exportEligibility)
        let preflight = try BackupExportEligibilityEvaluator.evaluate(
            media: snapshot.media,
            seasons: snapshot.seasons,
            episodes: snapshot.episodes,
            preferences: snapshot.preferences,
            counts: snapshot.counts,
            exportedAt: exportedAt,
            extraBlockers: extraBlockers,
            maxEncodedBytes: effectiveMaxEncodedBytes,
            measureByteLimit: false
        )
        guard preflight.isExportable else {
            let fullEligibility = try BackupExportEligibilityEvaluator.evaluate(
                media: snapshot.media,
                seasons: snapshot.seasons,
                episodes: snapshot.episodes,
                preferences: snapshot.preferences,
                counts: snapshot.counts,
                exportedAt: exportedAt,
                extraBlockers: extraBlockers,
                maxEncodedBytes: effectiveMaxEncodedBytes,
                measureByteLimit: true
            )
            throw BackupExportError.blocked(fullEligibility)
        }

        return try writeVerified(
            snapshot,
            exportedAt: exportedAt,
            maxEncodedBytes: effectiveMaxEncodedBytes,
            estimatedBytes: snapshot.exportEligibility.estimatedEncodedBytes,
            onEncoding: onEncoding
        )
    }

    /// Validates an unvalidated domain graph for export once and encodes it to canonical compact UTF-8 v3 JSON.
    static func encodeWithSnapshot(
        _ graph: consuming PortableBackupGraph,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        onEncoding: (@Sendable () -> Void)? = nil
    ) throws -> (data: Data, snapshot: ValidatedBackupSnapshot) {
        let effectiveMaxEncodedBytes = min(maxEncodedBytes, BackupLimits.maxEncodedBytes)
        let snapshot: ValidatedBackupSnapshot
        do {
            snapshot = try BackupGraphValidator.validateForExport(
                graph,
                exportedAt: exportedAt,
                maxEncodedBytes: effectiveMaxEncodedBytes,
                measureByteLimit: false
            )
        } catch let failure as BackupFailure {
            throw BackupExportError.invalidGraph(failure)
        }
        guard snapshot.exportEligibility.isExportable else {
            let fullEligibility = try BackupExportEligibilityEvaluator.evaluate(
                media: snapshot.media,
                seasons: snapshot.seasons,
                episodes: snapshot.episodes,
                preferences: snapshot.preferences,
                counts: snapshot.counts,
                exportedAt: exportedAt,
                extraBlockers: persistentGraphBlockers(from: snapshot.exportEligibility),
                maxEncodedBytes: effectiveMaxEncodedBytes,
                measureByteLimit: true
            )
            throw BackupExportError.blocked(fullEligibility)
        }
        let data = try writeVerified(
            snapshot,
            exportedAt: exportedAt,
            maxEncodedBytes: effectiveMaxEncodedBytes,
            estimatedBytes: nil,
            onEncoding: onEncoding
        )
        return (data, snapshot)
    }

    /// Validates an unvalidated domain graph for export and encodes it to canonical compact UTF-8 v3 JSON.
    static func encode(
        _ graph: consuming PortableBackupGraph,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> Data {
        try encodeWithSnapshot(
            graph,
            exportedAt: exportedAt,
            maxEncodedBytes: maxEncodedBytes
        ).data
    }

    private static func writeVerified(
        _ snapshot: ValidatedBackupSnapshot,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int,
        estimatedBytes: Int?,
        onEncoding: (@Sendable () -> Void)?
    ) throws -> Data {
        let counts = snapshot.counts
        let heuristicCapacity = max(
            4_096,
            counts.media * 256 + counts.seasons * 192 + counts.episodes * 192 + counts.episodeProgress * 96
        )
        let estimatedCapacity = min(
            maxEncodedBytes,
            estimatedBytes ?? heuristicCapacity
        )
        var sink = DataByteSink(limit: maxEncodedBytes, initialCapacity: estimatedCapacity)
        do {
            try writeCanonicalV3(
                media: snapshot.media,
                seasons: snapshot.seasons,
                episodes: snapshot.episodes,
                preferences: snapshot.preferences,
                exportedAt: exportedAt,
                to: &sink, onEncoding: onEncoding
            )
            return sink.data
        } catch ByteSinkLimitExceeded.exceeded(let observed) {
            let blocked = BackupExportEligibility(
                blockingReasons: [.encodedBytesExceedLimit(limit: maxEncodedBytes, minimumObservedBytes: observed)],
                estimatedEncodedBytes: nil
            )
            throw BackupExportError.blocked(blocked)
        }
    }

    /// Measures exact canonical compact UTF-8 v3 byte length without allocating an output buffer.
    static func measureEncodedBytes(
        media: [ValidatedMediaEntry],
        seasons: [ValidatedSeasonEntry],
        episodes: [ValidatedEpisodeEntry],
        preferences: PortablePreferences,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> ByteMeasurement {
        var sink = CountingByteSink(limit: min(maxEncodedBytes, BackupLimits.maxEncodedBytes))
        do {
            try writeCanonicalV3(
                media: media,
                seasons: seasons,
                episodes: episodes,
                preferences: preferences,
                exportedAt: exportedAt,
                to: &sink
            )
            return .withinLimit(sink.byteCount)
        } catch ByteSinkLimitExceeded.exceeded(let observed) {
            return .exceededLimit(minimumObservedBytes: observed)
        }
    }

    // MARK: - Canonical Wire Emission

    private static func persistentGraphBlockers(from eligibility: BackupExportEligibility) -> [BackupExportBlockingReason] {
        eligibility.blockingReasons.filter { reason in
            switch reason {
            case .unsupportedExternalProvider:
                return true
            default:
                return false
            }
        }
    }

    private static func writeCanonicalV3<Sink: BackupByteSink>(
        media: [ValidatedMediaEntry],
        seasons: [ValidatedSeasonEntry],
        episodes: [ValidatedEpisodeEntry],
        preferences: PortablePreferences,
        exportedAt: PortableInstant,
        to sink: inout Sink,
        onEncoding: (@Sendable () -> Void)? = nil
    ) throws {
        // Inputs are canonically sorted by BackupGraphValidator; preserve deterministic ordering guarantees.
        try sink.writeASCII("{\"formatId\":\"bingee-backup\",\"schemaVersion\":3,\"exportedAt\":")
        try sink.writeJSONString(exportedAt.iso8601)
        try sink.writeASCII(",\"data\":{\"media\":[")

        onEncoding?()
        try Task.checkCancellation()

        // 1. media
        for (idx, entry) in media.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if idx > 0 { try sink.writeByte(0x2C) }
            let meta = entry.metadata
            let primary = meta.aliases.primary
            try sink.writeASCII("{\"primaryRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeASCII(",\"externalRefs\":[")
            for (rIdx, ref) in meta.aliases.references.enumerated() {
                if rIdx > 0 { try sink.writeByte(0x2C) }
                try writeExternalRef(ref.identifier, to: &sink)
            }
            try sink.writeASCII("],\"mediaType\":")
            try sink.writeJSONString(primary.kind.portableName)
            try sink.writeASCII(",\"title\":")
            try sink.writeJSONString(meta.title.string)
            try sink.writeASCII(",\"originalTitle\":")
            try sink.writeOptionalJSONString(meta.originalTitle?.string)
            try sink.writeASCII(",\"overview\":")
            try sink.writeOptionalJSONString(meta.overview?.string)
            try sink.writeASCII(",\"posterUrl\":")
            try sink.writeOptionalJSONString(meta.posterURL?.string)
            try sink.writeASCII(",\"releaseDate\":")
            try sink.writeOptionalJSONString(meta.releaseDate?.iso8601)
            try sink.writeASCII(",\"isFavorite\":")
            try sink.writeBool(entry.facts.favorite != nil)
            try sink.writeASCII(",\"favoriteAddedAt\":")
            try sink.writeOptionalJSONString(entry.facts.favorite?.addedAt?.iso8601)
            try sink.writeASCII(",\"runtimeMinutes\":")
            if primary.kind == .movie, let runtime = meta.runtime {
                try sink.writeInt32(runtime.value)
            } else {
                try sink.writeASCII("null")
            }
            try sink.writeASCII(",\"genres\":[")
            for (gIdx, genre) in meta.genres.enumerated() {
                if gIdx > 0 { try sink.writeByte(0x2C) }
                try sink.writeASCII("{\"name\":")
                try sink.writeJSONString(genre.name.string)
                try sink.writeASCII(",\"source\":")
                if let identity = genre.identity {
                    try sink.writeJSONString(identity.provider.rawValue)
                    try sink.writeASCII(",\"genreId\":")
                    try sink.writeInt64(identity.id)
                } else {
                    try sink.writeASCII("null,\"genreId\":null")
                }
                try sink.writeByte(0x7D) // '}'
            }
            try sink.writeASCII("]}")
        }

        // 2. seasons
        try sink.writeASCII("],\"seasons\":[")
        for (idx, season) in seasons.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if idx > 0 { try sink.writeByte(0x2C) }
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(season.identity.series.identifier, to: &sink)
            try sink.writeASCII(",\"externalRef\":")
            try writeExternalRef(season.identity.reference.identifier, to: &sink)
            try sink.writeASCII(",\"seasonNumber\":")
            try sink.writeInt32(season.identity.number.value)
            try sink.writeASCII(",\"name\":")
            try sink.writeOptionalJSONString(season.metadata.name?.string)
            try sink.writeASCII(",\"overview\":")
            try sink.writeOptionalJSONString(season.metadata.overview?.string)
            try sink.writeASCII(",\"posterUrl\":")
            try sink.writeOptionalJSONString(season.metadata.posterURL?.string)
            try sink.writeASCII(",\"airDate\":")
            try sink.writeOptionalJSONString(season.metadata.airDate?.iso8601)
            try sink.writeASCII(",\"episodeCount\":")
            try sink.writeInt32(season.coverage.declaredEpisodeCount)
            try sink.writeASCII(",\"isKnownEmpty\":")
            try sink.writeBool(season.coverage.isKnownEmpty)
            try sink.writeByte(0x7D)
        }

        // 3. episodes
        try sink.writeASCII("],\"episodes\":[")
        for (idx, episode) in episodes.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if idx > 0 { try sink.writeByte(0x2C) }
            try sink.writeASCII("{\"seasonRef\":")
            try writeExternalRef(episode.identity.season.identifier, to: &sink)
            try sink.writeASCII(",\"externalRef\":")
            try writeExternalRef(episode.identity.reference.identifier, to: &sink)
            try sink.writeASCII(",\"episodeNumber\":")
            try sink.writeInt32(episode.identity.number.value)
            try sink.writeASCII(",\"title\":")
            try sink.writeJSONString(episode.metadata.title.string)
            try sink.writeASCII(",\"overview\":")
            try sink.writeOptionalJSONString(episode.metadata.overview?.string)
            try sink.writeASCII(",\"airDate\":")
            try sink.writeOptionalJSONString(episode.metadata.airDate?.iso8601)
            try sink.writeASCII(",\"runtimeMinutes\":")
            if let runtime = episode.metadata.runtime {
                try sink.writeInt32(runtime.value)
            } else {
                try sink.writeASCII("null")
            }
            try sink.writeASCII(",\"stillUrl\":")
            try sink.writeOptionalJSONString(episode.metadata.stillURL?.string)
            try sink.writeByte(0x7D)
        }

        // 4. library (sorted by qualified media primaryRef)
        try sink.writeASCII("],\"library\":[")
        var wroteAny = false
        for (idx, entry) in media.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            guard let membership = entry.facts.membership else { continue }
            if wroteAny { try sink.writeByte(0x2C) }
            wroteAny = true
            let primary = entry.metadata.aliases.primary
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeASCII(",\"mediaType\":")
            try sink.writeJSONString(primary.kind.portableName)
            try sink.writeASCII(",\"addedAt\":")
            try sink.writeJSONString(membership.addedAt.iso8601)
            try sink.writeByte(0x7D)
        }

        // 5. movieProgress (sorted by qualified media primaryRef)
        try sink.writeASCII("],\"movieProgress\":[")
        wroteAny = false
        for (idx, entry) in media.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            guard let viewing = entry.facts.movieViewing else { continue }
            if wroteAny { try sink.writeByte(0x2C) }
            wroteAny = true
            let primary = entry.metadata.aliases.primary
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeASCII(",\"watchedAt\":")
            try sink.writeJSONString(viewing.watchedAt.iso8601)
            try sink.writeASCII(",\"watchedDate\":")
            try sink.writeOptionalJSONString(viewing.watchedDate?.iso8601)
            try sink.writeByte(0x7D)
        }

        // 6. seriesProgress (sorted by qualified media primaryRef)
        try sink.writeASCII("],\"seriesProgress\":[")
        wroteAny = false
        for (idx, entry) in media.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            guard let completion = entry.facts.seriesCompletion else { continue }
            if wroteAny { try sink.writeByte(0x2C) }
            wroteAny = true
            let primary = entry.metadata.aliases.primary
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeASCII(",\"completedAt\":")
            try sink.writeJSONString(completion.completedAt.iso8601)
            try sink.writeASCII(",\"watchedDate\":")
            try sink.writeOptionalJSONString(completion.watchedDate?.iso8601)
            try sink.writeByte(0x7D)
        }

        // 7. abandonedSeries (sorted by qualified media primaryRef)
        try sink.writeASCII("],\"abandonedSeries\":[")
        wroteAny = false
        for (idx, entry) in media.enumerated() where entry.facts.isAbandoned {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if wroteAny { try sink.writeByte(0x2C) }
            wroteAny = true
            let primary = entry.metadata.aliases.primary
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeByte(0x7D)
        }

        // 8. episodeProgress (sorted lexicographically by episode externalRef)
        try sink.writeASCII("],\"episodeProgress\":[")
        var watchedEpisodes: [(ref: EpisodeReference, viewing: EpisodeViewing)] = []
        for (idx, episode) in episodes.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if let viewing = episode.viewing {
                watchedEpisodes.append((episode.identity.reference, viewing))
            }
        }
        watchedEpisodes.sort { $0.ref < $1.ref }
        for (idx, item) in watchedEpisodes.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            if idx > 0 { try sink.writeByte(0x2C) }
            try sink.writeASCII("{\"episodeRef\":")
            try writeExternalRef(item.ref.identifier, to: &sink)
            try sink.writeASCII(",\"watchedAt\":")
            try sink.writeJSONString(item.viewing.watchedAt.iso8601)
            try sink.writeByte(0x7D)
        }

        // 9. ratings (sorted by qualified media primaryRef)
        try sink.writeASCII("],\"ratings\":[")
        wroteAny = false
        for (idx, entry) in media.enumerated() {
            if (idx & 0xFF) == 0 { try Task.checkCancellation() }
            guard let rating = entry.facts.rating else { continue }
            if wroteAny { try sink.writeByte(0x2C) }
            wroteAny = true
            let primary = entry.metadata.aliases.primary
            try sink.writeASCII("{\"mediaRef\":")
            try writeExternalRef(primary.identifier, to: &sink)
            try sink.writeASCII(",\"mediaType\":")
            try sink.writeJSONString(primary.kind.portableName)
            try sink.writeASCII(",\"rating\":")
            try sink.writeInt32(rating.value)
            try sink.writeASCII(",\"ratedAt\":")
            try sink.writeJSONString(rating.ratedAt.iso8601)
            try sink.writeASCII(",\"updatedAt\":")
            try sink.writeJSONString(rating.updatedAt.iso8601)
            try sink.writeByte(0x7D)
        }

        // 10. preferences
        let modes = preferences.displayModes
        try sink.writeASCII("],\"preferences\":{\"notificationLeadDays\":")
        try sink.writeInt32(preferences.notificationLeadDays.rawValue)
        try sink.writeASCII(",\"notifyMovieReleases\":")
        try sink.writeBool(preferences.notifyMovieReleases)
        try sink.writeASCII(",\"notifySeasonPremieres\":")
        try sink.writeBool(preferences.notifySeasonPremieres)
        try sink.writeASCII(",\"notifyEpisodeAirings\":")
        try sink.writeBool(preferences.notifyEpisodeAirings)
        try sink.writeASCII(",\"theme\":")
        try sink.writeJSONString(preferences.theme.rawValue)
        try sink.writeASCII(",\"language\":")
        try sink.writeJSONString(preferences.language.rawValue)
        try sink.writeASCII(",\"hideEpisodeSpoilers\":")
        try sink.writeBool(preferences.hideEpisodeSpoilers)
        try sink.writeASCII(",\"profileDisplayModes\":{\"watchedMovies\":")
        try sink.writeJSONString(modes.watchedMovies.rawValue)
        try sink.writeASCII(",\"watchedTvSeries\":")
        try sink.writeJSONString(modes.watchedTvSeries.rawValue)
        try sink.writeASCII(",\"watchLaterMovies\":")
        try sink.writeJSONString(modes.watchLaterMovies.rawValue)
        try sink.writeASCII(",\"watchLaterTvSeries\":")
        try sink.writeJSONString(modes.watchLaterTvSeries.rawValue)
        try sink.writeASCII(",\"favoritesMovies\":")
        try sink.writeJSONString(modes.favoritesMovies.rawValue)
        try sink.writeASCII(",\"favoritesTvSeries\":")
        try sink.writeJSONString(modes.favoritesTvSeries.rawValue)
        try sink.writeASCII("}}}}")
    }

    private static func writeExternalRef<Sink: BackupByteSink>(
        _ identifier: ExternalIdentifier,
        to sink: inout Sink
    ) throws {
        try sink.writeASCII("{\"source\":")
        try sink.writeJSONString(identifier.provider.rawValue)
        try sink.writeASCII(",\"externalId\":")
        try sink.writeJSONString(identifier.canonical.string)
        try sink.writeByte(0x7D)
    }
}

// MARK: - Bounded Byte Sinks

private enum ByteSinkLimitExceeded: Error {
    case exceeded(Int)
}

private protocol BackupByteSink {
    var limit: Int { get }
    var byteCount: Int { get }
    mutating func writeByte(_ byte: UInt8) throws
    mutating func writeBytes(_ bytes: UnsafeBufferPointer<UInt8>) throws
}

private extension BackupByteSink {
    mutating func writeASCII(_ literal: StaticString) throws {
        var thrownError: Error?
        literal.withUTF8Buffer { buffer in
            do {
                try writeBytes(buffer)
            } catch {
                thrownError = error
            }
        }
        if let thrownError {
            throw thrownError
        }
    }

    mutating func writeBool(_ value: Bool) throws {
        if value {
            try writeASCII("true")
        } else {
            try writeASCII("false")
        }
    }

    mutating func writeInt32(_ value: Int32) throws {
        try writeInt64(Int64(value))
    }

    mutating func writeInt64(_ value: Int64) throws {
        // Stack-only exact decimal formatting without floating point or heap allocation.
        if value == 0 {
            try writeByte(0x30)
            return
        }
        var remaining: UInt64
        if value < 0 {
            try writeByte(0x2D)
            remaining = value == Int64.min ? (UInt64(Int64.max) + 1) : UInt64(-value)
        } else {
            remaining = UInt64(value)
        }
        var storage: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        var written = 0
        try withUnsafeMutableBytes(of: &storage) { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            var cursor = 20
            while remaining > 0 {
                cursor -= 1
                buf[cursor] = 0x30 + UInt8(remaining % 10)
                remaining /= 10
            }
            written = 20 - cursor
            try writeBytes(UnsafeBufferPointer(start: buf.baseAddress! + cursor, count: written))
        }
    }

    mutating func writeOptionalJSONString(_ value: String?) throws {
        if let value {
            try writeJSONString(value)
        } else {
            try writeASCII("null")
        }
    }

    mutating func writeJSONString(_ string: String) throws {
        try writeByte(0x22) // '"'
        var raw = string
        try raw.withUTF8 { buffer in
            guard let base = buffer.baseAddress else { return }
            let count = buffer.count
            var chunkStart = 0
            for i in 0..<count {
                let b = base[i]
                if b == 0x22 || b == 0x5C || b < 0x20 {
                    if i > chunkStart {
                        try writeBytes(UnsafeBufferPointer(start: base + chunkStart, count: i - chunkStart))
                    }
                    switch b {
                    case 0x22: try writeASCII("\\\"")
                    case 0x5C: try writeASCII("\\\\")
                    case 0x08: try writeASCII("\\b")
                    case 0x0C: try writeASCII("\\f")
                    case 0x0A: try writeASCII("\\n")
                    case 0x0D: try writeASCII("\\r")
                    case 0x09: try writeASCII("\\t")
                    default:
                        try writeASCII("\\u00")
                        try writeByte(Self.hexDigit(b >> 4))
                        try writeByte(Self.hexDigit(b & 0x0F))
                    }
                    chunkStart = i + 1
                }
            }
            if chunkStart < count {
                try writeBytes(UnsafeBufferPointer(start: base + chunkStart, count: count - chunkStart))
            }
        }
        try writeByte(0x22) // '"'
    }

    private static func hexDigit(_ nibble: UInt8) -> UInt8 {
        nibble < 10 ? (0x30 + nibble) : (0x61 + nibble - 10)
    }
}

private struct DataByteSink: BackupByteSink {
    let limit: Int
    var data: Data
    var byteCount: Int { data.count }

    init(limit: Int, initialCapacity: Int = 0) {
        self.limit = limit
        self.data = Data()
        if initialCapacity > 0 {
            self.data.reserveCapacity(min(limit, initialCapacity))
        }
    }

    mutating func writeByte(_ byte: UInt8) throws {
        let next = data.count + 1
        guard next <= limit else { throw ByteSinkLimitExceeded.exceeded(next) }
        data.append(byte)
    }

    mutating func writeBytes(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        guard !bytes.isEmpty else { return }
        let (next, overflow) = data.count.addingReportingOverflow(bytes.count)
        guard !overflow && next <= limit else {
            throw ByteSinkLimitExceeded.exceeded(overflow ? limit + 1 : next)
        }
        data.append(bytes)
    }
}

private struct CountingByteSink: BackupByteSink {
    let limit: Int
    private(set) var byteCount: Int = 0

    mutating func writeByte(_ byte: UInt8) throws {
        let next = byteCount + 1
        guard next <= limit else { throw ByteSinkLimitExceeded.exceeded(next) }
        byteCount = next
    }

    mutating func writeBytes(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        guard !bytes.isEmpty else { return }
        let (next, overflow) = byteCount.addingReportingOverflow(bytes.count)
        guard !overflow && next <= limit else {
            throw ByteSinkLimitExceeded.exceeded(overflow ? limit + 1 : next)
        }
        byteCount = next
    }
}

// MARK: - Unified Headless Backup Codec Facade

/// Stateless, independently testable entry point for bounded acquisition, strict decoding,
/// semantic validation, export eligibility evaluation, and canonical v3 encoding.
enum BackupCodec {
    static func importBackup(
        data: Data,
        context: RestoreValidationContext,
        maxBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> ValidatedBackupSnapshot {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        let wire: BackupWireDocument = try {
            let acquired = try BackupInputReader.acquire(data: data, maxBytes: effectiveMaxBytes)
            return try BackupWireDecoder.decode(acquired, alreadyValidatedUTF8: true)
        }()
        return try BackupGraphValidator.validateImport(
            wire,
            context: context,
            maxEncodedBytes: effectiveMaxBytes
        )
    }

    static func importBackup(
        fileURL: URL,
        context: RestoreValidationContext,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        isCancelled: () -> Bool = { false }
    ) throws -> ValidatedBackupSnapshot {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        let wire: BackupWireDocument = try {
            let acquired = try BackupInputReader.acquire(
                fileURL: fileURL,
                maxBytes: effectiveMaxBytes,
                chunkSize: chunkSize,
                isCancelled: isCancelled
            )
            return try BackupWireDecoder.decode(acquired, alreadyValidatedUTF8: true)
        }()
        return try BackupGraphValidator.validateImport(
            wire,
            context: context,
            maxEncodedBytes: effectiveMaxBytes
        )
    }

    static func importBackupAsync(
        fileURL: URL,
        context: RestoreValidationContext,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes
    ) async throws -> ValidatedBackupSnapshot {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        let wire: BackupWireDocument = try await {
            let acquired = try await BackupInputReader.acquireAsync(
                fileURL: fileURL,
                maxBytes: effectiveMaxBytes,
                chunkSize: chunkSize
            )
            try Task.checkCancellation()
            return try BackupWireDecoder.decode(acquired, alreadyValidatedUTF8: true)
        }()
        try Task.checkCancellation()
        return try BackupGraphValidator.validateImport(
            wire,
            context: context,
            maxEncodedBytes: effectiveMaxBytes
        )
    }

    static func importBackup<Source: BackupByteSource>(
        from source: inout Source,
        context: RestoreValidationContext,
        maxBytes: Int = BackupLimits.maxEncodedBytes,
        chunkSize: Int = BackupLimits.defaultReadChunkBytes,
        isCancelled: () -> Bool = { false }
    ) throws -> ValidatedBackupSnapshot {
        let effectiveMaxBytes = min(maxBytes, BackupLimits.maxEncodedBytes)
        let wire: BackupWireDocument = try {
            let acquired = try BackupInputReader.acquire(
                from: &source,
                maxBytes: effectiveMaxBytes,
                chunkSize: chunkSize,
                isCancelled: isCancelled
            )
            return try BackupWireDecoder.decode(acquired, alreadyValidatedUTF8: true)
        }()
        return try BackupGraphValidator.validateImport(
            wire,
            context: context,
            maxEncodedBytes: effectiveMaxBytes
        )
    }

    static func validateForExport(
        _ graph: PortableBackupGraph,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> ValidatedBackupSnapshot {
        try BackupGraphValidator.validateForExport(
            graph,
            exportedAt: exportedAt,
            maxEncodedBytes: min(maxEncodedBytes, BackupLimits.maxEncodedBytes)
        )
    }

    static func exportCanonicalV3(
        _ snapshot: ValidatedBackupSnapshot,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> Data {
        try CanonicalBackupV3Encoder.encode(
            snapshot,
            exportedAt: exportedAt,
            maxEncodedBytes: maxEncodedBytes
        )
    }

    static func exportCanonicalV3(
        _ graph: PortableBackupGraph,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> Data {
        try CanonicalBackupV3Encoder.encode(
            graph,
            exportedAt: exportedAt,
            maxEncodedBytes: maxEncodedBytes
        )
    }
}
