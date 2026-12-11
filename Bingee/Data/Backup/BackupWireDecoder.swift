import Foundation

// MARK: - Version-Specific Wire DTOs (Independent of SQLite & SwiftUI)

struct BackupWireDocument: Equatable, Sendable {
    let schemaVersion: PortableStore.ImportVersion
    let exportedAt: PortableInstant
    let data: BackupWireData
    let normalizations: BackupNormalizationSummary
}

struct BackupWireData: Equatable, Sendable {
    let media: [BackupWireMedia]
    let seasons: [BackupWireSeason]
    let episodes: [BackupWireEpisode]
    let library: [BackupWireLibraryEntry]
    let movieProgress: [BackupWireMovieProgress]
    let seriesProgress: [BackupWireSeriesProgress]
    let abandonedSeries: [BackupWireAbandonedSeries]
    let episodeProgress: [BackupWireEpisodeProgress]
    let ratings: [BackupWireRating]
    let preferences: BackupWirePreferences
}

struct BackupWireRef: Equatable, Sendable {
    let source: ExternalProvider
    let externalId: ExactText
}

struct BackupWireGenre: Equatable, Sendable {
    let name: ExactText
    let source: ExternalProvider?
    let genreId: Int64?
}

struct BackupWireMedia: Equatable, Sendable {
    let primaryRef: BackupWireRef
    let externalRefs: [BackupWireRef]
    let mediaType: MediaKind
    let title: ExactText
    let originalTitle: ExactText?
    let overview: ExactText?
    let posterUrl: ExactText?
    let releaseDate: CivilDate?
    let isFavorite: Bool
    let favoriteAddedAt: PortableInstant?
    let runtimeMinutes: Int32?
    let genres: [BackupWireGenre]
}

struct BackupWireSeason: Equatable, Sendable {
    let mediaRef: BackupWireRef
    let externalRef: BackupWireRef
    let seasonNumber: Int32
    let name: ExactText?
    let overview: ExactText?
    let posterUrl: ExactText?
    let airDate: CivilDate?
    let episodeCount: Int32
    let isKnownEmpty: Bool
}

struct BackupWireEpisode: Equatable, Sendable {
    let seasonRef: BackupWireRef
    let externalRef: BackupWireRef
    let episodeNumber: Int32
    let title: ExactText
    let overview: ExactText?
    let airDate: CivilDate?
    let runtimeMinutes: Int32?
    let stillUrl: ExactText?
}

struct BackupWireLibraryEntry: Equatable, Sendable {
    let mediaRef: BackupWireRef
    let addedAt: PortableInstant
    let mediaType: MediaKind?
}

struct BackupWireMovieProgress: Equatable, Sendable {
    let mediaRef: BackupWireRef
    let watchedAt: PortableInstant
    let watchedDate: CivilDate?
}

struct BackupWireSeriesProgress: Equatable, Sendable {
    let mediaRef: BackupWireRef
    let completedAt: PortableInstant
    let watchedDate: CivilDate?
}

struct BackupWireAbandonedSeries: Equatable, Sendable {
    let mediaRef: BackupWireRef
}

struct BackupWireEpisodeProgress: Equatable, Sendable {
    let episodeRef: BackupWireRef
    let watchedAt: PortableInstant
}

struct BackupWireRating: Equatable, Sendable {
    let mediaRef: BackupWireRef
    let rating: Int32
    let ratedAt: PortableInstant
    let updatedAt: PortableInstant
    let mediaType: MediaKind?
}

struct BackupWirePreferences: Equatable, Sendable {
    let notificationLeadDays: Int32
    let notifyMovieReleases: Bool
    let notifySeasonPremieres: Bool
    let notifyEpisodeAirings: Bool
    let theme: PortablePreferences.Theme
    let language: PortablePreferences.Language
    let hideEpisodeSpoilers: Bool
    let displayModes: PortablePreferences.DisplayModes
}

// MARK: - Streaming Wire Decoder

/// Decodes v1, v2, and v3 Bingee backup JSON documents using `StrictJSONReader` and `ExactJSONInteger`.
enum BackupWireDecoder {
    private static let expectedFormatID = ExactText("bingee-backup")

