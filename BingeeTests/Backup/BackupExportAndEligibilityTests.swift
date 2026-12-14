import Foundation
import Testing
@testable import Bingee

struct BackupExportAndEligibilityTests {
    // MARK: - D-02 Option A Import-Only Diagnostics & Retention (Sections 11 & 12)

    @Test func metadataOnlyPositiveSeriesRuntimeAndCombinedRetentionBlockLosslessExport() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // Title 10: metadata-only movie (zero personal facts).
        // Title 20: series with positive runtime AND zero personal facts (both blockers!).
        // Title 30: series with positive runtime AND a favorite (only positiveSeriesRuntime blocker).
        // Title 40: out-of-library series with ONLY an episodeProgress row -> ELIGIBLE (NOT metadata-only!).
        let json = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 2,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {"primaryRef":{"source":"TMDB","externalId":"10"},"externalRefs":[{"source":"TMDB","externalId":"10"}],"mediaType":"MOVIE","title":"Meta Only Movie","genres":[]},
              {"primaryRef":{"source":"TMDB","externalId":"20"},"externalRefs":[{"source":"TMDB","externalId":"20"}],"mediaType":"SERIES","title":"Meta Only + Runtime Series","runtimeMinutes":52,"genres":[]},
              {"primaryRef":{"source":"TMDB","externalId":"30"},"externalRefs":[{"source":"TMDB","externalId":"30"}],"mediaType":"SERIES","title":"Fav + Runtime Series","isFavorite":true,"runtimeMinutes":44,"genres":[]},
              {"primaryRef":{"source":"TMDB","externalId":"40"},"externalRefs":[{"source":"TMDB","externalId":"40"}],"mediaType":"SERIES","title":"Out-of-library Ep Progress Series","genres":[]}
            ],
            "seasons": [
              {"mediaRef":{"source":"TMDB","externalId":"20"},"externalRef":{"source":"TMDB","externalId":"200"},"seasonNumber":1,"episodeCount":1},
              {"mediaRef":{"source":"TMDB","externalId":"40"},"externalRef":{"source":"TMDB","externalId":"400"},"seasonNumber":1,"episodeCount":2}
            ],
            "episodes": [
              {"seasonRef":{"source":"TMDB","externalId":"200"},"externalRef":{"source":"TMDB","externalId":"2001"},"episodeNumber":1,"title":"Unwatched"},
              {"seasonRef":{"source":"TMDB","externalId":"400"},"externalRef":{"source":"TMDB","externalId":"4001"},"episodeNumber":1,"title":"Watched Ep"},
              {"seasonRef":{"source":"TMDB","externalId":"400"},"externalRef":{"source":"TMDB","externalId":"4002"},"episodeNumber":2,"title":"Unwatched Sibling"}
            ],
            "library": [],
            "movieProgress": [],
            "seriesProgress": [],
            "abandonedSeries": [],
            "episodeProgress": [
              {"episodeRef":{"source":"TMDB","externalId":"4001"},"watchedAt":"2026-06-01T12:00:00Z"}
            ],
            "ratings": [],
            "preferences": {"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}
          }
        }
        """

        // Import MUST succeed (import-only != malformed/invalid).
        let snapshot = try BackupCodec.importBackup(data: Data(json.utf8), context: context)
        #expect(snapshot.sourceVersion == .v2)
        #expect(snapshot.exportEligibility.isImportOnly)
        #expect(!snapshot.exportEligibility.isExportable)
        #expect(snapshot.preview.requiresImportOnlyConfirmation)

        // Verify per-entity retention matches M1.2 PortableStore.ImportRetention model.
        let m10 = try #require(snapshot.media.first { $0.metadata.aliases.primary.identifier.canonical == ExactText("10") })
        let m20 = try #require(snapshot.media.first { $0.metadata.aliases.primary.identifier.canonical == ExactText("20") })
        let m30 = try #require(snapshot.media.first { $0.metadata.aliases.primary.identifier.canonical == ExactText("30") })
        let m40 = try #require(snapshot.media.first { $0.metadata.aliases.primary.identifier.canonical == ExactText("40") })

        #expect(!m10.hasPersonalFacts)
        #expect(m10.retention == PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly]))

        #expect(!m20.hasPersonalFacts)
        #expect(m20.metadata.runtime?.value == 52)
        #expect(m20.retention == PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly, .positiveSeriesRuntime]))

        #expect(m30.hasPersonalFacts)
        #expect(m30.metadata.runtime?.value == 44)
        #expect(m30.retention == PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.positiveSeriesRuntime]))

        #expect(m40.hasPersonalFacts)
        #expect(m40.retention == nil)

        // Verify typed blocking reasons include BOTH metadataOnlyMedia (10, 20) and positiveSeriesRuntime (20, 30).
        let reasons = snapshot.exportEligibility.blockingReasons
        #expect(reasons.contains {
            if case .metadataOnlyMedia(let entries) = $0 {
                return entries.map { $0.reference.identifier.canonical.string } == ["10", "20"]
            }
            return false
        })
        #expect(reasons.contains {
            if case .positiveSeriesRuntime(let entries) = $0 {
                return entries.map { $0.reference.identifier.canonical.string } == ["20", "30"]
                    && entries.map(\.runtime.value) == [52, 44]
            }
            return false
        })

        // Canonical v3 export MUST be blocked rather than silently truncating or stripping facts.
        do {
            _ = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: snapshot.exportedAt)
            Issue.record("Expected BackupExportError.blocked for import-only snapshot")
        } catch BackupExportError.blocked(let eligibility) {
            #expect(eligibility.isImportOnly)
            #expect(eligibility.blockingReasons.count == 2)
        }
    }

    @Test func exportGraphExcludesDisposableCacheWhileProtectingRetainedMetadataOnly() throws {
        let exportedAt = try #require(PortableInstant(iso8601: "2026-06-02T00:00:00Z"))
        let prefs = PortablePreferences(
            notificationLeadDays: .one,
            notifyMovieReleases: true,
            notifySeasonPremieres: true,
            notifyEpisodeAirings: true
        )

        let eligibleRef = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: "10")!)
        let disposableRef = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "20")!)
        let protectedRef = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "30")!)

        let eligibleAliases = try #require(MediaAliases([eligibleRef]))
        let disposableAliases = try #require(MediaAliases([disposableRef]))
        let protectedAliases = try #require(MediaAliases([protectedRef]))
        let eligibleMeta = try #require(MediaItem.PortableMetadata(aliases: eligibleAliases, title: ExactText("Eligible Out-of-Library")))
        let disposableMeta = try #require(MediaItem.PortableMetadata(aliases: disposableAliases, title: ExactText("Disposable Cache")))
        let protectedMeta = try #require(MediaItem.PortableMetadata(aliases: protectedAliases, title: ExactText("Protected Imported Meta-Only")))

        let seasonRef = SeasonReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "100")!)
        let ep1Ref = EpisodeReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "1001")!)
        let ep2Ref = EpisodeReference(identifier: ExternalIdentifier(provider: .tmdb, literal: "1002")!)

        let seasonOne = try #require(SeasonNumber(1))
        let seasonIdentity = try #require(SeasonIdentity(reference: seasonRef, series: eligibleRef, number: seasonOne))
        let seasonCoverage = try #require(SeasonCoverage(declaredEpisodeCount: 2))
        let epOne = try #require(EpisodeNumber(1))
        let epTwo = try #require(EpisodeNumber(2))

        // Graph 1: eligible out-of-library series (only episodeProgress on ep1, unwatched ep2 included!) + ordinary disposable cache movie.
        let exportableGraph = PortableBackupGraph(
            media: [
                .init(metadata: eligibleMeta, facts: .init(), retention: nil),
                .init(metadata: disposableMeta, facts: .init(), retention: nil)
            ],
            seasons: [
                .init(identity: seasonIdentity, coverage: seasonCoverage)
            ],
            episodes: [
                .init(identity: EpisodeIdentity(reference: ep1Ref, season: seasonRef, number: epOne), metadata: .init(title: ExactText("Ep 1")), viewing: EpisodeViewing(watchedAt: exportedAt)),
                .init(identity: EpisodeIdentity(reference: ep2Ref, season: seasonRef, number: epTwo), metadata: .init(title: ExactText("Ep 2")), viewing: nil)
            ],
            preferences: prefs
        )

        let bytes = try BackupCodec.exportCanonicalV3(exportableGraph, exportedAt: exportedAt)
        let reimported = try BackupCodec.importBackup(data: bytes, context: BackupTestJSON.defaultRestoreContext())
        #expect(reimported.media.count == 1)
        #expect(reimported.media[0].metadata.aliases.primary == eligibleRef)
        #expect(reimported.seasons.count == 1)
        #expect(reimported.episodes.count == 2) // Both watched and unwatched episodes preserved!

        // Graph 2: adding protected imported metadata-only movie MUST block export (never confused with disposable cache!).
        let blockedGraph = PortableBackupGraph(
            media: [
                .init(metadata: eligibleMeta, facts: .init(), retention: nil),
                .init(metadata: disposableMeta, facts: .init(), retention: nil),
                .init(metadata: protectedMeta, facts: .init(), retention: PortableStore.ImportRetention(sourceVersion: .v1, reasons: [.metadataOnly]))
            ],
            seasons: exportableGraph.seasons,
            episodes: exportableGraph.episodes,
            preferences: prefs
        )
        do {
            _ = try BackupCodec.exportCanonicalV3(blockedGraph, exportedAt: exportedAt)
            Issue.record("Expected blocked export for protected imported metadata-only media")
        } catch BackupExportError.blocked(let eligibility) {
            #expect(eligibility.blockingReasons == [.metadataOnlyMedia([.init(reference: protectedRef, sourceVersion: .v1)])])
        }
    }

    // MARK: - Canonical V3 Writer Ordering, Byte Ceiling & Stability (Section 13)

    @Test func canonicalOrderingUsesLexicographicIDsAndPreservesGenreOrderAndAliases() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // Deliberately unsorted aliases ("2", "10", "1"), unsorted media, unsorted seasons, unsorted episodes, unsorted episodeProgress, ordered genres.
        let unsortedJSON = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "2"},
                "externalRefs": [{"source": "TMDB", "externalId": "2"}, {"source": "TMDB", "externalId": "10"}, {"source": "TMDB", "externalId": "001"}],
                "mediaType": "SERIES",
                "title": "Series",
                "genres": [
                  {"name": "Zeta", "source": null, "genreId": null},
                  {"name": "Alpha", "source": "TMDB", "genreId": 9223372036854775807}
                ]
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "2"},
                "externalRefs": [{"source": "TMDB", "externalId": "2"}],
                "mediaType": "MOVIE",
                "title": "Movie Two",
                "genres": []
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "10"},
                "externalRefs": [{"source": "TMDB", "externalId": "10"}],
                "mediaType": "MOVIE",
                "title": "Movie Ten",
                "genres": []
              }
            ],
            "seasons": [
              {"mediaRef":{"source":"TMDB","externalId":"2"},"externalRef":{"source":"TMDB","externalId":"9"},"seasonNumber":2,"episodeCount":1,"isKnownEmpty":false},
              {"mediaRef":{"source":"TMDB","externalId":"10"},"externalRef":{"source":"TMDB","externalId":"100"},"seasonNumber":0,"episodeCount":2,"isKnownEmpty":false}
            ],
            "episodes": [
              {"seasonRef":{"source":"TMDB","externalId":"9"},"externalRef":{"source":"TMDB","externalId":"90"},"episodeNumber":1,"title":"S2E1"},
              {"seasonRef":{"source":"TMDB","externalId":"100"},"externalRef":{"source":"TMDB","externalId":"2"},"episodeNumber":2,"title":"S0E2"},
              {"seasonRef":{"source":"TMDB","externalId":"100"},"externalRef":{"source":"TMDB","externalId":"10"},"episodeNumber":1,"title":"S0E1"}
            ],
            "library": [
              {"mediaRef":{"source":"TMDB","externalId":"2"},"mediaType":"MOVIE","addedAt":"2026-06-01T00:00:00Z"},
              {"mediaRef":{"source":"TMDB","externalId":"10"},"mediaType":"MOVIE","addedAt":"2026-06-01T00:00:00Z"}
            ],
            "movieProgress": [],
            "seriesProgress": [],
            "abandonedSeries": [],
            "episodeProgress": [
              {"episodeRef":{"source":"TMDB","externalId":"90"},"watchedAt":"2026-06-01T00:00:00Z"},
              {"episodeRef":{"source":"TMDB","externalId":"2"},"watchedAt":"2026-06-01T00:00:00Z"},
              {"episodeRef":{"source":"TMDB","externalId":"10"},"watchedAt":"2026-06-01T00:00:00Z"}
            ],
            "ratings": [
              {"mediaRef":{"source":"TMDB","externalId":"2"},"mediaType":"MOVIE","rating":6,"ratedAt":"2026-06-01T00:00:00Z","updatedAt":"2026-06-01T00:00:00Z"},
              {"mediaRef":{"source":"TMDB","externalId":"10"},"mediaType":"MOVIE","rating":8,"ratedAt":"2026-06-01T00:00:00Z","updatedAt":"2026-06-01T00:00:00Z"}
            ],
            "preferences": {
              "notificationLeadDays": 0, "notifyMovieReleases": false, "notifySeasonPremieres": false, "notifyEpisodeAirings": false,
              "theme": "LIGHT", "language": "ENGLISH", "hideEpisodeSpoilers": false,
              "profileDisplayModes": {"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}
            }
          }
        }
        """

        let snap1 = try BackupCodec.importBackup(data: Data(unsortedJSON.utf8), context: context)
        let encoded1 = try BackupCodec.exportCanonicalV3(snap1, exportedAt: snap1.exportedAt)
        let text1 = String(decoding: encoded1, as: UTF8.self)

        // Verify lexicographic media order: Series primary="1" < Movie "10" < Movie "2"!
        let idxSeries1 = try #require(text1.range(of: "\"externalId\":\"1\"")?.lowerBound)
        let idxMovie10 = try #require(text1.range(of: "\"title\":\"Movie Ten\"")?.lowerBound)
        let idxMovie2 = try #require(text1.range(of: "\"title\":\"Movie Two\"")?.lowerBound)
        #expect(idxSeries1 < idxMovie10)
        #expect(idxMovie10 < idxMovie2)

        // Verify aliases on Series are sorted lexicographically: "1", "10", "2" (NOT "1", "2", "10").
        #expect(text1.contains("\"primaryRef\":{\"source\":\"TMDB\",\"externalId\":\"1\"},\"externalRefs\":[{\"source\":\"TMDB\",\"externalId\":\"1\"},{\"source\":\"TMDB\",\"externalId\":\"10\"},{\"source\":\"TMDB\",\"externalId\":\"2\"}]"))

        // Verify genre order preserved verbatim: "Zeta" before "Alpha", and exact Int64.max without floating point.
        #expect(text1.contains("\"genres\":[{\"name\":\"Zeta\",\"source\":null,\"genreId\":null},{\"name\":\"Alpha\",\"source\":\"TMDB\",\"genreId\":9223372036854775807}]"))

        // Verify episodes sorted by parent seasonRef lexicographically ("100" < "9") then episodeNumber (1 < 2).
        let ep100_1 = try #require(text1.range(of: "\"title\":\"S0E1\"")?.lowerBound)
        let ep100_2 = try #require(text1.range(of: "\"title\":\"S0E2\"")?.lowerBound)
        let ep9_1 = try #require(text1.range(of: "\"title\":\"S2E1\"")?.lowerBound)
        #expect(ep100_1 < ep100_2)
        #expect(ep100_2 < ep9_1)

        // Verify episodeProgress sorted lexicographically by episodeRef: "10" < "2" < "90"!
        let progSection = try #require(text1.range(of: "\"episodeProgress\":["))
        let tail = text1[progSection.upperBound...]
        let p10 = try #require(tail.range(of: "\"externalId\":\"10\"")?.lowerBound)
        let p2 = try #require(tail.range(of: "\"externalId\":\"2\"")?.lowerBound)
        let p90 = try #require(tail.range(of: "\"externalId\":\"90\"")?.lowerBound)
        #expect(p10 < p2)
        #expect(p2 < p90)

        // Repeated decode -> validate -> encode cycles produce byte-identical output and zero semantic drift.
        let snap2 = try BackupCodec.importBackup(data: encoded1, context: context)
        let encoded2 = try BackupCodec.exportCanonicalV3(snap2, exportedAt: snap2.exportedAt)
        let snap3 = try BackupCodec.importBackup(data: encoded2, context: context)
        let encoded3 = try BackupCodec.exportCanonicalV3(snap3, exportedAt: snap3.exportedAt)

        #expect(encoded1 == encoded2)
        #expect(encoded2 == encoded3)
        #expect(snap2 == snap3)
        #expect(!snap2.normalizations.hasAnyNormalization)
    }

    @Test func canonicalWriterEnforcesExactEncodedByteCeilingWithoutPartialOutput() throws {
        let context = BackupTestJSON.defaultRestoreContext()
        let minimal = try BackupCodec.importBackup(data: BackupTestJSON.minimalV3(), context: context)
        let exactBytes = try BackupCodec.exportCanonicalV3(minimal, exportedAt: minimal.exportedAt)
        let exactCount = exactBytes.count

        // Exact limit succeeds.
        let atCeiling = try BackupCodec.exportCanonicalV3(minimal, exportedAt: minimal.exportedAt, maxEncodedBytes: exactCount)
        #expect(atCeiling == exactBytes)

        // 1 byte below exact encoded length MUST block export cleanly.
        do {
            _ = try BackupCodec.exportCanonicalV3(minimal, exportedAt: minimal.exportedAt, maxEncodedBytes: exactCount - 1)
            Issue.record("Expected encodedBytesExceedLimit when output exceeds maxEncodedBytes by 1 byte")
        } catch BackupExportError.blocked(let eligibility) {
            #expect(eligibility.blockingReasons.contains {
                if case .encodedBytesExceedLimit(let limit, let observed) = $0 {
                    return limit == exactCount - 1 && observed >= exactCount
                }
                return false
            })
        }

        // Real 52,428,800-byte (50 MiB) writer ceiling: 7,500 eligible movies with 7,500-char overviews (~56 MiB),
        // well below the 50,000 media record cap, MUST be blocked at the real 50 MiB encoded byte ceiling.
        let exportedAt = try #require(PortableInstant(iso8601: "2026-06-02T00:00:00Z"))
        let bigOverview = ExactText(String(repeating: "x", count: 7_500))
        let favorite = Favorite(addedAt: exportedAt)
        var hugeMedia: [PortableBackupGraph.MediaInput] = []
        hugeMedia.reserveCapacity(7_500)
        for i in 1...7_500 {
            let ref = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: String(i))!)
            let aliases = try #require(MediaAliases([ref]))
            let meta = try #require(MediaItem.PortableMetadata(
                aliases: aliases,
                title: ExactText("M"),
                overview: bigOverview
            ))
            hugeMedia.append(.init(metadata: meta, facts: .init(favorite: favorite)))
        }
        let hugeGraph = PortableBackupGraph(
            media: hugeMedia,
            preferences: PortablePreferences(
                notificationLeadDays: .one, notifyMovieReleases: true,
                notifySeasonPremieres: true, notifyEpisodeAirings: true
            )
        )
        let validatedHuge = try BackupCodec.validateForExport(hugeGraph, exportedAt: exportedAt)
        #expect(validatedHuge.exportEligibility.isImportOnly)
        #expect(validatedHuge.exportEligibility.blockingReasons.contains {
            if case .encodedBytesExceedLimit(let limit, let observed) = $0 {
                return limit == BackupLimits.maxEncodedBytes && observed > BackupLimits.maxEncodedBytes
            }
            return false
        })
        do {
            _ = try BackupCodec.exportCanonicalV3(validatedHuge, exportedAt: exportedAt)
            Issue.record("Expected real 50 MiB ceiling block")
        } catch BackupExportError.blocked(let eligibility) {
            #expect(eligibility.blockingReasons.contains {
                if case .encodedBytesExceedLimit(let limit, _) = $0 {
                    return limit == BackupLimits.maxEncodedBytes
                }
                return false
            })
        }
    }

    @Test func writerRejectsUnapprovedNonTMDBProviderLoss() throws {
        let exportedAt = try #require(PortableInstant(iso8601: "2026-06-02T00:00:00Z"))
        let imdbRef = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .imdb, literal: "tt0133093")!)
        let imdbAliases = try #require(MediaAliases([imdbRef]))
        let meta = try #require(MediaItem.PortableMetadata(aliases: imdbAliases, title: ExactText("Non-TMDB")))
        let graph = PortableBackupGraph(
            media: [.init(metadata: meta, facts: .init(favorite: Favorite(addedAt: exportedAt)))],
            preferences: PortablePreferences(
                notificationLeadDays: .one, notifyMovieReleases: true,
                notifySeasonPremieres: true, notifyEpisodeAirings: true
            )
        )
        do {
            _ = try BackupCodec.exportCanonicalV3(graph, exportedAt: exportedAt)
            Issue.record("Expected blocked export for non-TMDB provider")
        } catch BackupExportError.blocked(let eligibility) {
            #expect(eligibility.blockingReasons.contains {
                if case .unsupportedExternalProvider(_, let provider) = $0 {
                    return provider == .imdb
                }
                return false
            })
        }
    }

    @Test func excludedDisposableCacheDoesNotBlockOrFailExport() throws {
        let exportedAt = try #require(PortableInstant(iso8601: "2026-06-02T00:00:00Z"))
        let trackedRef = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "10")!)
        let trackedAliases = try #require(MediaAliases([trackedRef]))
        let trackedMeta = try #require(MediaItem.PortableMetadata(
            aliases: trackedAliases,
            title: ExactText("Tracked")
        ))
        let disposableSeriesRef = MediaReference(kind: .tvSeries, identifier: ExternalIdentifier(provider: .imdb, literal: "tt0944947")!)
        let disposableSeriesAliases = try #require(MediaAliases([disposableSeriesRef]))
        let disposableSeriesMeta = try #require(MediaItem.PortableMetadata(
            aliases: disposableSeriesAliases,
            title: ExactText("Disposable Non-TMDB"),
            posterURL: ExactText("https://example.com/non-tmdb.jpg")
        ))
        let disposableSeasonRef = SeasonReference(identifier: ExternalIdentifier(provider: .imdb, literal: "s1")!)
        let disposableSeasonNumber = try #require(SeasonNumber(1))
        let disposableSeason = PortableBackupGraph.SeasonInput(
            identity: try #require(SeasonIdentity(
                reference: disposableSeasonRef,
                series: disposableSeriesRef,
                number: disposableSeasonNumber
            )),
            coverage: try #require(SeasonCoverage(declaredEpisodeCount: 1))
        )
        let disposableEpisode = PortableBackupGraph.EpisodeInput(
            identity: EpisodeIdentity(
                reference: EpisodeReference(identifier: ExternalIdentifier(provider: .imdb, literal: "e1")!),
                season: disposableSeasonRef,
                number: try #require(EpisodeNumber(1))
            ),
            metadata: PortableStore.EpisodeMetadata(
                title: ExactText("Cached"),
                stillURL: ExactText("https://example.com/" + String(repeating: "x", count: 3_000))
            )
        )
        let graph = PortableBackupGraph(
            media: [
                .init(metadata: trackedMeta, facts: .init(favorite: Favorite(addedAt: exportedAt))),
                .init(metadata: disposableSeriesMeta)
            ],
            seasons: [disposableSeason],
            episodes: [disposableEpisode],
            preferences: PortablePreferences(
                notificationLeadDays: .one, notifyMovieReleases: true,
                notifySeasonPremieres: true, notifyEpisodeAirings: true
            )
        )

        let validated = try BackupCodec.validateForExport(graph, exportedAt: exportedAt)
        #expect(validated.exportEligibility.isExportable)
        #expect(validated.counts.media == 1 && validated.counts.seasons == 0 && validated.counts.episodes == 0)
        #expect(!validated.normalizations.hasAnyNormalization)
        let encoded = try BackupCodec.exportCanonicalV3(graph, exportedAt: exportedAt)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("Disposable Non-TMDB"))
    }
}
