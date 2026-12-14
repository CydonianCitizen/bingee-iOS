import Foundation

/// Semantic graph validator implementing BACKUP-002, D-02 (Option A), and D-03 early-rejection rules.
/// Uses O(1) indexed lookups and flat index-keyed fact arrays to prevent quadratic validation on large inputs.
enum BackupGraphValidator {
    // MARK: - Import Validation (Wire DTO -> Immutable Validated Snapshot)

    static func validateImport(
        _ document: consuming BackupWireDocument,
        context: RestoreValidationContext,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> ValidatedBackupSnapshot {
        let exportedAt = document.exportedAt
        let version = document.schemaVersion
        var normalizations = document.normalizations
        let data = document.data

        // 1. Validate media declarations and build indexed identity maps.
        var mediaMetadata: [MediaItem.PortableMetadata] = []
        mediaMetadata.reserveCapacity(data.media.count)
        var mediaFacts = Array(repeating: PortableStore.MediaFacts(), count: data.media.count)
        var mediaByQualifiedRef: [MediaReference: Int] = [:]
        mediaByQualifiedRef.reserveCapacity(data.media.count)
        var mediaByIdentifier: [ExternalIdentifier: [Int]] = [:]
        mediaByIdentifier.reserveCapacity(data.media.count)

        for (i, rawMedia) in data.media.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.media[\(i)]"
            guard rawMedia.title.isPortableLabel else {
                throw validationError(.blankLabel, path: "\(basePath).title", detail: "Media title must be nonblank.")
            }

            let posterURL = try evaluateArtworkURL(
                rawMedia.posterUrl,
                path: "\(basePath).posterUrl",
                stage: .validation,
                normalizations: &normalizations
            )

            if !rawMedia.isFavorite && rawMedia.favoriteAddedAt != nil {
                throw validationError(
                    .favoriteTimestampWithoutFavorite,
                    path: "\(basePath).favoriteAddedAt",
                    detail: "favoriteAddedAt cannot be present when isFavorite is false."
                )
            }

            let runtime: RuntimeMinutes?
            if let rawRuntime = rawMedia.runtimeMinutes {
                guard let parsed = RuntimeMinutes(rawRuntime) else {
                    throw validationError(
                        .nonPositiveRuntime,
                        path: "\(basePath).runtimeMinutes",
                        detail: "runtimeMinutes must be positive."
                    )
                }
                runtime = parsed
            } else {
                runtime = nil
            }

            guard rawMedia.genres.count <= BackupLimits.maxGenresPerMedia else {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .validation,
                    code: .tooManyGenres,
                    path: "\(basePath).genres",
                    detail: "Media genres exceed maximum of \(BackupLimits.maxGenresPerMedia)."
                )
            }
            var genres: [GenreLabel] = []
            genres.reserveCapacity(rawMedia.genres.count)
            for (gIdx, rawGenre) in rawMedia.genres.enumerated() {
                let gPath = "\(basePath).genres[\(gIdx)]"
                guard rawGenre.name.isPortableLabel else {
                    throw validationError(.blankLabel, path: "\(gPath).name", detail: "Genre name must be nonblank.")
                }
                let genreIdentity: GenreIdentity?
                switch (rawGenre.source, rawGenre.genreId) {
                case (nil, nil):
                    genreIdentity = nil
                case (let provider?, let rawID?):
                    guard provider == .tmdb else {
                        throw validationError(
                            .unsupportedExternalProvider,
                            path: "\(gPath).source",
                            detail: "Unsupported genre source."
                        )
                    }
                    guard let parsed = GenreIdentity(provider: provider, id: rawID) else {
                        throw validationError(
                            .nonPositiveGenreID,
                            path: "\(gPath).genreId",
                            detail: "TMDB genreId must be a positive signed 64-bit integer."
                        )
                    }
                    genreIdentity = parsed
                default:
                    throw validationError(
                        .invalidGenreIdentityPair,
                        path: gPath,
                        detail: "Genre source and genreId must both be present or both be null/absent."
                    )
                }
                guard let label = GenreLabel(name: rawGenre.name, identity: genreIdentity) else {
                    throw validationError(.blankLabel, path: "\(gPath).name", detail: "Invalid genre label.")
                }
                genres.append(label)
            }

            let primaryIdentifier = try parseDeclaredTMDBIdentifier(
                rawMedia.primaryRef,
                path: "\(basePath).primaryRef.externalId",
                stage: .validation,
                normalizations: &normalizations
            )
            let primaryRef = MediaReference(kind: rawMedia.mediaType, identifier: primaryIdentifier)

            guard !rawMedia.externalRefs.isEmpty else {
                throw validationError(
                    .emptyExternalRefs,
                    path: "\(basePath).externalRefs",
                    detail: "externalRefs must contain at least one reference."
                )
            }
            guard rawMedia.externalRefs.count <= BackupLimits.maxExternalRefsPerMedia else {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .validation,
                    code: .tooManyExternalRefs,
                    path: "\(basePath).externalRefs",
                    detail: "externalRefs exceed maximum of \(BackupLimits.maxExternalRefsPerMedia)."
                )
            }

            var seenAliasesInMedia: Set<MediaReference> = []
            seenAliasesInMedia.reserveCapacity(rawMedia.externalRefs.count)
            var orderedAliasesInMedia: [MediaReference] = []
            orderedAliasesInMedia.reserveCapacity(rawMedia.externalRefs.count)

            for (rIdx, rawRef) in rawMedia.externalRefs.enumerated() {
                let extID = try parseDeclaredTMDBIdentifier(
                    rawRef,
                    path: "\(basePath).externalRefs[\(rIdx)].externalId",
                    stage: .validation,
                    normalizations: &normalizations
                )
                let mediaRef = MediaReference(kind: rawMedia.mediaType, identifier: extID)
                guard seenAliasesInMedia.insert(mediaRef).inserted else {
                    throw BackupFailure(
                        category: .duplicateIdentity,
                        stage: .validation,
                        code: .duplicateAliasWithinMedia,
                        path: "\(basePath).externalRefs[\(rIdx)]",
                        detail: "Duplicate canonical alias within the same media entry."
                    )
                }
                orderedAliasesInMedia.append(mediaRef)
            }

