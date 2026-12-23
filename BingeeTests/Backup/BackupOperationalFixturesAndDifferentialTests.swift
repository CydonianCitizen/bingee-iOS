import CryptoKit
import Darwin
import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupOperationalFixturesAndDifferentialTests {
    private static let fixtureRestoreInstant = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!
    private static let fixtureRestoreLocalDate = CivilDate(iso8601: "2026-06-02")!
    private static let referenceClock = PortableInstant(iso8601: "2026-06-02T00:00:00Z")!

    // MARK: - Section 15: Genuine Android Reference Restore & Operational GRDB Export (Local CONF-A Evidence)

    @Test func genuineAndroidReferenceMinimalAndFullRestoreOverSentinelsAndReexportViaGRDB() async throws {
        let repoRoot = try Self.repositoryRoot()
        let refDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/reference", isDirectory: true)
        let auditDir = ProcessInfo.processInfo.environment["BINGEE_OPERATIONAL_AUDIT_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let auditDir {
            try FileManager.default.createDirectory(at: auditDir, withIntermediateDirectories: true)
        }

        // 1. Minimal Android reference export
        try await withDatabaseLocation { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

            let minimalURL = refDir.appendingPathComponent("android-reference-minimal-v3.json")
            let minimalInputBytes = try Data(contentsOf: minimalURL)

            let restoreService = BackupRestoreService(
                database: db,
                clock: { Self.fixtureRestoreInstant },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let exportService = BackupExportService(
                database: db,
                clock: { Self.referenceClock }
            )

            let plan = try await restoreService.prepareImport(from: minimalURL)
            #expect(!plan.requiresImportOnlyConfirmation)
            let outcome = try await restoreService.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)

            // Independent direct SQL assertions on minimal restore.
            try await db.read { sqlDB in
                let counts = try PortableStore.recordCounts(sqlDB)
                let releaseCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM release_events")
                let cacheCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM season_cache_state")
                let shellCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM foundation_media_items")
                let prefs = try PortableStore.preferences(sqlDB)
                let fkIssues = try Row.fetchAll(sqlDB, sql: "PRAGMA foreign_key_check")
                #expect(counts == PortableStore.PortableRecordCounts(
                    media: 0, seasons: 0, episodes: 0, library: 0, movieProgress: 0,
                    seriesProgress: 0, abandonedSeries: 0, episodeProgress: 0, ratings: 0
                ))
                #expect(releaseCount == 0)
                #expect(cacheCount == 0)
                #expect(shellCount == 0)
                #expect(prefs.theme == .dark)
                #expect(prefs.language == .italian)
                #expect(prefs.hideEpisodeSpoilers)
                #expect(prefs.notificationLeadDays == .three)
                #expect(!prefs.notifyMovieReleases && prefs.notifySeasonPremieres && prefs.notifyEpisodeAirings)
                #expect(fkIssues.isEmpty)
            }

            let exported = try await exportService.exportCanonicalV3()
            #expect(exported.data == minimalInputBytes)
            if let auditDir {
                try exported.data.write(to: auditDir.appendingPathComponent("operational-minimal-v3.json"))
            }
        }

        // 2. Full Android reference export (including repeated replacement idempotency)
        try await withDatabaseLocation { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

            let fullURL = refDir.appendingPathComponent("android-reference-full-v3.json")
            let fullInputBytes = try Data(contentsOf: fullURL)

            let restoreService = BackupRestoreService(
                database: db,
                clock: { Self.fixtureRestoreInstant },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let exportService = BackupExportService(
                database: db,
                clock: { Self.referenceClock }
            )

            var firstMovieLocalID: Int64 = 0
            for cycle in 1...2 {
                let plan = try await restoreService.prepareImport(from: fullURL)
                #expect(!plan.requiresImportOnlyConfirmation)
                let outcome = try await restoreService.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)

                // Independent direct GRDB SQL queries verifying every committed fact.
                let previousMovieLocalID = firstMovieLocalID
                let observedMovieLocalID = try await db.read { sqlDB -> Int64 in
                    let counts = try PortableStore.recordCounts(sqlDB)
                    #expect(counts == PortableStore.PortableRecordCounts(
                        media: 4, seasons: 5, episodes: 6, library: 2, movieProgress: 1,
                        seriesProgress: 1, abandonedSeries: 1, episodeProgress: 4, ratings: 2
                    ))

                    // Overlapping TMDB ID 1399 across MOVIE and SERIES coexist with distinct local IDs.
                    let resolvedMovie = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    let resolvedSeries = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.tvSeries, 1399))
                    let movieID = try #require(resolvedMovie)
                    let seriesID = try #require(resolvedSeries)
                    #expect(movieID != seriesID)
                    if cycle > 1 {
                        // Local IDs regenerate monotonically across repeat replacement (never colliding with stale IDs).
                        #expect(movieID.value > previousMovieLocalID)
                    }

                    // Unicode + movie runtime + ordered genres + out-of-library facts.
                    let loadedMovie = try PortableStore.media(sqlDB, id: movieID)
                    let movie = try #require(loadedMovie)
                    #expect(movie.title == ExactText("Luce 東京 🎬"))
                    #expect(movie.runtime?.value == 97)
                    #expect(movie.genres.map(\.name.string) == ["Dramma", "Etichetta legacy"])
                    #expect(movie.genres[0].identity == GenreIdentity(provider: .tmdb, id: 18))
                    #expect(movie.genres[1].identity == nil)

                    let loadedMovieFacts = try PortableStore.mediaFacts(sqlDB, id: movieID)
                    let movieFacts = try #require(loadedMovieFacts)
                    #expect(movieFacts.membership == nil) // outside library
                    #expect(movieFacts.favorite?.addedAt?.iso8601 == "2026-06-01T12:00:00.125001009Z")
                    #expect(movieFacts.rating?.value == 9)
                    #expect(movieFacts.movieViewing?.watchedDate == CivilDate(iso8601: "2026-05-31"))
                    #expect(movieFacts.movieViewing?.watchedAt.nanoseconds == 125_001_009)

                    // Partial season (11), known-empty season (12), special episode (100), dated future episode (311).
                    let loadedS11 = try PortableStore.season(sqlDB, reference: SeasonReference(identifier: try testIdentifier("11")))
                    let loadedS12 = try PortableStore.season(sqlDB, reference: SeasonReference(identifier: try testIdentifier("12")))
                    let loadedS31 = try PortableStore.season(sqlDB, reference: SeasonReference(identifier: try testIdentifier("31")))
                    let s11 = try #require(loadedS11)
                    let s12 = try #require(loadedS12)
                    let s31 = try #require(loadedS31)
                    let s11Cov = try PortableStore.coverage(sqlDB, season: s11.id)?.state
                    let s12Cov = try PortableStore.coverage(sqlDB, season: s12.id)?.state
                    let s31Cov = try PortableStore.coverage(sqlDB, season: s31.id)?.state
                    #expect(s11Cov == .complete)
                    #expect(s12Cov == .knownEmpty)
                    #expect(s31Cov == .partial)

                    // Derived release events: movie 1399 (2026-06-01) + episode 311 (2026-06-03).
                    let events = try PortableStore.releaseEvents(sqlDB)
                    #expect(events.count == 2)
                    #expect(events.contains {
                        if case .movieRelease(let m) = $0.target { return m == movieID && $0.eventDate == CivilDate(iso8601: "2026-06-01") }
                        return false
                    })
                    let loadedEp311 = try PortableStore.episode(sqlDB, reference: EpisodeReference(identifier: try testIdentifier("311")))
                    let ep311 = try #require(loadedEp311)
                    #expect(events.contains {
                        if case .episodeAiring(_, let s, let e) = $0.target {
                            return s == s31.id && e == ep311.id && $0.eventDate == CivilDate(iso8601: "2026-06-03")
                        }
                        return false
                    })

                    // Freshness and technical tables strictly empty.
                    let cacheCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM season_cache_state")
                    let shellCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM foundation_media_items")
                    let retainedCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM retained_media")
                    let fkIssues = try Row.fetchAll(sqlDB, sql: "PRAGMA foreign_key_check")
                    #expect(cacheCount == 0)
                    #expect(shellCount == 0)
                    #expect(retainedCount == 0)
                    #expect(fkIssues.isEmpty)
                    return movieID.value
                }
                if cycle == 1 {
                    firstMovieLocalID = observedMovieLocalID
                }

                // Re-export through genuine GRDB-backed BackupExportService -> byte-identical to Android reference export!
                let exported = try await exportService.exportCanonicalV3()
                #expect(exported.data == fullInputBytes)
                if cycle == 1, let auditDir {
                    try exported.data.write(to: auditDir.appendingPathComponent("operational-full-v3.json"))
                }
            }
        }
    }

    // MARK: - Section 15: Legacy, Noncanonical, Unicode/Int64/Dates, Malformed & Large Legacy Operational Flows

    @Test func operationalRestoreAndExportHandlesLegacyNoncanonicalUnicodePrecisionAndMalformedZeroMutation() async throws {
        let repoRoot = try Self.repositoryRoot()
        let fixturesDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/fixtures", isDirectory: true)
        let auditDir = ProcessInfo.processInfo.environment["BINGEE_OPERATIONAL_AUDIT_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let auditDir {
            try FileManager.default.createDirectory(at: auditDir, withIntermediateDirectories: true)
        }

        // 1. Legacy v1 (`valid-full.json`), legacy v2 (`valid-v2-parity.json`) restore -> live GRDB v3 export.
        for fixtureName in ["valid-minimal.json", "valid-full.json", "valid-v2-parity.json"] {
            let db = try AppDatabase.makeDatabase(inMemory: true)
            let restore = BackupRestoreService(
                database: db,
                clock: { Self.fixtureRestoreInstant },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let export = BackupExportService(database: db, clock: { Self.referenceClock })

            let fileURL = fixturesDir.appendingPathComponent(fixtureName)
            let plan = try await restore.prepareImport(from: fileURL)
            #expect(plan.preview.normalizations.legacyPreferencesDefaulted)
            let outcome = try await restore.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)
            let exported = try await export.exportCanonicalV3()
            #expect(exported.preferences.theme == .systemDefault)
            #expect(exported.preferences.language == .english)
            #expect(!exported.preferences.hideEpisodeSpoilers)
            let legacySnapshot = try plan.snapshot
            let expectedCanonical = try BackupCodec.exportCanonicalV3(plan.snapshot, exportedAt: Self.referenceClock)
            #expect(exported.data == expectedCanonical)
            let reimported = try BackupCodec.importBackup(
                data: exported.data,
                context: RestoreValidationContext(
                    restoreInstant: Self.fixtureRestoreInstant,
                    restoreLocalDate: Self.fixtureRestoreLocalDate
                )
            )
            #expect(reimported.media == legacySnapshot.media)
            #expect(reimported.seasons == legacySnapshot.seasons)
            #expect(reimported.episodes == legacySnapshot.episodes)
            #expect(reimported.preferences == legacySnapshot.preferences)
            #expect(!reimported.normalizations.hasAnyNormalization)
            if let auditDir {
                try exported.data.write(to: auditDir.appendingPathComponent("operational-\(fixtureName)"))
            }
        }

        // 2. Noncanonical normalizations + Unicode scalar preservation (NFC vs NFD, emoji, NUL) + Int64.max + pre-epoch instants & extended dates.
        let noncanonicalJSON = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00+00:00",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "009223372036854775807"},
                "externalRefs": [
                  {"source": "TMDB", "externalId": "009223372036854775807"},
                  {"source": "TMDB", "externalId": "007"}
                ],
                "mediaType": "MOVIE",
                "title": "e\u{0301} vs é 🎬\\u0000",
                "posterUrl": "https://not-tmdb.invalid/img.jpg",
                "releaseDate": "-10000-01-01",
                "isFavorite": true,
                "favoriteAddedAt": "1969-12-31T23:59:59.999999999Z",
                "runtimeMinutes": 9e1,
                "genres": [
                  {"name": "MaxID", "source": "TMDB", "genreId": 9223372036854775807},
                  {"name": "LegacyOmitted"}
                ]
              }
            ],
            "seasons": [], "episodes": [],
            "library": [],
            "movieProgress": [
              {"mediaRef": {"source": "TMDB", "externalId": "0007"}, "watchedAt": "-1000000000-01-01T00:00:00Z", "watchedDate": "0000-02-29"}
            ],
            "seriesProgress": [], "abandonedSeries": [], "episodeProgress": [],
            "ratings": [
              {"mediaRef": {"source": "TMDB", "externalId": "7"}, "mediaType": "MOVIE", "rating": 9.0, "ratedAt": "2026-06-01T12:00:00Z", "updatedAt": "+1000000000-12-31T23:59:59.999999999Z"}
            ],
            "preferences": {
              "notificationLeadDays": 1, "notifyMovieReleases": true,
              "notifySeasonPremieres": true, "notifyEpisodeAirings": true,
              "theme": "SYSTEM_DEFAULT", "language": "ENGLISH", "hideEpisodeSpoilers": false,
              "profileDisplayModes": {
                "watchedMovies": "LIST", "watchedTvSeries": "LIST",
                "watchLaterMovies": "LIST", "watchLaterTvSeries": "LIST",
                "favoritesMovies": "LIST", "favoritesTvSeries": "LIST"
              }
            }
          }
        }
        """
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let restore = BackupRestoreService(
            database: db,
            clock: { Self.fixtureRestoreInstant },
            timeZone: { TimeZone(secondsFromGMT: 0)! }
        )
        let export = BackupExportService(database: db, clock: { Self.referenceClock })

        let normPlan = try await restore.prepareImport(data: Data(noncanonicalJSON.utf8))
        #expect(normPlan.preview.normalizations.tmdbLeadingZerosCount >= 3)
        #expect(normPlan.preview.normalizations.unsupportedArtworkStrippedCount == 1)
        #expect(normPlan.preview.normalizations.nonCanonicalNumericCount >= 2)
        #expect(normPlan.preview.normalizations.nonCanonicalInstantCount >= 1)
        #expect(normPlan.preview.normalizations.legacyGenreIdentityOmittedCount == 1)

        let normOutcome = try await restore.applyRestore(
            plan: normPlan,
            confirmation: .confirmReplaceAllPortableData(for: normPlan)
        )
        #expect(normOutcome.didCommitDatabaseChanges)

        // Verify scalar-exact Unicode bytes, Int64.max, and extreme dates survived actual SQLite storage.
        try await db.read { sqlDB in
            let resolvedID = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, Int64.max))
            let id = try #require(resolvedID)
            let loadedMeta = try PortableStore.media(sqlDB, id: id)
            let meta = try #require(loadedMeta)
            #expect(meta.title == ExactText("e\u{0301} vs é 🎬\u{0000}"))
            #expect(meta.posterURL == nil)
            #expect(meta.releaseDate == CivilDate(iso8601: "-10000-01-01"))
            #expect(meta.genres[0].identity?.id == Int64.max)
            let loadedFacts = try PortableStore.mediaFacts(sqlDB, id: id)
            let facts = try #require(loadedFacts)
            #expect(facts.favorite?.addedAt == PortableInstant(epochSeconds: -1, nanoseconds: 999_999_999))
            #expect(facts.movieViewing?.watchedAt == .min)
            #expect(facts.movieViewing?.watchedDate == CivilDate(iso8601: "0000-02-29"))
            #expect(facts.rating?.updatedAt == .max)
        }

        // Re-exported canonical v3 round-trips cleanly without drift.
        let exportedNorm = try await export.exportCanonicalV3()
        let secondPlan = try await restore.prepareImport(data: exportedNorm.data)
        #expect(!secondPlan.preview.normalizations.hasAnyNormalization)
        _ = try await restore.applyRestore(plan: secondPlan, confirmation: .confirmReplaceAllPortableData(for: secondPlan))
        let secondExport = try await export.exportCanonicalV3()
        #expect(secondExport.data == exportedNorm.data)

        // 3. Malformed & oversized inputs produce zero DB mutation and zero generation/revision change.
        let beforeInvalidDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        let beforeInvalidState = try await db.coordinationState()

        for invalidFixture in [
            "invalid-malformed.json", "invalid-wrong-format.json", "invalid-v4-unsupported-version.json",
            "invalid-duplicate-media.json", "invalid-missing-reference.json", "invalid-rating.json",
            "invalid-timestamp.json", "invalid-v3-ambiguous-rating.json"
        ] {
            await #expect(throws: BackupRestoreFailure.self) {
                _ = try await restore.prepareImport(from: fixturesDir.appendingPathComponent(invalidFixture))
            }
        }
        // Oversized input (> maxEncodedBytes) using tight limit for fast verification.
        let tightRestore = BackupRestoreService(
            database: db,
            clock: { Self.fixtureRestoreInstant },
            timeZone: { TimeZone(secondsFromGMT: 0)! },
            maxEncodedBytes: 64
        )
        await #expect(throws: BackupRestoreFailure.self) {
            _ = try await tightRestore.prepareImport(data: Data(repeating: 0x20, count: 65))
        }

        #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeInvalidDump)
        let afterInvalidState = try await db.coordinationState()
        #expect(afterInvalidState.generation == beforeInvalidState.generation)
        #expect(afterInvalidState.revision == beforeInvalidState.revision)
    }

    // MARK: - Section 2: M1.3 Defensive Parser Limit Differential Vectors

    @Test func defensiveParserLimitDifferentialVectorsEmitAndVerifySwiftBehavior() throws {
        let diffDir = ProcessInfo.processInfo.environment["BINGEE_DIFF_VECTORS_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let diffDir {
            try FileManager.default.createDirectory(at: diffDir, withIntermediateDirectories: true)
        }

        let context = RestoreValidationContext(
            restoreInstant: Self.fixtureRestoreInstant,
            restoreLocalDate: Self.fixtureRestoreLocalDate
        )

        let vectors: [(name: String, data: Data, expectedCode: BackupDiagnosticCode)] = [
            (
                "diff-depth-65-unknown.json",
                Self.wrapWithUnknownRootField(key: "extraDepth", value: String(repeating: "[", count: 65) + String(repeating: "]", count: 65)),
                .nestingDepthExceeded
            ),
            (
                "diff-numeric-token-1025-exact.json",
                Self.buildValidV3WithRatingToken("9." + String(repeating: "0", count: 1_023)),
                .numericTokenTooLong
            ),
            (
                "diff-unknown-key-8193.json",
                Self.wrapWithUnknownRootField(key: String(repeating: "k", count: 8_193), value: "1"),
                .objectKeyTooLong
            ),
            (
                "diff-unknown-keys-4097.json",
                Self.wrapWithUnknownObjectKeys(count: 4_097),
                .tooManyUnknownKeys
            ),
            (
                "diff-unknown-values-1000001.json",
                Self.wrapWithUnknownZeroArray(count: 1_000_001),
                .tokenComplexityExceeded
            )
        ]

        for vector in vectors {
            #expect(vector.data.count <= BackupLimits.maxEncodedBytes, "Differential vector \(vector.name) must fit inside 50 MiB")
            if let diffDir {
                try vector.data.write(to: diffDir.appendingPathComponent(vector.name))
            }
            do {
                _ = try BackupCodec.importBackup(data: vector.data, context: context)
                Issue.record("Expected defensive parser rejection for \(vector.name)")
            } catch let failure as BackupFailure {
                #expect(failure.category == .malformedJSON)
                #expect(failure.code == vector.expectedCode, "Unexpected code for \(vector.name): \(failure)")
            }
        }
    }

    // MARK: - Section 16: Full Operational Restore & Export Performance & Memory Measurements

    @Test(.timeLimit(.minutes(5))) func operationalPerformanceAndMemoryVerificationAcrossMinimalFull100kLegacyAndNear50MiB() async throws {
        let repoRoot = try Self.repositoryRoot()
        let refDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/reference", isDirectory: true)
        var lines: [String] = []

        func measureWorkload(
            label: String,
            inputData: Data,
            expectImportOnly: Bool,
            seedPopulatedDBBeforeRestore: Bool
        ) async throws {
            try await withDatabaseLocation { dbURL in
                let db = try AppDatabase.makeDatabase(at: dbURL)
                defer { try? db.close() }
                if seedPopulatedDBBeforeRestore {
                    try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
                }

                let inputFile = dbURL.deletingLastPathComponent().appendingPathComponent("\(label).json")
                try inputData.write(to: inputFile)
                defer { try? FileManager.default.removeItem(at: inputFile) }

                let context = RestoreValidationContext(
                    restoreInstant: Self.fixtureRestoreInstant,
                    restoreLocalDate: Self.fixtureRestoreLocalDate
                )

                // Stage 1 & 2: Timed acquisition + decode + semantic validation (scoped so buffers release cleanly).
                let (acquireMs, decodeMs, validateMs): (String, String, String) = try {
                    let t0 = ContinuousClock.now
                    let wire: BackupWireDocument
                    let tAcquire: ContinuousClock.Instant
                    do {
                        let acquired = try BackupInputReader.acquire(fileURL: inputFile)
                        tAcquire = ContinuousClock.now
                        wire = try BackupWireDecoder.decode(acquired)
                    }
                    let tDecode = ContinuousClock.now
                    let validated = try BackupGraphValidator.validateImport(wire, context: context)
                    let tValidate = ContinuousClock.now
                    #expect(validated.exportEligibility.isImportOnly == expectImportOnly)
                    return (
                        Self.ms(tAcquire - t0),
                        Self.ms(tDecode - tAcquire),
                        Self.ms(tValidate - tDecode)
                    )
                }()

                // Stage 3: Full operational GRDB atomic replacement via BackupRestoreService (scoped plan released after commit).
                let restoreMs: String = try await {
                    let restoreService = BackupRestoreService(
                        database: db,
                        clock: { Self.fixtureRestoreInstant },
                        timeZone: { TimeZone(secondsFromGMT: 0)! }
                    )
                    let servicePlan = try await restoreService.prepareImport(from: inputFile)
                    let confirmation: BackupRestoreConfirmation = servicePlan.requiresImportOnlyConfirmation
                        ? .confirmReplaceAllPortableDataAllowingImportOnly(
                            for: servicePlan,
                            acknowledgingReasons: servicePlan.preview.exportEligibility.blockingReasons
                        )
                        : .confirmReplaceAllPortableData(for: servicePlan)

                    let tRestoreStart = ContinuousClock.now
                    let outcome = try await restoreService.applyRestore(plan: servicePlan, confirmation: confirmation)
                    let tRestoreEnd = ContinuousClock.now
                    #expect(outcome.didCommitDatabaseChanges)
                    #expect(servicePlan.requiresImportOnlyConfirmation == expectImportOnly)
                    return Self.ms(tRestoreEnd - tRestoreStart)
                }()

                // Measure SQLite DB & WAL sizes right after commit.
                let dbBytes = Self.fileSize(at: dbURL)
                let walBytes = Self.fileSize(at: URL(fileURLWithPath: dbURL.path + "-wal"))

                // Stage 4: Single-transaction GRDB snapshot extraction (scoped so graph releases before eligibility/encode).
                let extractMs: String = try await {
                    let tExtractStart = ContinuousClock.now
                    let extractedGraph = try await db.read { try PortableStore.extractPortableGraph($0) }
                    let tExtractEnd = ContinuousClock.now
                    _ = extractedGraph.media.count
                    return Self.ms(tExtractEnd - tExtractStart)
                }()

                // Stage 5 & 6: Live eligibility evaluation and canonical v3 encoding (+ atomic file publication cost).
                let exportService = BackupExportService(database: db, clock: { Self.referenceClock })
                let tEligStart = ContinuousClock.now
                let eligibility = try await exportService.evaluateExportEligibility()
                let tEligEnd = ContinuousClock.now
                #expect(eligibility.isImportOnly == expectImportOnly)

                var encodeMs = "blocked"
                var exportedBytes = 0
                if !expectImportOnly {
                    let tEncStart = ContinuousClock.now
                    let exportDest = dbURL.deletingLastPathComponent().appendingPathComponent("out-\(label).json")
                    defer { try? FileManager.default.removeItem(at: exportDest) }
                    let fileExport = try await exportService.exportCanonicalV3(to: exportDest)
                    let tEncEnd = ContinuousClock.now
                    encodeMs = Self.ms(tEncEnd - tEncStart)
                    exportedBytes = fileExport.byteCount
                    #expect(exportedBytes <= BackupLimits.maxEncodedBytes)
                }

                let rss = Self.currentResidentBytes() / 1_048_576
                let peakRSS = Self.peakResidentBytes() / 1_048_576
                let footprint = Self.physicalFootprintBytes() / 1_048_576

                let line = """
                [M1.4-PERF] \(label): input=\(inputData.count)B | \
                acquire=\(acquireMs)ms, decode=\(decodeMs)ms, \
                validate=\(validateMs)ms, restoreTx=\(restoreMs)ms, \
                extract=\(extractMs)ms, eligibility=\(Self.ms(tEligEnd - tEligStart))ms, \
                export=\(encodeMs)ms | exported=\(exportedBytes)B, db=\(dbBytes)B, wal=\(walBytes)B | \
                rss=\(rss)MiB, peakRSS=\(peakRSS)MiB, footprint=\(footprint)MiB
                """
                lines.append(line)
                print(line)
            }
        }

        // 1. Minimal & full genuine Android references over populated sentinel DB.
        do {
            let minimalBytes = try Data(contentsOf: refDir.appendingPathComponent("android-reference-minimal-v3.json"))
            let fullBytes = try Data(contentsOf: refDir.appendingPathComponent("android-reference-full-v3.json"))
            try await measureWorkload(label: "minimal-ref-v3", inputData: minimalBytes, expectImportOnly: false, seedPopulatedDBBeforeRestore: true)
            try await measureWorkload(label: "full-ref-v3", inputData: fullBytes, expectImportOnly: false, seedPopulatedDBBeforeRestore: true)
        }

        // 2. 100,000 episodes + 100,000 episodeProgress (v3 ceiling) over populated DB, followed by replacement over that 100k DB.
        try await withDatabaseLocation { sharedDBURL in
            let db = try AppDatabase.makeDatabase(at: sharedDBURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let v3_100k = Self.buildSyntheticBackup(version: 3, episodeCount: 100_000, progressCount: 100_000)
            let inputFile = sharedDBURL.deletingLastPathComponent().appendingPathComponent("v3-100k.json")
            try v3_100k.write(to: inputFile)
            defer { try? FileManager.default.removeItem(at: inputFile) }

            try await measureWorkload(label: "v3-100k-ep-100k-prog", inputData: v3_100k, expectImportOnly: false, seedPopulatedDBBeforeRestore: true)

            // Populate sharedDBURL with 100k episodes + 100k progress, then measure replacing THAT 100k DB with full-ref-v3!
            let restoreService = BackupRestoreService(
                database: db,
                clock: { Self.fixtureRestoreInstant },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            let seedPlan = try await restoreService.prepareImport(from: inputFile)
            let seedOutcome = try await restoreService.applyRestore(
                plan: seedPlan,
                confirmation: .confirmReplaceAllPortableData(for: seedPlan)
            )
            #expect(seedOutcome.didCommitDatabaseChanges)

            let fullBytes = try Data(contentsOf: refDir.appendingPathComponent("android-reference-full-v3.json"))
            let replacePlan = try await restoreService.prepareImport(data: fullBytes)
            let tRepStart = ContinuousClock.now
            let replaceOutcome = try await restoreService.applyRestore(
                plan: replacePlan,
                confirmation: .confirmReplaceAllPortableData(for: replacePlan)
            )
            let tRepEnd = ContinuousClock.now
            #expect(replaceOutcome.didCommitDatabaseChanges)
            let repLine = "[M1.4-PERF] replace-over-100k-populated-db: restoreTx=\(Self.ms(tRepEnd - tRepStart))ms | db=\(Self.fileSize(at: sharedDBURL))B, wal=\(Self.fileSize(at: URL(fileURLWithPath: sharedDBURL.path + "-wal")))B | rss=\(Self.currentResidentBytes() / 1_048_576)MiB, peakRSS=\(Self.peakResidentBytes() / 1_048_576)MiB, footprint=\(Self.physicalFootprintBytes() / 1_048_576)MiB"
            lines.append(repLine)
            print(repLine)
        }

        // 3. Valid import-only legacy v2 above v3 limits (120,000 episodes + 120,000 episodeProgress) over populated DB.
        do {
            let legacy120k = Self.buildSyntheticBackup(version: 2, episodeCount: 120_000, progressCount: 120_000)
            try await measureWorkload(label: "legacy-v2-120k-ep-120k-prog", inputData: legacy120k, expectImportOnly: true, seedPopulatedDBBeforeRestore: true)
        }

        // 4. Representative input close to 50 MiB byte ceiling (~48 MiB valid exportable v3 backup with 6,000 movies × 7,800-char overview).
        do {
            let near50MiB = Self.buildNear50MiBValidV3Backup(movieCount: 6_000, overviewLength: 7_800)
            #expect(near50MiB.count > 46_000_000 && near50MiB.count <= BackupLimits.maxEncodedBytes)
            try await measureWorkload(label: "near-50mib-v3", inputData: near50MiB, expectImportOnly: false, seedPopulatedDBBeforeRestore: true)
        }

        if let metricsPath = ProcessInfo.processInfo.environment["BINGEE_M14_METRICS_PATH"] {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: metricsPath))
        }
    }

    // MARK: - Builders & System Metrics

    private static func buildSyntheticBackup(version: Int, episodeCount: Int, progressCount: Int) -> Data {
        var out = Data()
        out.reserveCapacity(episodeCount * 160 + progressCount * 95 + 2048)
        let prefsJSON = version == 3
            ? """
            {"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}
            """
            : """
            {"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}
            """
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":\(version),"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"SERIES","title":"Big Series","genres":[]}],"seasons":[{"mediaRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"11"},"seasonNumber":1,"episodeCount":\(episodeCount)}],"episodes":[
        """.utf8)
        for i in 1...episodeCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"seasonRef\":{\"source\":\"TMDB\",\"externalId\":\"11\"},\"externalRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"episodeNumber\":\(i),\"title\":\"E\"}".utf8)
        }
        out.append(contentsOf: "],\"library\":[],\"movieProgress\":[],\"episodeProgress\":[".utf8)
        for i in 1...progressCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"watchedAt\":\"2026-06-01T12:00:00Z\"}".utf8)
        }
        out.append(contentsOf: "],\"ratings\":[],\"preferences\":\(prefsJSON)}}".utf8)
        return out
    }

    private static func buildNear50MiBValidV3Backup(movieCount: Int, overviewLength: Int) -> Data {
        let overview = String(repeating: "A", count: overviewLength)
        var out = Data()
        out.reserveCapacity(movieCount * (overviewLength + 280) + 4096)
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[
        """.utf8)
        for i in 1...movieCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: """
            {"primaryRef":{"source":"TMDB","externalId":"\(i)"},"externalRefs":[{"source":"TMDB","externalId":"\(i)"}],"mediaType":"MOVIE","title":"M\(i)","overview":"\(overview)","isFavorite":true,"genres":[]}
            """.utf8)
        }
        out.append(contentsOf: """
        ],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
        return out
    }

    private static func wrapWithUnknownRootField(key: String, value: String) -> Data {
        let json = """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","\(key)":\(value),"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """
        return Data(json.utf8)
    }

    private static func wrapWithUnknownObjectKeys(count: Int) -> Data {
        var extra = ""
        extra.reserveCapacity(count * 12)
        for i in 0..<count {
            extra.append("\"u\(i)\":0,")
        }
        let json = """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z",\(extra)"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """
        return Data(json.utf8)
    }

    private static func wrapWithUnknownZeroArray(count: Int) -> Data {
        var out = Data()
        out.reserveCapacity(count * 2 + 1024)
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","extraValues":[
        """.utf8)
        for i in 0..<count {
            if i > 0 { out.append(0x2C) }
            out.append(0x30) // '0'
        }
        out.append(contentsOf: """
        ],"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
        return out
    }

    private static func buildValidV3WithRatingToken(_ ratingToken: String) -> Data {
        let json = """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"T","genres":[]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[{"mediaRef":{"source":"TMDB","externalId":"1"},"mediaType":"MOVIE","rating":\(ratingToken),"ratedAt":"2026-06-01T00:00:00Z","updatedAt":"2026-06-01T00:00:00Z"}],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """
        return Data(json.utf8)
    }

    private static func repositoryRoot(filePath: String = #filePath) throws -> URL {
        let url = URL(fileURLWithPath: filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("ios-bootstrap-v2").path) else {
            throw NSError(domain: "OperationalFixtureTests", code: 1)
        }
        return url
    }

    private static func fileSize(at url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private static func ms(_ duration: Duration) -> String {
        let c = duration.components
        return String(format: "%.1f", Double(c.seconds) * 1000.0 + Double(c.attoseconds) / 1e15)
    }

    private static func currentResidentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.resident_size : 0
    }

    private static func peakResidentBytes() -> UInt64 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return UInt64(max(0, usage.ru_maxrss))
    }

    private static func physicalFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