    /// Decodes a validated UTF-8 byte buffer (bounded <= 50 MiB).
    static func decode(
        _ data: Data,
        alreadyValidatedUTF8: Bool = false,
        maxNestingDepth: Int = BackupLimits.maxNestingDepth
    ) throws -> BackupWireDocument {
        try StrictJSONReader.withReader(
            data: data,
            alreadyValidatedUTF8: alreadyValidatedUTF8,
            maxNestingDepth: maxNestingDepth
        ) { reader in
            var normalizations = BackupNormalizationSummary()
            var formatID: ExactText?
            var schemaVersionRaw: Int32?
            var exportedAtRaw: ExactText?
            var decodedData: BackupWireData?
            var deferredDataOffset: Int?
            var deferredDataPreValues: Int?

            try reader.readObject(path: "$") { reader, key, tracker in
                if key.equalsASCII("formatId") {
                    try tracker.markKnown(bit: 0, keyName: "formatId", objectPath: "$")
                    formatID = try reader.readString(
                        maxUTF16Units: BackupLimits.maxStringUTF16Units,
                        path: "$.formatId"
                    )
                } else if key.equalsASCII("schemaVersion") {
                    try tracker.markKnown(bit: 1, keyName: "schemaVersion", objectPath: "$")
                    let parsed = try reader.readInt32(path: "$.schemaVersion")
                    if !parsed.isCanonicalIntegerSpelling {
                        normalizations.record(.nonCanonicalNumericInteger(path: "$.schemaVersion"))
                    }
                    schemaVersionRaw = parsed.value
                } else if key.equalsASCII("exportedAt") {
                    try tracker.markKnown(bit: 2, keyName: "exportedAt", objectPath: "$")
                    exportedAtRaw = try reader.readString(
                        maxUTF16Units: BackupLimits.maxStringUTF16Units,
                        path: "$.exportedAt"
                    )
                } else if key.equalsASCII("data") {
                    try tracker.markKnown(bit: 3, keyName: "data", objectPath: "$")
                    if formatID == expectedFormatID,
                       let rawVersion = schemaVersionRaw,
                       let version = PortableStore.ImportVersion(rawValue: Int(rawVersion))
                    {
                        decodedData = try decodeData(
                            &reader,
                            version: version,
                            normalizations: &normalizations
                        )
                    } else {
                        reader.skipWhitespace()
                        deferredDataOffset = reader.offset
                        deferredDataPreValues = reader.totalValues
                        try reader.skipValue(path: "$.data", trackAsUnknown: false)
                    }
                } else {
                    let unknownKey = key.makeExactText()
                    try tracker.markUnknown(key: unknownKey, objectPath: "$")
                    try reader.skipValue(path: "$.\(unknownKey.string)")
                    normalizations.record(.unknownFieldIgnored(path: "$.\(unknownKey.string)"))
                }
            }

            // Ensure there is no trailing data before classifying semantic envelope errors.
            try reader.expectEndOfDocument()
            let endOfDocumentOffset = reader.offset

            guard let formatID else {
                throw missingField("$.formatId")
            }
            guard formatID == expectedFormatID else {
                throw BackupFailure(
                    category: .wrongFormat,
                    stage: .decode,
                    code: .wrongFormatID,
                    path: "$.formatId",
                    detail: "Unrecognized backup formatId."
                )
            }

            guard let schemaVersionRaw else {
                throw missingField("$.schemaVersion")
            }
            guard let version = PortableStore.ImportVersion(rawValue: Int(schemaVersionRaw)) else {
                throw BackupFailure(
                    category: .unsupportedVersion,
                    stage: .decode,
                    code: .unsupportedSchemaVersion,
                    path: "$.schemaVersion",
                    detail: "Unsupported backup schemaVersion \(schemaVersionRaw)."
                )
            }

            guard let exportedAtRaw else {
                throw missingField("$.exportedAt")
            }
            let exportedAt = try parseInstant(exportedAtRaw, path: "$.exportedAt", normalizations: &normalizations)

            let finalData: BackupWireData
            if let decodedData {
                finalData = decodedData
            } else if let dataOffset = deferredDataOffset {
                reader.seek(to: dataOffset, restoreTotalValues: deferredDataPreValues)
                finalData = try decodeData(&reader, version: version, normalizations: &normalizations)
                reader.seek(to: endOfDocumentOffset)
            } else {
                throw missingField("$.data")
            }

            return BackupWireDocument(
                schemaVersion: version,
                exportedAt: exportedAt,
                data: finalData,
                normalizations: normalizations
            )
        }
    }

    // MARK: - Data Container