            guard seenAliasesInMedia.contains(primaryRef) else {
                throw validationError(
                    .primaryNotInAliases,
                    path: "\(basePath).primaryRef",
                    detail: "primaryRef must belong to the media entry's externalRefs set."
                )
            }

            for mediaRef in orderedAliasesInMedia {
                if mediaByQualifiedRef[mediaRef] != nil {
                    throw BackupFailure(
                        category: .conflictingReference,
                        stage: .validation,
                        code: .duplicateMediaDeclaration,
                        path: "\(basePath).externalRefs",
                        detail: "External reference already declared by another media entry of the same mediaType."
                    )
                }
            }

            guard let aliasGroup = MediaAliases(orderedAliasesInMedia),
                  let metadata = MediaItem.PortableMetadata(
                    aliases: aliasGroup,
                    title: rawMedia.title,
                    originalTitle: rawMedia.originalTitle,
                    overview: rawMedia.overview,
                    posterURL: posterURL,
                    releaseDate: rawMedia.releaseDate,
                    runtime: runtime,
                    genres: genres
                  )
            else {
                throw validationError(.blankLabel, path: basePath, detail: "Invalid portable media metadata.")
            }

            mediaMetadata.append(metadata)
            if rawMedia.isFavorite {
                mediaFacts[i].favorite = Favorite(addedAt: rawMedia.favoriteAddedAt)
            }
            for mediaRef in orderedAliasesInMedia {
                mediaByQualifiedRef[mediaRef] = i
                mediaByIdentifier[mediaRef.identifier, default: []].append(i)
            }
        }

        // Helper for O(1) media reference resolution.
        func resolveMedia(
            _ rawRef: BackupWireRef,
            expectedKind: MediaKind?,
            path: String
        ) throws -> Int {
            guard let identifier = try parseLookupTMDBIdentifier(
                rawRef,
                path: path,
                stage: .validation,
                normalizations: &normalizations
            ) else {
                throw BackupFailure(
                    category: .missingReference,
                    stage: .validation,
                    code: .missingMediaReference,
                    path: path,
                    detail: "Referenced media does not exist in backup."
                )
            }

            if let expectedKind {
                if let index = mediaByQualifiedRef[MediaReference(kind: expectedKind, identifier: identifier)] {
                    return index
                }
                if let others = mediaByIdentifier[identifier], !others.isEmpty {
                    throw BackupFailure(
                        category: .conflictingReference,
                        stage: .validation,
                        code: .mediaKindMismatch,
                        path: path,
                        detail: "Referenced media exists under a different mediaType."
                    )
                }
                throw BackupFailure(
                    category: .missingReference,
                    stage: .validation,
                    code: .missingMediaReference,
                    path: path,
                    detail: "Referenced media does not exist in backup."
                )
            } else {
                let candidates = mediaByIdentifier[identifier] ?? []
                if candidates.isEmpty {
                    throw BackupFailure(
                        category: .missingReference,
                        stage: .validation,
                        code: .missingMediaReference,
                        path: path,
                        detail: "Referenced media does not exist in backup."
                    )
                }
                if candidates.count > 1 {
                    throw BackupFailure(
                        category: .conflictingReference,
                        stage: .validation,
                        code: .ambiguousUntypedReference,
                        path: path,
                        detail: "Untyped reference matches both a MOVIE and a SERIES with the same external ID."
                    )
                }
                return candidates[0]
            }
        }

        // 2. Validate seasons.
        var seasons: [ValidatedSeasonEntry] = []
        seasons.reserveCapacity(data.seasons.count)
        var seasonParentMediaIndex: [Int] = []
        seasonParentMediaIndex.reserveCapacity(data.seasons.count)
        var seasonByRef: [SeasonReference: Int] = [:]
        seasonByRef.reserveCapacity(data.seasons.count)
        var seasonPositionsByMedia: [Int: Set<Int32>] = [:]

        for (i, rawSeason) in data.seasons.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.seasons[\(i)]"
            let extID = try parseDeclaredTMDBIdentifier(
                rawSeason.externalRef,
                path: "\(basePath).externalRef.externalId",
                stage: .validation,
                normalizations: &normalizations
            )
            let seasonRef = SeasonReference(identifier: extID)
            guard seasonByRef[seasonRef] == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicateSeasonReference,
                    path: "\(basePath).externalRef",
                    detail: "Duplicate season external reference."
                )
            }

            let mediaIndex = try resolveMedia(
                rawSeason.mediaRef,
                expectedKind: .tvSeries,
                path: "\(basePath).mediaRef"
            )

            guard let seasonNumber = SeasonNumber(rawSeason.seasonNumber) else {
                throw validationError(
                    .negativeSeasonNumber,
                    path: "\(basePath).seasonNumber",
                    detail: "seasonNumber must be non-negative."
                )
            }
            guard seasonPositionsByMedia[mediaIndex, default: []].insert(seasonNumber.value).inserted else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicateSeasonPosition,
                    path: "\(basePath).seasonNumber",
                    detail: "Duplicate seasonNumber within the same series."
                )
            }

            guard rawSeason.episodeCount >= 0 else {
                throw validationError(
                    .negativeEpisodeCount,
                    path: "\(basePath).episodeCount",
                    detail: "episodeCount must be non-negative."
                )
            }
            guard let coverage = SeasonCoverage(
                declaredEpisodeCount: rawSeason.episodeCount,
                isKnownEmpty: rawSeason.isKnownEmpty
            ) else {
                throw validationError(
                    .knownEmptySeasonInconsistent,
                    path: "\(basePath).isKnownEmpty",
                    detail: "isKnownEmpty true requires episodeCount == 0."
                )
            }

            let posterURL = try evaluateArtworkURL(
                rawSeason.posterUrl,
                path: "\(basePath).posterUrl",
                stage: .validation,
                normalizations: &normalizations
            )

            guard let identity = SeasonIdentity(
                reference: seasonRef,
                series: mediaMetadata[mediaIndex].aliases.primary,
                number: seasonNumber
            ) else {
                throw validationError(.mediaKindMismatch, path: basePath, detail: "Season parent must be a SERIES.")
            }

            seasonByRef[seasonRef] = i
            seasonParentMediaIndex.append(mediaIndex)
            seasons.append(ValidatedSeasonEntry(
                identity: identity,
                metadata: PortableStore.SeasonMetadata(
                    name: rawSeason.name,
                    overview: rawSeason.overview,
                    posterURL: posterURL,
                    airDate: rawSeason.airDate
                ),
                coverage: coverage
            ))
        }

        // 3. Validate episodes (optimized for 100k–500k records).
        var episodeIdentities: [EpisodeIdentity] = []
        episodeIdentities.reserveCapacity(data.episodes.count)
        var episodeMetadataList: [PortableStore.EpisodeMetadata] = []
        episodeMetadataList.reserveCapacity(data.episodes.count)
        var episodeParentMediaIndex: [Int] = []
        episodeParentMediaIndex.reserveCapacity(data.episodes.count)
        var episodeByRef: [EpisodeReference: Int] = [:]
        episodeByRef.reserveCapacity(data.episodes.count)
        var episodePositionsBySeason = Array(repeating: Set<Int32>(), count: seasons.count)

        for (i, rawEpisode) in data.episodes.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let extID = try parseDeclaredTMDBIdentifier(
                rawEpisode.externalRef,
                path: "$.data.episodes[\(i)].externalRef.externalId",
                stage: .validation,
                normalizations: &normalizations
            )
            let episodeRef = EpisodeReference(identifier: extID)
            guard episodeByRef[episodeRef] == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicateEpisodeReference,
                    path: "$.data.episodes[\(i)].externalRef",
                    detail: "Duplicate episode external reference."
                )
            }

            guard let seasonExtID = try parseLookupTMDBIdentifier(
                rawEpisode.seasonRef,
                path: "$.data.episodes[\(i)].seasonRef",
                stage: .validation,
                normalizations: &normalizations
            ), let seasonIndex = seasonByRef[SeasonReference(identifier: seasonExtID)] else {
                throw BackupFailure(
                    category: .missingReference,
                    stage: .validation,
                    code: .missingSeasonReference,
                    path: "$.data.episodes[\(i)].seasonRef",
                    detail: "Referenced parent season does not exist in backup."
                )
            }

            if seasons[seasonIndex].coverage.isKnownEmpty {
                throw validationError(
                    .knownEmptySeasonHasEpisodes,
                    path: "$.data.episodes[\(i)].seasonRef",
                    detail: "Season marked isKnownEmpty cannot contain episode rows."
                )
            }

            guard let episodeNumber = EpisodeNumber(rawEpisode.episodeNumber) else {
                throw validationError(
                    .nonPositiveEpisodeNumber,
                    path: "$.data.episodes[\(i)].episodeNumber",
                    detail: "episodeNumber must be positive."
                )
            }
            guard episodePositionsBySeason[seasonIndex].insert(episodeNumber.value).inserted else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicateEpisodePosition,
                    path: "$.data.episodes[\(i)].episodeNumber",
                    detail: "Duplicate episodeNumber within the same season."
                )
            }

            let runtime: RuntimeMinutes?
            if let rawRuntime = rawEpisode.runtimeMinutes {
                guard let parsed = RuntimeMinutes(rawRuntime) else {
                    throw validationError(
                        .nonPositiveRuntime,
                        path: "$.data.episodes[\(i)].runtimeMinutes",
                        detail: "Episode runtimeMinutes must be positive."
                    )
                }
                runtime = parsed
            } else {
                runtime = nil
            }

            let stillURL: ExactText?
            if rawEpisode.stillUrl != nil {
                stillURL = try evaluateArtworkURL(
                    rawEpisode.stillUrl,
                    path: "$.data.episodes[\(i)].stillUrl",
                    stage: .validation,
                    normalizations: &normalizations
                )
            } else {
                stillURL = nil
            }

            episodeByRef[episodeRef] = i
            episodeParentMediaIndex.append(seasonParentMediaIndex[seasonIndex])
            episodeIdentities.append(EpisodeIdentity(
                reference: episodeRef,
                season: seasons[seasonIndex].identity.reference,
                number: episodeNumber
            ))
            episodeMetadataList.append(PortableStore.EpisodeMetadata(
                title: rawEpisode.title,
                overview: rawEpisode.overview,
                airDate: rawEpisode.airDate,
                runtime: runtime,
                stillURL: stillURL
            ))
        }

        // 4. Validate personal facts keyed by RESOLVED media/episode identity (D-02 / D-03 early rejection).
        for (i, entry) in data.library.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let mediaIndex = try resolveMedia(
                entry.mediaRef,
                expectedKind: entry.mediaType,
                path: "$.data.library[\(i)].mediaRef"
            )
            guard mediaFacts[mediaIndex].membership == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.library[\(i)]",
                    detail: "Multiple library entries resolve to the same media identity."
                )
            }
            mediaFacts[mediaIndex].membership = LibraryMembership(addedAt: entry.addedAt)
        }

        for (i, entry) in data.movieProgress.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let mediaIndex = try resolveMedia(
                entry.mediaRef,
                expectedKind: .movie,
                path: "$.data.movieProgress[\(i)].mediaRef"
            )
            guard mediaFacts[mediaIndex].movieViewing == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.movieProgress[\(i)]",
                    detail: "Multiple movieProgress entries resolve to the same movie identity."
                )
            }
            if let watchedDate = entry.watchedDate {
                guard PortableWatchDatePolicy.permits(
                    watchedDate,
                    restoreLocalDate: context.restoreLocalDate,
                    exportedAt: document.exportedAt,
                    restoreInstant: context.restoreInstant
                ) else {
                    throw validationError(
                        .futureWatchedDate,
                        path: "$.data.movieProgress[\(i)].watchedDate",
                        detail: "Movie watchedDate exceeds restore UTC+14 midnight cutoff."
                    )
                }
            }
            mediaFacts[mediaIndex].movieViewing = MovieViewing(
                watchedAt: entry.watchedAt,
                watchedDate: entry.watchedDate
            )
        }

        for (i, entry) in data.seriesProgress.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let mediaIndex = try resolveMedia(
                entry.mediaRef,
                expectedKind: .tvSeries,
                path: "$.data.seriesProgress[\(i)].mediaRef"
            )
            guard mediaFacts[mediaIndex].seriesCompletion == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.seriesProgress[\(i)]",
                    detail: "Multiple seriesProgress entries resolve to the same series identity."
                )
            }
            if let watchedDate = entry.watchedDate {
                guard PortableWatchDatePolicy.permits(
                    watchedDate,
                    restoreLocalDate: context.restoreLocalDate,
                    exportedAt: document.exportedAt,
                    restoreInstant: context.restoreInstant
                ) else {
                    throw validationError(
                        .futureWatchedDate,
                        path: "$.data.seriesProgress[\(i)].watchedDate",
                        detail: "Series watchedDate exceeds restore UTC+14 midnight cutoff."
                    )
                }
            }
            mediaFacts[mediaIndex].seriesCompletion = SeriesCompletion(
                completedAt: entry.completedAt,
                watchedDate: entry.watchedDate
            )
        }

        for (i, entry) in data.abandonedSeries.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let mediaIndex = try resolveMedia(
                entry.mediaRef,
                expectedKind: .tvSeries,
                path: "$.data.abandonedSeries[\(i)].mediaRef"
            )
            // D-03 corrective policy: validate abandonment against resolved series membership.
            guard mediaFacts[mediaIndex].membership != nil else {
                throw validationError(
                    .abandonedSeriesNotInLibrary,
                    path: "$.data.abandonedSeries[\(i)].mediaRef",
                    detail: "Abandoned series must belong to library membership."
                )
            }
            guard !mediaFacts[mediaIndex].isAbandoned else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.abandonedSeries[\(i)]",
                    detail: "Multiple abandonedSeries entries resolve to the same series identity."
                )
            }
            mediaFacts[mediaIndex].isAbandoned = true
        }

        var episodeViewings = Array<EpisodeViewing?>(repeating: nil, count: episodeIdentities.count)
        var mediaHasWatchedEpisode = Array(repeating: false, count: mediaMetadata.count)

        for (i, entry) in data.episodeProgress.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            guard let epExtID = try parseLookupTMDBIdentifier(
                entry.episodeRef,
                path: "$.data.episodeProgress[\(i)].episodeRef",
                stage: .validation,
                normalizations: &normalizations
            ), let epIndex = episodeByRef[EpisodeReference(identifier: epExtID)] else {
                throw BackupFailure(
                    category: .missingReference,
                    stage: .validation,
                    code: .missingEpisodeReference,
                    path: "$.data.episodeProgress[\(i)].episodeRef",
                    detail: "Referenced episode does not exist in backup."
                )
            }
            guard episodeViewings[epIndex] == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.episodeProgress[\(i)]",
                    detail: "Multiple episodeProgress entries resolve to the same episode identity."
                )
            }
            episodeViewings[epIndex] = EpisodeViewing(watchedAt: entry.watchedAt)
            mediaHasWatchedEpisode[episodeParentMediaIndex[epIndex]] = true
        }

        for (i, entry) in data.ratings.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let mediaIndex = try resolveMedia(
                entry.mediaRef,
                expectedKind: entry.mediaType,
                path: "$.data.ratings[\(i)].mediaRef"
            )
            guard mediaFacts[mediaIndex].rating == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .validation,
                    code: .duplicatePersonalFact,
                    path: "$.data.ratings[\(i)]",
                    detail: "Multiple ratings resolve to the same media identity."
                )
            }
            guard (1...10).contains(entry.rating) else {
                throw validationError(
                    .invalidRatingRange,
                    path: "$.data.ratings[\(i)].rating",
                    detail: "Rating must be between 1 and 10."
                )
            }
            guard entry.updatedAt >= entry.ratedAt else {
                throw validationError(
                    .invalidRatingOrder,
                    path: "$.data.ratings[\(i)].updatedAt",
                    detail: "Rating updatedAt must be greater than or equal to ratedAt."
                )
            }
            guard let rating = PersonalRating(
                value: entry.rating,
                ratedAt: entry.ratedAt,
                updatedAt: entry.updatedAt
            ) else {
                throw validationError(.invalidRatingRange, path: "$.data.ratings[\(i)]", detail: "Invalid rating.")
            }
            mediaFacts[mediaIndex].rating = rating
        }

        // 5. Validate portable preferences.
        guard let leadDays = PortablePreferences.NotificationLeadDays(
            rawValue: data.preferences.notificationLeadDays
        ) else {
            throw validationError(
                .invalidNotificationLeadDays,
                path: "$.data.preferences.notificationLeadDays",
                detail: "notificationLeadDays must be 0, 1, 3, or 7."
            )
        }
        let preferences = PortablePreferences(
            theme: data.preferences.theme,
            language: data.preferences.language,
            hideEpisodeSpoilers: data.preferences.hideEpisodeSpoilers,
            displayModes: data.preferences.displayModes,
            notificationLeadDays: leadDays,
            notifyMovieReleases: data.preferences.notifyMovieReleases,
            notifySeasonPremieres: data.preferences.notifySeasonPremieres,
            notifyEpisodeAirings: data.preferences.notifyEpisodeAirings
        )

        // 6. Assemble canonical validated entries with D-02 Option A per-entity retention.
        var validatedMedia: [ValidatedMediaEntry] = []
        validatedMedia.reserveCapacity(mediaMetadata.count)
        var favoriteCount = 0

        for i in 0..<mediaMetadata.count {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let meta = mediaMetadata[i]
            let facts = mediaFacts[i]
            if facts.favorite != nil { favoriteCount += 1 }
            let hasPersonal = hasAnyPersonalFact(facts, hasWatchedEpisode: mediaHasWatchedEpisode[i])

            var reasons: Set<PortableStore.RetentionReason> = []
            if !hasPersonal {
                reasons.insert(.metadataOnly)
            }
            if meta.aliases.primary.kind == .tvSeries && meta.runtime != nil {
                reasons.insert(.positiveSeriesRuntime)
            }
            let retention = PortableStore.ImportRetention(sourceVersion: version, reasons: reasons)

            validatedMedia.append(ValidatedMediaEntry(
                metadata: meta,
                facts: facts,
                retention: retention,
                hasPersonalFacts: hasPersonal
            ))
        }

        // Release temporary validation indexes and intermediate arrays before sorting and byte-size measurement.
        mediaByQualifiedRef.removeAll(keepingCapacity: false)
        mediaByIdentifier.removeAll(keepingCapacity: false)
        seasonParentMediaIndex.removeAll(keepingCapacity: false)
        seasonByRef.removeAll(keepingCapacity: false)
        seasonPositionsByMedia.removeAll(keepingCapacity: false)
        episodeParentMediaIndex.removeAll(keepingCapacity: false)
        episodeByRef.removeAll(keepingCapacity: false)
        episodePositionsBySeason.removeAll(keepingCapacity: false)
        mediaMetadata.removeAll(keepingCapacity: false)
        mediaFacts.removeAll(keepingCapacity: false)
        mediaHasWatchedEpisode.removeAll(keepingCapacity: false)

        var validatedEpisodes: [ValidatedEpisodeEntry] = []
        validatedEpisodes.reserveCapacity(episodeIdentities.count)
        for i in 0..<episodeIdentities.count {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            validatedEpisodes.append(ValidatedEpisodeEntry(
                identity: episodeIdentities[i],
                metadata: episodeMetadataList[i],
                viewing: episodeViewings[i]
            ))
        }
        episodeIdentities.removeAll(keepingCapacity: false)
        episodeMetadataList.removeAll(keepingCapacity: false)
        episodeViewings.removeAll(keepingCapacity: false)

        let counts = PortableStore.PortableRecordCounts(
            media: validatedMedia.count,
            seasons: seasons.count,
            episodes: validatedEpisodes.count,
            library: data.library.count,
            movieProgress: data.movieProgress.count,
            seriesProgress: data.seriesProgress.count,
            abandonedSeries: data.abandonedSeries.count,
            episodeProgress: data.episodeProgress.count,
            ratings: data.ratings.count
        )
        // Release raw wire DTOs before sorting and byte-size measurement.
        _ = consume data
        _ = consume document

        // Canonical deterministic ordering for immutable snapshot representation.
        sortCanonicalEntries(media: &validatedMedia, seasons: &seasons, episodes: &validatedEpisodes)

        let prepared = PreparedExportGraph(
            assessmentInstant: context.restoreInstant,
            sourceVersion: version,
            exportedAt: exportedAt,
            media: validatedMedia,
            seasons: seasons,
            episodes: validatedEpisodes,
            preferences: preferences,
            counts: counts,
            favoriteCount: favoriteCount,
            normalizations: normalizations,
            nonTMDBBlockers: []
        )
        return try prepared.measuredSnapshot(maxEncodedBytes: maxEncodedBytes)
    }

    // MARK: - Export Graph Validation (Programmatic / Persistence Graph -> Validated Snapshot)

    /// Validated and canonically sorted export graph prior to eligibility byte measurement or encoding.
    /// Deliberately carries no `BackupExportEligibility` so unmeasured graphs cannot be mistaken for exportable.
    struct PreparedExportGraph: Equatable, Sendable {
        let assessmentInstant: PortableInstant
        let sourceVersion: PortableStore.ImportVersion
        let exportedAt: PortableInstant
        let media: [ValidatedMediaEntry]
        let seasons: [ValidatedSeasonEntry]
        let episodes: [ValidatedEpisodeEntry]
        let preferences: PortablePreferences
        let counts: PortableStore.PortableRecordCounts
        let favoriteCount: Int
        let normalizations: BackupNormalizationSummary
        let nonTMDBBlockers: [BackupExportBlockingReason]

        fileprivate init(
            assessmentInstant: PortableInstant,
            sourceVersion: PortableStore.ImportVersion,
            exportedAt: PortableInstant,
            media: [ValidatedMediaEntry],
            seasons: [ValidatedSeasonEntry],
            episodes: [ValidatedEpisodeEntry],
            preferences: PortablePreferences,
            counts: PortableStore.PortableRecordCounts,
            favoriteCount: Int,
            normalizations: BackupNormalizationSummary,
            nonTMDBBlockers: [BackupExportBlockingReason]
        ) {
            self.assessmentInstant = assessmentInstant
            self.sourceVersion = sourceVersion
            self.exportedAt = exportedAt
            self.media = media
            self.seasons = seasons
            self.episodes = episodes
            self.preferences = preferences
            self.counts = counts
            self.favoriteCount = favoriteCount
            self.normalizations = normalizations
            self.nonTMDBBlockers = nonTMDBBlockers
        }
    }

    /// Validates a domain graph for canonical v3 export with mandatory canonical byte measurement.
    /// - Computes export eligibility using the envelope clock per D-02.3, independently of the restore-device date policy.
    /// - Excludes ordinary disposable cache media (`!hasPersonalFacts && retention == nil`) along with
    ///   their seasons/episodes while keeping protected imported metadata-only media as D-02 blockers.
    static func validateForExport(
        _ graph: consuming PortableBackupGraph,
        exportedAt: PortableInstant,
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes
    ) throws -> ValidatedBackupSnapshot {
        let prepared = try prepareExportGraph(graph, exportedAt: exportedAt)
        return try prepared.measuredSnapshot(maxEncodedBytes: maxEncodedBytes)
    }

    static func prepareExportGraph(
        _ graph: consuming PortableBackupGraph,
        exportedAt: PortableInstant
    ) throws -> PreparedExportGraph {
        let preferences = graph.preferences
        var mediaByQualifiedRef: [MediaReference: Int] = [:]
        mediaByQualifiedRef.reserveCapacity(graph.media.count)
        var nonTMDBBlockers: [BackupExportBlockingReason] = []
        var normalizations = BackupNormalizationSummary()

        // 1. Validate media identity uniqueness and fact-kind consistency.
        for (i, item) in graph.media.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.media[\(i)]"
            let kind = item.metadata.aliases.primary.kind

            for (rIdx, ref) in item.metadata.aliases.references.enumerated() {
                if mediaByQualifiedRef[ref] != nil {
                    throw BackupFailure(
                        category: .conflictingReference,
                        stage: .exportValidation,
                        code: .duplicateMediaDeclaration,
                        path: "\(basePath).externalRefs[\(rIdx)]",
                        detail: "External reference already declared by another media entry."
                    )
                }
            }

            if kind == .movie {
                if item.facts.seriesCompletion != nil {
                    throw exportValidationError(.mediaKindMismatch, path: basePath, detail: "Movie cannot have seriesCompletion.")
                }
                if item.facts.isAbandoned {
                    throw exportValidationError(.mediaKindMismatch, path: basePath, detail: "Movie cannot be abandoned.")
                }
            } else {
                if item.facts.movieViewing != nil {
                    throw exportValidationError(.mediaKindMismatch, path: basePath, detail: "Series cannot have movieViewing.")
                }
                if item.facts.isAbandoned && item.facts.membership == nil {
                    throw exportValidationError(.abandonedSeriesNotInLibrary, path: basePath, detail: "Abandoned series must belong to library.")
                }
            }

            for ref in item.metadata.aliases.references {
                mediaByQualifiedRef[ref] = i
            }
        }

        // 2. Validate season identities and map them to parent media indices.
        var seasonByRef: [SeasonReference: Int] = [:]
        seasonByRef.reserveCapacity(graph.seasons.count)
        var seasonParentMediaIndex: [Int] = []
        seasonParentMediaIndex.reserveCapacity(graph.seasons.count)
        var seasonPositionsByMedia: [Int: Set<Int32>] = [:]
        var canonicalSeasonIdentities: [SeasonIdentity] = []
        canonicalSeasonIdentities.reserveCapacity(graph.seasons.count)

        for (i, season) in graph.seasons.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.seasons[\(i)]"
            guard seasonByRef[season.identity.reference] == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .exportValidation,
                    code: .duplicateSeasonReference,
                    path: "\(basePath).externalRef",
                    detail: "Duplicate season reference."
                )
            }
            guard let mediaIndex = mediaByQualifiedRef[season.identity.series] else {
                throw BackupFailure(
                    category: .missingReference,
                    stage: .exportValidation,
                    code: .missingMediaReference,
                    path: "\(basePath).mediaRef",
                    detail: "Season parent series not found in graph."
                )
            }
            guard seasonPositionsByMedia[mediaIndex, default: []].insert(season.identity.number.value).inserted else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .exportValidation,
                    code: .duplicateSeasonPosition,
                    path: "\(basePath).seasonNumber",
                    detail: "Duplicate seasonNumber within series."
                )
            }
            guard let canonicalIdentity = SeasonIdentity(
                reference: season.identity.reference,
                series: graph.media[mediaIndex].metadata.aliases.primary,
                number: season.identity.number
            ) else {
                throw exportValidationError(.mediaKindMismatch, path: basePath, detail: "Season parent must be SERIES.")
            }
            seasonByRef[season.identity.reference] = i
            seasonParentMediaIndex.append(mediaIndex)
            canonicalSeasonIdentities.append(canonicalIdentity)
        }

        // 3. Validate episode identities and track watched episodes per media.
        var episodeByRef: [EpisodeReference: Int] = [:]
        episodeByRef.reserveCapacity(graph.episodes.count)
        var episodeParentMediaIndex: [Int] = []
        episodeParentMediaIndex.reserveCapacity(graph.episodes.count)
        var episodePositionsBySeason = Array(repeating: Set<Int32>(), count: graph.seasons.count)
        var mediaHasWatchedEpisode = Array(repeating: false, count: graph.media.count)

        for (i, episode) in graph.episodes.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.episodes[\(i)]"
            guard episodeByRef[episode.identity.reference] == nil else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .exportValidation,
                    code: .duplicateEpisodeReference,
                    path: "\(basePath).externalRef",
                    detail: "Duplicate episode reference."
                )
            }
            guard let seasonIndex = seasonByRef[episode.identity.season] else {
                throw BackupFailure(
                    category: .missingReference,
                    stage: .exportValidation,
                    code: .missingSeasonReference,
                    path: "\(basePath).seasonRef",
                    detail: "Episode parent season not found in graph."
                )
            }
            if graph.seasons[seasonIndex].coverage.isKnownEmpty {
                throw exportValidationError(
                    .knownEmptySeasonHasEpisodes,
                    path: "\(basePath).seasonRef",
                    detail: "Season marked isKnownEmpty cannot contain episodes."
                )
            }
            guard episodePositionsBySeason[seasonIndex].insert(episode.identity.number.value).inserted else {
                throw BackupFailure(
                    category: .duplicateIdentity,
                    stage: .exportValidation,
                    code: .duplicateEpisodePosition,
                    path: "\(basePath).episodeNumber",
                    detail: "Duplicate episodeNumber within season."
                )
            }

            let parentMedia = seasonParentMediaIndex[seasonIndex]
            if episode.viewing != nil {
                mediaHasWatchedEpisode[parentMedia] = true
            }
            episodeByRef[episode.identity.reference] = i
            episodeParentMediaIndex.append(parentMedia)
        }

        // 4. Exclude ordinary disposable cache BEFORE collecting export blockers, limits, and artwork normalizations.
        var includeMedia = Array(repeating: false, count: graph.media.count)
        var includedMedia: [ValidatedMediaEntry] = []
        includedMedia.reserveCapacity(graph.media.count)

        var favoriteCount = 0
        var libraryCount = 0
        var movieProgressCount = 0
        var seriesProgressCount = 0
        var abandonedSeriesCount = 0
        var ratingsCount = 0

        for (i, item) in graph.media.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let hasPersonal = hasAnyPersonalFact(item.facts, hasWatchedEpisode: mediaHasWatchedEpisode[i])
            let hasProtectedMetadataOnly = item.retention?.reasons.contains(.metadataOnly) == true
            let hasPositiveSeriesRuntime = item.metadata.aliases.primary.kind == .tvSeries && item.metadata.runtime != nil

            // Ordinary disposable cache titles (no personal facts, not retained metadata-only, no series runtime)
            // are excluded from export without blocking or normalizing.
            guard hasPersonal || hasProtectedMetadataOnly || hasPositiveSeriesRuntime else {
                continue
            }

            let basePath = "$.data.media[\(i)]"
            guard item.metadata.aliases.references.count <= BackupLimits.maxExternalRefsPerMedia else {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .exportValidation,
                    code: .tooManyExternalRefs,
                    path: "\(basePath).externalRefs",
                    detail: "externalRefs exceed maximum of \(BackupLimits.maxExternalRefsPerMedia)."
                )
            }
            for (rIdx, ref) in item.metadata.aliases.references.enumerated() where ref.identifier.provider != .tmdb {
                nonTMDBBlockers.append(.unsupportedExternalProvider(
                    path: "\(basePath).externalRefs[\(rIdx)]",
                    provider: ref.identifier.provider
                ))
            }
            for (gIdx, genre) in item.metadata.genres.enumerated() {
                if let identity = genre.identity, identity.provider != .tmdb {
                    nonTMDBBlockers.append(.unsupportedExternalProvider(
                        path: "\(basePath).genres[\(gIdx)]",
                        provider: identity.provider
                    ))
                }
            }

            let sanitizedPoster = try evaluateArtworkURL(
                item.metadata.posterURL,
                path: "\(basePath).posterUrl",
                stage: .exportValidation,
                normalizations: &normalizations
            )
            let sanitizedMeta: MediaItem.PortableMetadata
            if sanitizedPoster == item.metadata.posterURL {
                sanitizedMeta = item.metadata
            } else {
                guard let rebuilt = MediaItem.PortableMetadata(
                    aliases: item.metadata.aliases,
                    title: item.metadata.title,
                    originalTitle: item.metadata.originalTitle,
                    overview: item.metadata.overview,
                    posterURL: sanitizedPoster,
                    releaseDate: item.metadata.releaseDate,
                    runtime: item.metadata.runtime,
                    genres: item.metadata.genres
                ) else {
                    throw exportValidationError(.blankLabel, path: basePath, detail: "Invalid media metadata.")
                }
                sanitizedMeta = rebuilt
            }

            includeMedia[i] = true
            if item.facts.favorite != nil { favoriteCount += 1 }
            if item.facts.membership != nil { libraryCount += 1 }
            if item.facts.movieViewing != nil { movieProgressCount += 1 }
            if item.facts.seriesCompletion != nil { seriesProgressCount += 1 }
            if item.facts.isAbandoned { abandonedSeriesCount += 1 }
            if item.facts.rating != nil { ratingsCount += 1 }

            includedMedia.append(ValidatedMediaEntry(
                metadata: sanitizedMeta,
                facts: item.facts,
                retention: item.retention,
                hasPersonalFacts: hasPersonal
            ))
        }

        var includedSeasons: [ValidatedSeasonEntry] = []
        includedSeasons.reserveCapacity(graph.seasons.count)
        for (i, season) in graph.seasons.enumerated() where includeMedia[seasonParentMediaIndex[i]] {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.seasons[\(i)]"
            if season.identity.reference.identifier.provider != .tmdb {
                nonTMDBBlockers.append(.unsupportedExternalProvider(
                    path: "\(basePath).externalRef",
                    provider: season.identity.reference.identifier.provider
                ))
            }
            try validateOptionalTextLimits(
                first: season.metadata.name,
                second: season.metadata.overview,
                path: basePath
            )
            let sanitizedSeasonPoster = try evaluateArtworkURL(
                season.metadata.posterURL,
                path: "\(basePath).posterUrl",
                stage: .exportValidation,
                normalizations: &normalizations
            )
            includedSeasons.append(ValidatedSeasonEntry(
                identity: canonicalSeasonIdentities[i],
                metadata: PortableStore.SeasonMetadata(
                    name: season.metadata.name,
                    overview: season.metadata.overview,
                    posterURL: sanitizedSeasonPoster,
                    airDate: season.metadata.airDate
                ),
                coverage: season.coverage
            ))
        }

        var includedEpisodes: [ValidatedEpisodeEntry] = []
        includedEpisodes.reserveCapacity(graph.episodes.count)
        var episodeProgressCount = 0
        for (i, episode) in graph.episodes.enumerated() where includeMedia[episodeParentMediaIndex[i]] {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let basePath = "$.data.episodes[\(i)]"
            if episode.identity.reference.identifier.provider != .tmdb {
                nonTMDBBlockers.append(.unsupportedExternalProvider(
                    path: "\(basePath).externalRef",
                    provider: episode.identity.reference.identifier.provider
                ))
            }
            guard episode.metadata.title.utf16Count <= BackupLimits.maxStringUTF16Units else {
                throw exportValidationError(.stringTooLong, path: "\(basePath).title", detail: "Episode title exceeds 8,192 UTF-16 units.")
            }
            try validateOptionalTextLimits(
                first: episode.metadata.overview,
                second: nil,
                path: basePath
            )
            let sanitizedStill = try evaluateArtworkURL(
                episode.metadata.stillURL,
                path: "\(basePath).stillUrl",
                stage: .exportValidation,
                normalizations: &normalizations
            )
            if episode.viewing != nil { episodeProgressCount += 1 }
            includedEpisodes.append(ValidatedEpisodeEntry(
                identity: episode.identity,
                metadata: PortableStore.EpisodeMetadata(
                    title: episode.metadata.title,
                    overview: episode.metadata.overview,
                    airDate: episode.metadata.airDate,
                    runtime: episode.metadata.runtime,
                    stillURL: sanitizedStill
                ),
                viewing: episode.viewing
            ))
        }

        // Release temporary export-validation indexes and input graph before sorting and measurement.
        mediaByQualifiedRef.removeAll(keepingCapacity: false)
        seasonByRef.removeAll(keepingCapacity: false)
        seasonParentMediaIndex.removeAll(keepingCapacity: false)
        seasonPositionsByMedia.removeAll(keepingCapacity: false)
        canonicalSeasonIdentities.removeAll(keepingCapacity: false)
        episodeByRef.removeAll(keepingCapacity: false)
        episodeParentMediaIndex.removeAll(keepingCapacity: false)
        episodePositionsBySeason.removeAll(keepingCapacity: false)
        includeMedia.removeAll(keepingCapacity: false)
        mediaHasWatchedEpisode.removeAll(keepingCapacity: false)
        _ = consume graph

        // Canonical deterministic ordering.
        sortCanonicalEntries(media: &includedMedia, seasons: &includedSeasons, episodes: &includedEpisodes)

        let counts = PortableStore.PortableRecordCounts(
            media: includedMedia.count,
            seasons: includedSeasons.count,
            episodes: includedEpisodes.count,
            library: libraryCount,
            movieProgress: movieProgressCount,
            seriesProgress: seriesProgressCount,
            abandonedSeries: abandonedSeriesCount,
            episodeProgress: episodeProgressCount,
            ratings: ratingsCount
        )

        return PreparedExportGraph(
            assessmentInstant: exportedAt,
            sourceVersion: .v3,
            exportedAt: exportedAt,
            media: includedMedia,
            seasons: includedSeasons,
            episodes: includedEpisodes,
            preferences: preferences,
            counts: counts,
            favoriteCount: favoriteCount,
            normalizations: normalizations,
            nonTMDBBlockers: nonTMDBBlockers
        )
    }

    // MARK: - Helpers

    private static func sortCanonicalEntries(
        media: inout [ValidatedMediaEntry],
        seasons: inout [ValidatedSeasonEntry],
        episodes: inout [ValidatedEpisodeEntry]
    ) {
        media.sort { $0.metadata.aliases.primary < $1.metadata.aliases.primary }
        seasons.sort { lhs, rhs in
            if lhs.identity.series != rhs.identity.series {
                return lhs.identity.series < rhs.identity.series
            }
            if lhs.identity.number != rhs.identity.number {
                return lhs.identity.number < rhs.identity.number
            }
            return lhs.identity.reference < rhs.identity.reference
        }
        episodes.sort { lhs, rhs in
            if lhs.identity.season != rhs.identity.season {
                return lhs.identity.season < rhs.identity.season
            }
            if lhs.identity.number != rhs.identity.number {
                return lhs.identity.number < rhs.identity.number
            }
            return lhs.identity.reference < rhs.identity.reference
        }
    }

    private static func hasAnyPersonalFact(_ facts: PortableStore.MediaFacts, hasWatchedEpisode: Bool) -> Bool {
        facts.membership != nil
            || facts.favorite != nil
            || facts.rating != nil
            || facts.movieViewing != nil
            || facts.seriesCompletion != nil
            || facts.isAbandoned
            || hasWatchedEpisode
    }

    private static func parseDeclaredTMDBIdentifier(
        _ ref: BackupWireRef,
        path: @autoclosure () -> String,
        stage: BackupFailureStage,
        normalizations: inout BackupNormalizationSummary
    ) throws -> ExternalIdentifier {
        guard ref.source == .tmdb else {
            throw BackupFailure(
                category: .validation,
                stage: stage,
                code: .unsupportedExternalProvider,
                path: path(),
                detail: "Only TMDB external references are supported."
            )
        }
        guard let spelling = ExternalIDSpelling(provider: .tmdb, literal: ref.externalId.string) else {
            throw BackupFailure(
                category: .validation,
                stage: stage,
                code: .invalidTMDBIdentifier,
                path: path(),
                detail: "TMDB externalId must be a positive ASCII decimal signed 64-bit integer."
            )
        }
        if spelling.literal != spelling.identifier.canonical {
            normalizations.tmdbLeadingZerosCount += 1
        }
        return spelling.identifier
    }

    /// Normalizes a foreign lookup reference. Blank IDs fail `.validation`; non-canonical nonblank IDs
    /// return `nil` so lookup reports `.missingReference` (matching Android `invalid-missing-reference.json`).
    private static func parseLookupTMDBIdentifier(
        _ ref: BackupWireRef,
        path: @autoclosure () -> String,
        stage: BackupFailureStage,
        normalizations: inout BackupNormalizationSummary
    ) throws -> ExternalIdentifier? {
        guard ref.source == .tmdb else {
            throw BackupFailure(
                category: .validation,
                stage: stage,
                code: .unsupportedExternalProvider,
                path: path(),
                detail: "Only TMDB external references are supported."
            )
        }
        guard ref.externalId.isPortableLabel else {
            throw BackupFailure(
                category: .validation,
                stage: stage,
                code: .invalidTMDBIdentifier,
                path: path(),
                detail: "Reference externalId must be nonblank."
            )
        }
        guard let spelling = ExternalIDSpelling(provider: .tmdb, literal: ref.externalId.string) else {
            return nil
        }
        if spelling.literal != spelling.identifier.canonical {
            normalizations.tmdbLeadingZerosCount += 1
        }
        return spelling.identifier
    }

    private static func evaluateArtworkURL(
        _ candidate: ExactText?,
        path: @autoclosure () -> String,
        stage: BackupFailureStage,
        normalizations: inout BackupNormalizationSummary
    ) throws -> ExactText? {
        switch TMDBArtworkPolicy.evaluate(candidate) {
        case .absent:
            return nil
        case .retained(let url):
            return url
        case .strippedUnsupported:
            normalizations.unsupportedArtworkStrippedCount += 1
            return nil
        case .oversized:
            throw BackupFailure(
                category: .validation,
                stage: stage,
                code: .urlTooLong,
                path: path(),
                detail: "Artwork URL exceeds maximum of \(BackupLimits.maxURLUTF16Units) UTF-16 code units."
            )
        }
    }

    private static func validateOptionalTextLimits(
        first: ExactText?,
        second: ExactText?,
        path: String
    ) throws {
        if let first, first.utf16Count > BackupLimits.maxStringUTF16Units {
            throw exportValidationError(.stringTooLong, path: path, detail: "Text exceeds 8,192 UTF-16 code units.")
        }
        if let second, second.utf16Count > BackupLimits.maxStringUTF16Units {
            throw exportValidationError(.stringTooLong, path: path, detail: "Text exceeds 8,192 UTF-16 code units.")
        }
    }

    private static func validationError(
        _ code: BackupDiagnosticCode,
        path: String,
        detail: String
    ) -> BackupFailure {
        BackupFailure(category: .validation, stage: .validation, code: code, path: path, detail: detail)
    }

    private static func exportValidationError(
        _ code: BackupDiagnosticCode,
        path: String,
        detail: String
    ) -> BackupFailure {
        BackupFailure(category: .validation, stage: .exportValidation, code: code, path: path, detail: detail)
    }
}