    private static func decodeData(
        _ reader: inout StrictJSONReader,
        version: PortableStore.ImportVersion,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireData {
        var media: [BackupWireMedia]?
        var seasons: [BackupWireSeason]?
        var episodes: [BackupWireEpisode]?
        var library: [BackupWireLibraryEntry]?
        var movieProgress: [BackupWireMovieProgress]?
        var seriesProgress: [BackupWireSeriesProgress] = []
        var abandonedSeries: [BackupWireAbandonedSeries] = []
        var episodeProgress: [BackupWireEpisodeProgress]?
        var ratings: [BackupWireRating]?
        var preferences: BackupWirePreferences?

        let maxEpisodes = BackupLimits.maxEpisodes(for: version)
        let maxEpisodeProgress = BackupLimits.maxEpisodeProgress(for: version)

        try reader.readObject(path: "$.data") { reader, key, tracker in
            if key.equalsASCII("media") {
                try tracker.markKnown(bit: 0, keyName: "media", objectPath: "$.data")
                var items: [BackupWireMedia] = []
                try reader.readArray(maxItems: BackupLimits.maxMedia, path: "$.data.media") { reader, index in
                    items.append(try decodeMedia(&reader, index: index, version: version, normalizations: &normalizations))
                }
                media = items
            } else if key.equalsASCII("seasons") {
                try tracker.markKnown(bit: 1, keyName: "seasons", objectPath: "$.data")
                var items: [BackupWireSeason] = []
                try reader.readArray(maxItems: BackupLimits.maxSeasons, path: "$.data.seasons") { reader, index in
                    items.append(try decodeSeason(&reader, index: index, normalizations: &normalizations))
                }
                seasons = items
            } else if key.equalsASCII("episodes") {
                try tracker.markKnown(bit: 2, keyName: "episodes", objectPath: "$.data")
                var items: [BackupWireEpisode] = []
                try reader.readArray(maxItems: maxEpisodes, path: "$.data.episodes") { reader, index in
                    items.append(try decodeEpisode(&reader, index: index, normalizations: &normalizations))
                }
                episodes = items
            } else if key.equalsASCII("library") {
                try tracker.markKnown(bit: 3, keyName: "library", objectPath: "$.data")
                var items: [BackupWireLibraryEntry] = []
                try reader.readArray(maxItems: BackupLimits.maxLibrary, path: "$.data.library") { reader, index in
                    items.append(try decodeLibraryEntry(&reader, index: index, normalizations: &normalizations))
                }
                library = items
            } else if key.equalsASCII("movieProgress") {
                try tracker.markKnown(bit: 4, keyName: "movieProgress", objectPath: "$.data")
                var items: [BackupWireMovieProgress] = []
                try reader.readArray(maxItems: BackupLimits.maxMovieProgress, path: "$.data.movieProgress") { reader, index in
                    items.append(try decodeMovieProgress(&reader, index: index, normalizations: &normalizations))
                }
                movieProgress = items
            } else if key.equalsASCII("seriesProgress") {
                try tracker.markKnown(bit: 5, keyName: "seriesProgress", objectPath: "$.data")
                var items: [BackupWireSeriesProgress] = []
                try reader.readArray(maxItems: BackupLimits.maxSeriesProgress, path: "$.data.seriesProgress") { reader, index in
                    items.append(try decodeSeriesProgress(&reader, index: index, normalizations: &normalizations))
                }
                seriesProgress = items
            } else if key.equalsASCII("abandonedSeries") {
                try tracker.markKnown(bit: 6, keyName: "abandonedSeries", objectPath: "$.data")
                var items: [BackupWireAbandonedSeries] = []
                try reader.readArray(maxItems: BackupLimits.maxAbandonedSeries, path: "$.data.abandonedSeries") { reader, index in
                    items.append(try decodeAbandonedSeries(&reader, index: index, normalizations: &normalizations))
                }
                abandonedSeries = items
            } else if key.equalsASCII("episodeProgress") {
                try tracker.markKnown(bit: 7, keyName: "episodeProgress", objectPath: "$.data")
                var items: [BackupWireEpisodeProgress] = []
                try reader.readArray(maxItems: maxEpisodeProgress, path: "$.data.episodeProgress") { reader, index in
                    items.append(try decodeEpisodeProgress(&reader, index: index, normalizations: &normalizations))
                }
                episodeProgress = items
            } else if key.equalsASCII("ratings") {
                try tracker.markKnown(bit: 8, keyName: "ratings", objectPath: "$.data")
                var items: [BackupWireRating] = []
                try reader.readArray(maxItems: BackupLimits.maxRatings, path: "$.data.ratings") { reader, index in
                    items.append(try decodeRating(&reader, index: index, normalizations: &normalizations))
                }
                ratings = items
            } else if key.equalsASCII("preferences") {
                try tracker.markKnown(bit: 9, keyName: "preferences", objectPath: "$.data")
                preferences = try decodePreferences(&reader, version: version, normalizations: &normalizations)
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: "$.data")
                try reader.skipValue(path: "$.data.\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "$.data.\(unknownKey.string)"))
            }
        }

        guard let media else { throw missingField("$.data.media") }
        guard let seasons else { throw missingField("$.data.seasons") }
        guard let episodes else { throw missingField("$.data.episodes") }
        guard let library else { throw missingField("$.data.library") }
        guard let movieProgress else { throw missingField("$.data.movieProgress") }
        guard let episodeProgress else { throw missingField("$.data.episodeProgress") }
        guard let ratings else { throw missingField("$.data.ratings") }
        guard let preferences else { throw missingField("$.data.preferences") }

        return BackupWireData(
            media: media,
            seasons: seasons,
            episodes: episodes,
            library: library,
            movieProgress: movieProgress,
            seriesProgress: seriesProgress,
            abandonedSeries: abandonedSeries,
            episodeProgress: episodeProgress,
            ratings: ratings,
            preferences: preferences
        )
    }

    // MARK: - Media & Genres

    private static func decodeMedia(
        _ reader: inout StrictJSONReader,
        index: Int,
        version: PortableStore.ImportVersion,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireMedia {
        let basePath = "$.data.media[\(index)]"
        var primaryRef: BackupWireRef?
        var externalRefs: [BackupWireRef]?
        var mediaType: MediaKind?
        var title: ExactText?
        var originalTitle: ExactText?
        var overview: ExactText?
        var posterUrl: ExactText?
        var releaseDate: CivilDate?
        var isFavorite = false
        var favoriteAddedAt: PortableInstant?
        var runtimeMinutes: Int32?
        var genres: [BackupWireGenre]?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("primaryRef") {
                try tracker.markKnown(bit: 0, keyName: "primaryRef", objectPath: basePath)
                primaryRef = try decodeRef(&reader, path: "\(basePath).primaryRef", normalizations: &normalizations)
            } else if key.equalsASCII("externalRefs") {
                try tracker.markKnown(bit: 1, keyName: "externalRefs", objectPath: basePath)
                var refs: [BackupWireRef] = []
                try reader.readArray(
                    maxItems: BackupLimits.maxExternalRefsPerMedia,
                    limitCode: .tooManyExternalRefs,
                    path: "\(basePath).externalRefs"
                ) { reader, refIdx in
                    refs.append(try decodeRef(&reader, path: "\(basePath).externalRefs[\(refIdx)]", normalizations: &normalizations))
                }
                externalRefs = refs
            } else if key.equalsASCII("mediaType") {
                try tracker.markKnown(bit: 2, keyName: "mediaType", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).mediaType")
                mediaType = try parseMediaKind(raw, path: "\(basePath).mediaType")
            } else if key.equalsASCII("title") {
                try tracker.markKnown(bit: 3, keyName: "title", objectPath: basePath)
                title = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).title")
            } else if key.equalsASCII("originalTitle") {
                try tracker.markKnown(bit: 4, keyName: "originalTitle", objectPath: basePath)
                originalTitle = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).originalTitle")
            } else if key.equalsASCII("overview") {
                try tracker.markKnown(bit: 5, keyName: "overview", objectPath: basePath)
                overview = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).overview")
            } else if key.equalsASCII("posterUrl") {
                try tracker.markKnown(bit: 6, keyName: "posterUrl", objectPath: basePath)
                posterUrl = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).posterUrl")
            } else if key.equalsASCII("releaseDate") {
                try tracker.markKnown(bit: 7, keyName: "releaseDate", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).releaseDate") {
                    releaseDate = try parseCivilDate(raw, path: "\(basePath).releaseDate")
                }
            } else if key.equalsASCII("isFavorite") {
                try tracker.markKnown(bit: 8, keyName: "isFavorite", objectPath: basePath)
                isFavorite = try reader.readBool(path: "\(basePath).isFavorite")
            } else if key.equalsASCII("favoriteAddedAt") {
                try tracker.markKnown(bit: 9, keyName: "favoriteAddedAt", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).favoriteAddedAt") {
                    favoriteAddedAt = try parseInstant(raw, path: "\(basePath).favoriteAddedAt", normalizations: &normalizations)
                }
            } else if key.equalsASCII("runtimeMinutes") {
                try tracker.markKnown(bit: 10, keyName: "runtimeMinutes", objectPath: basePath)
                if let parsed = try reader.readOptionalInt32(path: "\(basePath).runtimeMinutes") {
                    if !parsed.isCanonicalIntegerSpelling {
                        normalizations.record(.nonCanonicalNumericInteger(path: "\(basePath).runtimeMinutes"))
                    }
                    runtimeMinutes = parsed.value
                }
            } else if key.equalsASCII("genres") {
                try tracker.markKnown(bit: 11, keyName: "genres", objectPath: basePath)
                var items: [BackupWireGenre] = []
                try reader.readArray(
                    maxItems: BackupLimits.maxGenresPerMedia,
                    limitCode: .tooManyGenres,
                    path: "\(basePath).genres"
                ) { reader, gIdx in
                    items.append(try decodeGenre(&reader, path: "\(basePath).genres[\(gIdx)]", version: version, normalizations: &normalizations))
                }
                genres = items
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let primaryRef else { throw missingField("\(basePath).primaryRef") }
        guard let externalRefs else { throw missingField("\(basePath).externalRefs") }
        guard let mediaType else { throw missingField("\(basePath).mediaType") }
        guard let title else { throw missingField("\(basePath).title") }

        let resolvedGenres: [BackupWireGenre]
        if let genres {
            resolvedGenres = genres
        } else if version == .v1 {
            resolvedGenres = []
        } else {
            throw missingField("\(basePath).genres")
        }

        return BackupWireMedia(
            primaryRef: primaryRef,
            externalRefs: externalRefs,
            mediaType: mediaType,
            title: title,
            originalTitle: originalTitle,
            overview: overview,
            posterUrl: posterUrl,
            releaseDate: releaseDate,
            isFavorite: isFavorite,
            favoriteAddedAt: favoriteAddedAt,
            runtimeMinutes: runtimeMinutes,
            genres: resolvedGenres
        )
    }

    private static func decodeGenre(
        _ reader: inout StrictJSONReader,
        path: String,
        version: PortableStore.ImportVersion,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireGenre {
        var name: ExactText?
        var source: ExternalProvider?
        var genreId: Int64?
        var sawSource = false
        var sawGenreId = false

        try reader.readObject(path: path) { reader, key, tracker in
            if key.equalsASCII("name") {
                try tracker.markKnown(bit: 0, keyName: "name", objectPath: path)
                name = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(path).name")
            } else if key.equalsASCII("source") {
                try tracker.markKnown(bit: 1, keyName: "source", objectPath: path)
                sawSource = true
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(path).source") {
                    source = try parseSourceProvider(raw, path: "\(path).source")
                }
            } else if key.equalsASCII("genreId") {
                try tracker.markKnown(bit: 2, keyName: "genreId", objectPath: path)
                sawGenreId = true
                if let parsed = try reader.readOptionalInt64(path: "\(path).genreId") {
                    if !parsed.isCanonicalIntegerSpelling {
                        normalizations.record(.nonCanonicalNumericInteger(path: "\(path).genreId"))
                    }
                    genreId = parsed.value
                }
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: path)
                try reader.skipValue(path: "\(path).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(path).\(unknownKey.string)"))
            }
        }

        guard let name else { throw missingField("\(path).name") }
        if version != .v1 && (!sawSource || !sawGenreId) && source == nil && genreId == nil {
            normalizations.record(.legacyGenreIdentityOmitted(path: path))
        }
        return BackupWireGenre(name: name, source: source, genreId: genreId)
    }

    // MARK: - Seasons & Episodes (Hot Path Optimized)

    private static func decodeSeason(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireSeason {
        let basePath = "$.data.seasons[\(index)]"
        var mediaRef: BackupWireRef?
        var externalRef: BackupWireRef?
        var seasonNumber: Int32?
        var name: ExactText?
        var overview: ExactText?
        var posterUrl: ExactText?
        var airDate: CivilDate?
        var episodeCount: Int32?
        var isKnownEmpty = false

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else if key.equalsASCII("externalRef") {
                try tracker.markKnown(bit: 1, keyName: "externalRef", objectPath: basePath)
                externalRef = try decodeRef(&reader, path: "\(basePath).externalRef", normalizations: &normalizations)
            } else if key.equalsASCII("seasonNumber") {
                try tracker.markKnown(bit: 2, keyName: "seasonNumber", objectPath: basePath)
                let parsed = try reader.readInt32(path: "\(basePath).seasonNumber")
                if !parsed.isCanonicalIntegerSpelling {
                    normalizations.record(.nonCanonicalNumericInteger(path: "\(basePath).seasonNumber"))
                }
                seasonNumber = parsed.value
            } else if key.equalsASCII("name") {
                try tracker.markKnown(bit: 3, keyName: "name", objectPath: basePath)
                name = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).name")
            } else if key.equalsASCII("overview") {
                try tracker.markKnown(bit: 4, keyName: "overview", objectPath: basePath)
                overview = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).overview")
            } else if key.equalsASCII("posterUrl") {
                try tracker.markKnown(bit: 5, keyName: "posterUrl", objectPath: basePath)
                posterUrl = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).posterUrl")
            } else if key.equalsASCII("airDate") {
                try tracker.markKnown(bit: 6, keyName: "airDate", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).airDate") {
                    airDate = try parseCivilDate(raw, path: "\(basePath).airDate")
                }
            } else if key.equalsASCII("episodeCount") {
                try tracker.markKnown(bit: 7, keyName: "episodeCount", objectPath: basePath)
                let parsed = try reader.readInt32(path: "\(basePath).episodeCount")
                if !parsed.isCanonicalIntegerSpelling {
                    normalizations.record(.nonCanonicalNumericInteger(path: "\(basePath).episodeCount"))
                }
                episodeCount = parsed.value
            } else if key.equalsASCII("isKnownEmpty") {
                try tracker.markKnown(bit: 8, keyName: "isKnownEmpty", objectPath: basePath)
                isKnownEmpty = try reader.readBool(path: "\(basePath).isKnownEmpty")
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        guard let externalRef else { throw missingField("\(basePath).externalRef") }
        guard let seasonNumber else { throw missingField("\(basePath).seasonNumber") }
        guard let episodeCount else { throw missingField("\(basePath).episodeCount") }

        return BackupWireSeason(
            mediaRef: mediaRef,
            externalRef: externalRef,
            seasonNumber: seasonNumber,
            name: name,
            overview: overview,
            posterUrl: posterUrl,
            airDate: airDate,
            episodeCount: episodeCount,
            isKnownEmpty: isKnownEmpty
        )
    }

    private static func decodeEpisode(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireEpisode {
        // Avoid allocating per-item indexed path strings on the happy path (up to 500k legacy episodes).
        let placeholderPath = "$.data.episodes"
        var seasonRef: BackupWireRef?
        var externalRef: BackupWireRef?
        var episodeNumber: Int32?
        var title: ExactText?
        var overview: ExactText?
        var airDate: CivilDate?
        var runtimeMinutes: Int32?
        var stillUrl: ExactText?

        do {
            try reader.readObject(path: placeholderPath) { reader, key, tracker in
                if key.equalsASCII("seasonRef") {
                    try tracker.markKnown(bit: 0, keyName: "seasonRef", objectPath: placeholderPath)
                    seasonRef = try decodeRef(&reader, path: placeholderPath, normalizations: &normalizations)
                } else if key.equalsASCII("externalRef") {
                    try tracker.markKnown(bit: 1, keyName: "externalRef", objectPath: placeholderPath)
                    externalRef = try decodeRef(&reader, path: placeholderPath, normalizations: &normalizations)
                } else if key.equalsASCII("episodeNumber") {
                    try tracker.markKnown(bit: 2, keyName: "episodeNumber", objectPath: placeholderPath)
                    let parsed = try reader.readInt32(path: placeholderPath)
                    if !parsed.isCanonicalIntegerSpelling {
                        normalizations.record(.nonCanonicalNumericInteger(path: "$.data.episodes[\(index)].episodeNumber"))
                    }
                    episodeNumber = parsed.value
                } else if key.equalsASCII("title") {
                    try tracker.markKnown(bit: 3, keyName: "title", objectPath: placeholderPath)
                    title = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: placeholderPath)
                } else if key.equalsASCII("overview") {
                    try tracker.markKnown(bit: 4, keyName: "overview", objectPath: placeholderPath)
                    overview = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: placeholderPath)
                } else if key.equalsASCII("airDate") {
                    try tracker.markKnown(bit: 5, keyName: "airDate", objectPath: placeholderPath)
                    if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: placeholderPath) {
                        airDate = try parseCivilDate(raw, path: "$.data.episodes[\(index)].airDate")
                    }
                } else if key.equalsASCII("runtimeMinutes") {
                    try tracker.markKnown(bit: 6, keyName: "runtimeMinutes", objectPath: placeholderPath)
                    if let parsed = try reader.readOptionalInt32(path: placeholderPath) {
                        if !parsed.isCanonicalIntegerSpelling {
                            normalizations.record(.nonCanonicalNumericInteger(path: "$.data.episodes[\(index)].runtimeMinutes"))
                        }
                        runtimeMinutes = parsed.value
                    }
                } else if key.equalsASCII("stillUrl") {
                    try tracker.markKnown(bit: 7, keyName: "stillUrl", objectPath: placeholderPath)
                    stillUrl = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: placeholderPath)
                } else {
                    let unknownKey = key.makeExactText()
                    try tracker.markUnknown(key: unknownKey, objectPath: placeholderPath)
                    try reader.skipValue(path: placeholderPath)
                    normalizations.record(.unknownFieldIgnored(path: "$.data.episodes[\(index)].\(unknownKey.string)"))
                }
            }
        } catch let failure as BackupFailure {
            throw enrichIndexedPath(failure, collection: "$.data.episodes", index: index)
        }

        guard let seasonRef else { throw missingField("$.data.episodes[\(index)].seasonRef") }
        guard let externalRef else { throw missingField("$.data.episodes[\(index)].externalRef") }
        guard let episodeNumber else { throw missingField("$.data.episodes[\(index)].episodeNumber") }
        guard let title else { throw missingField("$.data.episodes[\(index)].title") }

        return BackupWireEpisode(
            seasonRef: seasonRef,
            externalRef: externalRef,
            episodeNumber: episodeNumber,
            title: title,
            overview: overview,
            airDate: airDate,
            runtimeMinutes: runtimeMinutes,
            stillUrl: stillUrl
        )
    }

    // MARK: - Personal Facts

    private static func decodeLibraryEntry(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireLibraryEntry {
        let basePath = "$.data.library[\(index)]"
        var mediaRef: BackupWireRef?
        var addedAt: PortableInstant?
        var mediaType: MediaKind?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else if key.equalsASCII("addedAt") {
                try tracker.markKnown(bit: 1, keyName: "addedAt", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).addedAt")
                addedAt = try parseInstant(raw, path: "\(basePath).addedAt", normalizations: &normalizations)
            } else if key.equalsASCII("mediaType") {
                try tracker.markKnown(bit: 2, keyName: "mediaType", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).mediaType") {
                    mediaType = try parseMediaKind(raw, path: "\(basePath).mediaType")
                }
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        guard let addedAt else { throw missingField("\(basePath).addedAt") }
        return BackupWireLibraryEntry(mediaRef: mediaRef, addedAt: addedAt, mediaType: mediaType)
    }

    private static func decodeMovieProgress(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireMovieProgress {
        let basePath = "$.data.movieProgress[\(index)]"
        var mediaRef: BackupWireRef?
        var watchedAt: PortableInstant?
        var watchedDate: CivilDate?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else if key.equalsASCII("watchedAt") {
                try tracker.markKnown(bit: 1, keyName: "watchedAt", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).watchedAt")
                watchedAt = try parseInstant(raw, path: "\(basePath).watchedAt", normalizations: &normalizations)
            } else if key.equalsASCII("watchedDate") {
                try tracker.markKnown(bit: 2, keyName: "watchedDate", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).watchedDate") {
                    watchedDate = try parseCivilDate(raw, path: "\(basePath).watchedDate")
                }
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        guard let watchedAt else { throw missingField("\(basePath).watchedAt") }
        return BackupWireMovieProgress(mediaRef: mediaRef, watchedAt: watchedAt, watchedDate: watchedDate)
    }

    private static func decodeSeriesProgress(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireSeriesProgress {
        let basePath = "$.data.seriesProgress[\(index)]"
        var mediaRef: BackupWireRef?
        var completedAt: PortableInstant?
        var watchedDate: CivilDate?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else if key.equalsASCII("completedAt") {
                try tracker.markKnown(bit: 1, keyName: "completedAt", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).completedAt")
                completedAt = try parseInstant(raw, path: "\(basePath).completedAt", normalizations: &normalizations)
            } else if key.equalsASCII("watchedDate") {
                try tracker.markKnown(bit: 2, keyName: "watchedDate", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).watchedDate") {
                    watchedDate = try parseCivilDate(raw, path: "\(basePath).watchedDate")
                }
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        guard let completedAt else { throw missingField("\(basePath).completedAt") }
        return BackupWireSeriesProgress(mediaRef: mediaRef, completedAt: completedAt, watchedDate: watchedDate)
    }

    private static func decodeAbandonedSeries(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireAbandonedSeries {
        let basePath = "$.data.abandonedSeries[\(index)]"
        var mediaRef: BackupWireRef?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        return BackupWireAbandonedSeries(mediaRef: mediaRef)
    }

    private static func decodeEpisodeProgress(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireEpisodeProgress {
        let placeholderPath = "$.data.episodeProgress"
        var episodeRef: BackupWireRef?
        var watchedAt: PortableInstant?

        do {
            try reader.readObject(path: placeholderPath) { reader, key, tracker in
                if key.equalsASCII("episodeRef") {
                    try tracker.markKnown(bit: 0, keyName: "episodeRef", objectPath: placeholderPath)
                    episodeRef = try decodeRef(&reader, path: placeholderPath, normalizations: &normalizations)
                } else if key.equalsASCII("watchedAt") {
                    try tracker.markKnown(bit: 1, keyName: "watchedAt", objectPath: placeholderPath)
                    let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: placeholderPath)
                    watchedAt = try parseInstant(raw, path: placeholderPath, normalizations: &normalizations)
                } else {
                    let unknownKey = key.makeExactText()
                    try tracker.markUnknown(key: unknownKey, objectPath: placeholderPath)
                    try reader.skipValue(path: placeholderPath)
                    normalizations.record(.unknownFieldIgnored(path: "$.data.episodeProgress[\(index)].\(unknownKey.string)"))
                }
            }
        } catch let failure as BackupFailure {
            throw enrichIndexedPath(failure, collection: "$.data.episodeProgress", index: index)
        }

        guard let episodeRef else { throw missingField("$.data.episodeProgress[\(index)].episodeRef") }
        guard let watchedAt else { throw missingField("$.data.episodeProgress[\(index)].watchedAt") }
        return BackupWireEpisodeProgress(episodeRef: episodeRef, watchedAt: watchedAt)
    }

    private static func decodeRating(
        _ reader: inout StrictJSONReader,
        index: Int,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireRating {
        let basePath = "$.data.ratings[\(index)]"
        var mediaRef: BackupWireRef?
        var rating: Int32?
        var ratedAt: PortableInstant?
        var updatedAt: PortableInstant?
        var mediaType: MediaKind?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("mediaRef") {
                try tracker.markKnown(bit: 0, keyName: "mediaRef", objectPath: basePath)
                mediaRef = try decodeRef(&reader, path: "\(basePath).mediaRef", normalizations: &normalizations)
            } else if key.equalsASCII("rating") {
                try tracker.markKnown(bit: 1, keyName: "rating", objectPath: basePath)
                let parsed = try reader.readInt32(path: "\(basePath).rating")
                if !parsed.isCanonicalIntegerSpelling {
                    normalizations.record(.nonCanonicalNumericInteger(path: "\(basePath).rating"))
                }
                rating = parsed.value
            } else if key.equalsASCII("ratedAt") {
                try tracker.markKnown(bit: 2, keyName: "ratedAt", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).ratedAt")
                ratedAt = try parseInstant(raw, path: "\(basePath).ratedAt", normalizations: &normalizations)
            } else if key.equalsASCII("updatedAt") {
                try tracker.markKnown(bit: 3, keyName: "updatedAt", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).updatedAt")
                updatedAt = try parseInstant(raw, path: "\(basePath).updatedAt", normalizations: &normalizations)
            } else if key.equalsASCII("mediaType") {
                try tracker.markKnown(bit: 4, keyName: "mediaType", objectPath: basePath)
                if let raw = try reader.readOptionalString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).mediaType") {
                    mediaType = try parseMediaKind(raw, path: "\(basePath).mediaType")
                }
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let mediaRef else { throw missingField("\(basePath).mediaRef") }
        guard let rating else { throw missingField("\(basePath).rating") }
        guard let ratedAt else { throw missingField("\(basePath).ratedAt") }
        guard let updatedAt else { throw missingField("\(basePath).updatedAt") }
        return BackupWireRating(
            mediaRef: mediaRef,
            rating: rating,
            ratedAt: ratedAt,
            updatedAt: updatedAt,
            mediaType: mediaType
        )
    }

    // MARK: - Preferences (v1/v2 vs v3)

    private static func decodePreferences(
        _ reader: inout StrictJSONReader,
        version: PortableStore.ImportVersion,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWirePreferences {
        let basePath = "$.data.preferences"
        var notificationLeadDays: Int32?
        var notifyMovieReleases: Bool?
        var notifySeasonPremieres: Bool?
        var notifyEpisodeAirings: Bool?
        var theme: PortablePreferences.Theme?
        var language: PortablePreferences.Language?
        var hideEpisodeSpoilers: Bool?
        var displayModes: PortablePreferences.DisplayModes?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("notificationLeadDays") {
                try tracker.markKnown(bit: 0, keyName: "notificationLeadDays", objectPath: basePath)
                let parsed = try reader.readInt32(path: "\(basePath).notificationLeadDays")
                if !parsed.isCanonicalIntegerSpelling {
                    normalizations.record(.nonCanonicalNumericInteger(path: "\(basePath).notificationLeadDays"))
                }
                notificationLeadDays = parsed.value
            } else if key.equalsASCII("notifyMovieReleases") {
                try tracker.markKnown(bit: 1, keyName: "notifyMovieReleases", objectPath: basePath)
                notifyMovieReleases = try reader.readBool(path: "\(basePath).notifyMovieReleases")
            } else if key.equalsASCII("notifySeasonPremieres") {
                try tracker.markKnown(bit: 2, keyName: "notifySeasonPremieres", objectPath: basePath)
                notifySeasonPremieres = try reader.readBool(path: "\(basePath).notifySeasonPremieres")
            } else if key.equalsASCII("notifyEpisodeAirings") {
                try tracker.markKnown(bit: 3, keyName: "notifyEpisodeAirings", objectPath: basePath)
                notifyEpisodeAirings = try reader.readBool(path: "\(basePath).notifyEpisodeAirings")
            } else if version == .v3 && key.equalsASCII("theme") {
                try tracker.markKnown(bit: 4, keyName: "theme", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).theme")
                theme = try parseTheme(raw, path: "\(basePath).theme")
            } else if version == .v3 && key.equalsASCII("language") {
                try tracker.markKnown(bit: 5, keyName: "language", objectPath: basePath)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: "\(basePath).language")
                language = try parseLanguage(raw, path: "\(basePath).language")
            } else if version == .v3 && key.equalsASCII("hideEpisodeSpoilers") {
                try tracker.markKnown(bit: 6, keyName: "hideEpisodeSpoilers", objectPath: basePath)
                hideEpisodeSpoilers = try reader.readBool(path: "\(basePath).hideEpisodeSpoilers")
            } else if version == .v3 && key.equalsASCII("profileDisplayModes") {
                try tracker.markKnown(bit: 7, keyName: "profileDisplayModes", objectPath: basePath)
                displayModes = try decodeDisplayModes(&reader, normalizations: &normalizations)
            } else {
                // In v1/v2, theme/language/hideEpisodeSpoilers/profileDisplayModes are ignored per BACKUP-001.
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let notificationLeadDays else { throw missingField("\(basePath).notificationLeadDays") }
        guard let notifyMovieReleases else { throw missingField("\(basePath).notifyMovieReleases") }
        guard let notifySeasonPremieres else { throw missingField("\(basePath).notifySeasonPremieres") }
        guard let notifyEpisodeAirings else { throw missingField("\(basePath).notifyEpisodeAirings") }

        if version == .v3 {
            guard let theme else { throw missingField("\(basePath).theme") }
            guard let language else { throw missingField("\(basePath).language") }
            guard let hideEpisodeSpoilers else { throw missingField("\(basePath).hideEpisodeSpoilers") }
            guard let displayModes else { throw missingField("\(basePath).profileDisplayModes") }
            return BackupWirePreferences(
                notificationLeadDays: notificationLeadDays,
                notifyMovieReleases: notifyMovieReleases,
                notifySeasonPremieres: notifySeasonPremieres,
                notifyEpisodeAirings: notifyEpisodeAirings,
                theme: theme,
                language: language,
                hideEpisodeSpoilers: hideEpisodeSpoilers,
                displayModes: displayModes
            )
        } else {
            normalizations.record(.legacyPreferencesDefaulted(sourceVersion: version))
            return BackupWirePreferences(
                notificationLeadDays: notificationLeadDays,
                notifyMovieReleases: notifyMovieReleases,
                notifySeasonPremieres: notifySeasonPremieres,
                notifyEpisodeAirings: notifyEpisodeAirings,
                theme: .systemDefault,
                language: .english,
                hideEpisodeSpoilers: false,
                displayModes: PortablePreferences.DisplayModes()
            )
        }
    }

    private static func decodeDisplayModes(
        _ reader: inout StrictJSONReader,
        normalizations: inout BackupNormalizationSummary
    ) throws -> PortablePreferences.DisplayModes {
        let basePath = "$.data.preferences.profileDisplayModes"
        var watchedMovies: PortablePreferences.DisplayMode?
        var watchedTvSeries: PortablePreferences.DisplayMode?
        var watchLaterMovies: PortablePreferences.DisplayMode?
        var watchLaterTvSeries: PortablePreferences.DisplayMode?
        var favoritesMovies: PortablePreferences.DisplayMode?
        var favoritesTvSeries: PortablePreferences.DisplayMode?

        try reader.readObject(path: basePath) { reader, key, tracker in
            if key.equalsASCII("watchedMovies") {
                try tracker.markKnown(bit: 0, keyName: "watchedMovies", objectPath: basePath)
                watchedMovies = try readDisplayMode(&reader, path: "\(basePath).watchedMovies")
            } else if key.equalsASCII("watchedTvSeries") {
                try tracker.markKnown(bit: 1, keyName: "watchedTvSeries", objectPath: basePath)
                watchedTvSeries = try readDisplayMode(&reader, path: "\(basePath).watchedTvSeries")
            } else if key.equalsASCII("watchLaterMovies") {
                try tracker.markKnown(bit: 2, keyName: "watchLaterMovies", objectPath: basePath)
                watchLaterMovies = try readDisplayMode(&reader, path: "\(basePath).watchLaterMovies")
            } else if key.equalsASCII("watchLaterTvSeries") {
                try tracker.markKnown(bit: 3, keyName: "watchLaterTvSeries", objectPath: basePath)
                watchLaterTvSeries = try readDisplayMode(&reader, path: "\(basePath).watchLaterTvSeries")
            } else if key.equalsASCII("favoritesMovies") {
                try tracker.markKnown(bit: 4, keyName: "favoritesMovies", objectPath: basePath)
                favoritesMovies = try readDisplayMode(&reader, path: "\(basePath).favoritesMovies")
            } else if key.equalsASCII("favoritesTvSeries") {
                try tracker.markKnown(bit: 5, keyName: "favoritesTvSeries", objectPath: basePath)
                favoritesTvSeries = try readDisplayMode(&reader, path: "\(basePath).favoritesTvSeries")
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: basePath)
                try reader.skipValue(path: "\(basePath).\(unknownKey.string)")
                normalizations.record(.unknownFieldIgnored(path: "\(basePath).\(unknownKey.string)"))
            }
        }

        guard let watchedMovies else { throw missingField("\(basePath).watchedMovies") }
        guard let watchedTvSeries else { throw missingField("\(basePath).watchedTvSeries") }
        guard let watchLaterMovies else { throw missingField("\(basePath).watchLaterMovies") }
        guard let watchLaterTvSeries else { throw missingField("\(basePath).watchLaterTvSeries") }
        guard let favoritesMovies else { throw missingField("\(basePath).favoritesMovies") }
        guard let favoritesTvSeries else { throw missingField("\(basePath).favoritesTvSeries") }

        return PortablePreferences.DisplayModes(
            watchedMovies: watchedMovies,
            watchedTvSeries: watchedTvSeries,
            watchLaterMovies: watchLaterMovies,
            watchLaterTvSeries: watchLaterTvSeries,
            favoritesMovies: favoritesMovies,
            favoritesTvSeries: favoritesTvSeries
        )
    }

    // MARK: - Reference & Scalar Helpers

    private static func decodeRef(
        _ reader: inout StrictJSONReader,
        path: String,
        normalizations: inout BackupNormalizationSummary
    ) throws -> BackupWireRef {
        var source: ExternalProvider?
        var externalId: ExactText?

        try reader.readObject(path: path) { reader, key, tracker in
            if key.equalsASCII("source") {
                try tracker.markKnown(bit: 0, keyName: "source", objectPath: path)
                let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: path)
                source = try parseSourceProvider(raw, path: path)
            } else if key.equalsASCII("externalId") {
                try tracker.markKnown(bit: 1, keyName: "externalId", objectPath: path)
                externalId = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: path)
            } else {
                let unknownKey = key.makeExactText()
                try tracker.markUnknown(key: unknownKey, objectPath: path)
                try reader.skipValue(path: path)
                normalizations.record(.unknownFieldIgnored(path: "\(path).\(unknownKey.string)"))
            }
        }

        guard let source else { throw missingField("\(path).source") }
        guard let externalId else { throw missingField("\(path).externalId") }
        return BackupWireRef(source: source, externalId: externalId)
    }

    private static func parseSourceProvider(_ raw: ExactText, path: String) throws -> ExternalProvider {
        guard raw == ExactText("TMDB") else {
            throw unknownEnumError(path)
        }
        return .tmdb
    }

    private static func parseMediaKind(_ raw: ExactText, path: String) throws -> MediaKind {
        if raw == ExactText("MOVIE") { return .movie }
        if raw == ExactText("SERIES") { return .tvSeries }
        throw unknownEnumError(path)
    }

    private static func parseTheme(_ raw: ExactText, path: String) throws -> PortablePreferences.Theme {
        if raw == ExactText("SYSTEM_DEFAULT") { return .systemDefault }
        if raw == ExactText("LIGHT") { return .light }
        if raw == ExactText("DARK") { return .dark }
        throw unknownEnumError(path)
    }

    private static func parseLanguage(_ raw: ExactText, path: String) throws -> PortablePreferences.Language {
        if raw == ExactText("ENGLISH") { return .english }
        if raw == ExactText("ITALIAN") { return .italian }
        throw unknownEnumError(path)
    }

    private static func readDisplayMode(
        _ reader: inout StrictJSONReader,
        path: String
    ) throws -> PortablePreferences.DisplayMode {
        let raw = try reader.readString(maxUTF16Units: BackupLimits.maxStringUTF16Units, path: path)
        if raw == ExactText("LIST") { return .list }
        if raw == ExactText("GRID") { return .grid }
        throw unknownEnumError(path)
    }

    private static func parseInstant(
        _ raw: ExactText,
        path: String,
        normalizations: inout BackupNormalizationSummary
    ) throws -> PortableInstant {
        guard let instant = PortableInstant(iso8601: raw.string) else {
            throw BackupFailure(
                category: .invalidStructure,
                stage: .decode,
                code: .invalidTimestamp,
                path: path,
                detail: "Invalid ISO-8601 instant value."
            )
        }
        if raw != ExactText(instant.iso8601) {
            normalizations.record(.nonCanonicalInstantSpelling(path: path))
        }
        return instant
    }

    private static func parseCivilDate(_ raw: ExactText, path: String) throws -> CivilDate {
        guard let date = CivilDate(iso8601: raw.string) else {
            throw BackupFailure(
                category: .invalidStructure,
                stage: .decode,
                code: .invalidCivilDate,
                path: path,
                detail: "Invalid ISO-8601 civil date value."
            )
        }
        return date
    }

    private static func missingField(_ path: String) -> BackupFailure {
        BackupFailure(
            category: .invalidStructure,
            stage: .decode,
            code: .missingRequiredField,
            path: path,
            detail: "Required field is missing."
        )
    }

    private static func unknownEnumError(_ path: String) -> BackupFailure {
        BackupFailure(
            category: .invalidStructure,
            stage: .decode,
            code: .unknownEnumValue,
            path: path,
            detail: "Unsupported enum value."
        )
    }

    private static func enrichIndexedPath(
        _ failure: BackupFailure,
        collection: String,
        index: Int
    ) -> BackupFailure {
        guard failure.path.hasPrefix(collection),
              !failure.path.hasPrefix("\(collection)[")
        else { return failure }
        let suffix = failure.path.dropFirst(collection.count)
        return BackupFailure(
            category: failure.category,
            stage: failure.stage,
            code: failure.code,
            path: "\(collection)[\(index)]\(suffix)",
            detail: failure.detail
        )
    }
}
