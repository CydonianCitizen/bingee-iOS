import Foundation
import GRDB
import Testing
@testable import Bingee

/// Database-level M1.5a conformance verification for `CONF-E` (legacy v1/v2 with and without
/// extensions, typed/untyped refs, defaults, historical limits, noncanonical normalizations,
/// durable D-02 Option A import-only retention & export blocking), `CONF-F` (complete rejected
/// corpus zero-mutation through `BackupRestoreService`), and the 5 M1.4 defensive parser
/// differential vectors alongside valid control fixtures.
struct ConfEConfFAndParserDifferentialTests {
    // MARK: - CONF-E: Database-Level Legacy, Noncanonical & Import-Only Verification

    @Test(.timeLimit(.minutes(3))) func confEDatabaseLevelLegacyExtensionsTypedUntypedNoncanonicalAndImportOnly() async throws {
        let repoRoot = try ConformanceHarnessSupport.repositoryRoot()
        let bootstrapRoot = repoRoot.appendingPathComponent("ios-bootstrap-v2", isDirectory: true)
        let fixturesDir = bootstrapRoot.appendingPathComponent("backup/fixtures", isDirectory: true)
        let confEDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-E")
        let vectors = DeterministicBoundaryVectorBuilder(bootstrapRoot: bootstrapRoot)

        var records: [ConfECaseRecord] = []

        // 1. Legacy v1 WITHOUT extensions (`valid-minimal.json` & `valid-full.json`): untyped refs + defaults -> DB -> canonical v3.
        for name in ["valid-minimal.json", "valid-full.json"] {
            let inputURL = fixturesDir.appendingPathComponent(name)
            let inputBytes = try Data(contentsOf: inputURL)
            let record = try await runExportableDatabaseCase(
                id: "v1-no-extensions-\(name)",
                inputBytes: inputBytes,
                expectLegacyDefaults: true,
                outputDir: confEDir,
                outputFileName: "ios-export-\(name)"
            ) { sqlDB in
                let prefs = try PortableStore.preferences(sqlDB)
                #expect(prefs.theme == .systemDefault)
                #expect(prefs.language == .english)
                #expect(!prefs.hideEpisodeSpoilers)
                #expect(prefs.displayModes == PortablePreferences.DisplayModes())
                if name == "valid-full.json" {
                    let counts = try PortableStore.recordCounts(sqlDB)
                    #expect(counts.media == 2 && counts.seasons == 1 && counts.episodes == 1)
                    #expect(counts.library == 2 && counts.movieProgress == 1 && counts.episodeProgress == 1 && counts.ratings == 1)
                }
            }
            records.append(record)
        }

        // 2. Legacy v1 WITH extensions (genres, runtimeMinutes, isFavorite, favoriteAddedAt, seriesProgress, abandonedSeries,
        //    typed & untyped refs, PLUS v3 preference fields that MUST be ignored and defaulted in GRDB).
        let v1WithExtensionsBytes = Self.legacyV1WithExtensionsAndIgnoredV3Prefs()
        if let confEDir {
            try v1WithExtensionsBytes.write(to: confEDir.appendingPathComponent("input-v1-with-extensions.json"), options: .atomic)
        }
        records.append(try await runExportableDatabaseCase(
            id: "v1-with-extensions-and-ignored-v3-prefs",
            inputBytes: v1WithExtensionsBytes,
            expectLegacyDefaults: true,
            outputDir: confEDir,
            outputFileName: "ios-export-v1-with-extensions.json"
        ) { sqlDB in
            let prefs = try PortableStore.preferences(sqlDB)
            // v1 notification flags preserved; v3 preference extensions strictly ignored & defaulted.
            #expect(prefs.notificationLeadDays == .seven)
            #expect(!prefs.notifyMovieReleases && prefs.notifySeasonPremieres && !prefs.notifyEpisodeAirings)
            #expect(prefs.theme == .systemDefault && prefs.language == .english && !prefs.hideEpisodeSpoilers)
            #expect(prefs.displayModes == PortablePreferences.DisplayModes())

            // Colliding movie/series 701 resolved via typed refs; unique movie 702 resolved via untyped refs!
            let rawM701 = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 701))
            let rawS701 = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.tvSeries, 701))
            let rawM702 = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 702))
            let m701 = try #require(rawM701)
            let s701 = try #require(rawS701)
            let m702 = try #require(rawM702)
            #expect(m701 != s701)

            let rawM701Meta = try PortableStore.media(sqlDB, id: m701)
            let m701Meta = try #require(rawM701Meta)
            #expect(m701Meta.runtime?.value == 118)
            #expect(m701Meta.genres.map(\.name.string) == ["Action", "LegacyV1"])
            let rawM701Facts = try PortableStore.mediaFacts(sqlDB, id: m701)
            let m701Facts = try #require(rawM701Facts)
            #expect(m701Facts.favorite?.addedAt?.iso8601 == "2026-06-01T10:00:00.123Z")
            #expect(m701Facts.rating?.value == 8)

            let rawS701Facts = try PortableStore.mediaFacts(sqlDB, id: s701)
            let s701Facts = try #require(rawS701Facts)
            #expect(s701Facts.membership != nil && s701Facts.isAbandoned)
            #expect(s701Facts.seriesCompletion?.watchedDate == CivilDate(iso8601: "2026-05-30"))

            let rawM702Facts = try PortableStore.mediaFacts(sqlDB, id: m702)
            let m702Facts = try #require(rawM702Facts)
            #expect(m702Facts.membership != nil && m702Facts.rating?.value == 9)
        })

        // 3. Legacy v2 WITHOUT extensions (omits seriesProgress, abandonedSeries, v3 prefs; mixes typed & untyped refs).
        let v2WithoutExtensionsBytes = Self.legacyV2WithoutExtensionsMixedRefs()
        if let confEDir {
            try v2WithoutExtensionsBytes.write(to: confEDir.appendingPathComponent("input-v2-without-extensions.json"), options: .atomic)
        }
        records.append(try await runExportableDatabaseCase(
            id: "v2-without-extensions-mixed-refs",
            inputBytes: v2WithoutExtensionsBytes,
            expectLegacyDefaults: true,
            outputDir: confEDir,
            outputFileName: "ios-export-v2-without-extensions.json"
        ) { sqlDB in
            let prefs = try PortableStore.preferences(sqlDB)
            #expect(prefs.theme == .systemDefault && prefs.language == .english && !prefs.hideEpisodeSpoilers)
            let counts = try PortableStore.recordCounts(sqlDB)
            #expect(counts.media == 3 && counts.library == 2 && counts.ratings == 2 && counts.seriesProgress == 0 && counts.abandonedSeries == 0)
        })

        // 4. Legacy v2 WITH extensions (`valid-v2-parity.json` + v2-with-v3-prefs-ignored).
        let v2ParityBytes = try Data(contentsOf: fixturesDir.appendingPathComponent("valid-v2-parity.json"))
        records.append(try await runExportableDatabaseCase(
            id: "v2-with-extensions-parity",
            inputBytes: v2ParityBytes,
            expectLegacyDefaults: true,
            outputDir: confEDir,
            outputFileName: "ios-export-valid-v2-parity.json"
        ) { sqlDB in
            let prefs = try PortableStore.preferences(sqlDB)
            #expect(prefs.theme == .systemDefault && prefs.language == .english && !prefs.hideEpisodeSpoilers)
            #expect(prefs.notificationLeadDays == .three)
            let counts = try PortableStore.recordCounts(sqlDB)
            #expect(counts.media == 4 && counts.seasons == 5 && counts.episodes == 6 && counts.seriesProgress == 1 && counts.abandonedSeries == 1)
        })

        let v2IgnoredV3PrefsBytes = Self.legacyV2WithIgnoredV3Prefs()
        if let confEDir {
            try v2IgnoredV3PrefsBytes.write(to: confEDir.appendingPathComponent("input-v2-with-ignored-v3-prefs.json"), options: .atomic)
        }
        records.append(try await runExportableDatabaseCase(
            id: "v2-with-ignored-v3-prefs",
            inputBytes: v2IgnoredV3PrefsBytes,
            expectLegacyDefaults: true,
            outputDir: confEDir,
            outputFileName: "ios-export-v2-with-ignored-v3-prefs.json"
        ) { sqlDB in
            let prefs = try PortableStore.preferences(sqlDB)
            #expect(prefs.theme == .systemDefault && prefs.language == .english && !prefs.hideEpisodeSpoilers)
            #expect(prefs.displayModes == PortablePreferences.DisplayModes())
        })

        let offsetV1 = Data(String(decoding: v1WithExtensionsBytes, as: UTF8.self)
            .replacingOccurrences(of: "2026-06-01T10:00:00.123Z", with: "2026-06-01T12:00:00.123+02:00").utf8)
        if let confEDir {
            try offsetV1.write(to: confEDir.appendingPathComponent("input-v1-offset-instant.json"), options: .atomic)
        }
        records.append(try await runExportableDatabaseCase(
            id: "v1-offset-instant",
            inputBytes: offsetV1,
            expectLegacyDefaults: true,
            outputDir: confEDir,
            outputFileName: "ios-export-v1-offset-instant.json"
        ) { sqlDB in
            let id = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 701))
            let favorite = try PortableStore.mediaFacts(sqlDB, id: #require(id))?.favorite
            #expect(favorite?.addedAt?.iso8601 == "2026-06-01T10:00:00.123Z")
        })

        // 5. Accepted noncanonical & boundary forms from `generate.py` at database level (GRDB restore -> SQL check -> GRDB export).
        let boundaryVectors = [
            "leading-zero",
            "numeric-exact",
            "genre-omitted-null-pair",
            "unsupported-artwork",
            "future-date-at-cutoff",
            "unicode-precision",
            "genre-id-max",
            "numeric-id-max",
            "int32-max"
        ]
        for vectorName in boundaryVectors {
            let vectorBytes = try vectors.buildVector(named: vectorName)
            let exportClock = vectorName == "future-date-at-cutoff"
                ? try BackupWireDecoder.decode(vectorBytes).exportedAt
                : ConformanceHarnessSupport.exportClock
            records.append(try await runExportableDatabaseCase(
                id: "generated-\(vectorName)",
                inputBytes: vectorBytes,
                expectLegacyDefaults: false,
                outputDir: confEDir,
                outputFileName: "ios-export-generated-\(vectorName).json",
                exportClock: exportClock
            ) { sqlDB in
                if vectorName == "unsupported-artwork" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    let mid = try #require(rawMid)
                    let posterURL = try PortableStore.media(sqlDB, id: mid)?.posterURL
                    let ratingVal = try PortableStore.mediaFacts(sqlDB, id: mid)?.rating?.value
                    #expect(posterURL == nil)
                    #expect(ratingVal == 9)
                } else if vectorName == "genre-id-max" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    let mid = try #require(rawMid)
                    let genreID = try PortableStore.media(sqlDB, id: mid)?.genres.first?.identity?.id
                    #expect(genreID == Int64.max)
                } else if vectorName == "future-date-at-cutoff" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    let mid = try #require(rawMid)
                    let watchedDate = try PortableStore.mediaFacts(sqlDB, id: mid)?.movieViewing?.watchedDate
                    #expect(watchedDate == CivilDate(iso8601: "2026-06-03"))
                } else if vectorName == "leading-zero" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    #expect(rawMid != nil)
                } else if vectorName == "numeric-id-max" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, Int64.max))
                    #expect(rawMid != nil)
                } else if vectorName == "int32-max" {
                    let rawMid = try PortableStore.resolveMedia(sqlDB, reference: try testMediaRef(.movie, 1399))
                    let mid = try #require(rawMid)
                    #expect(try PortableStore.media(sqlDB, id: mid)?.runtime?.value == Int32.max)
                }
            })
        }

        // 6. Explicit D-02 Option A import-only retention & export blocking at database level (surviving reopen).
        // 6a. generated/series-runtime.json
        let seriesRuntimeBytes = try vectors.buildVector(named: "series-runtime")
        records.append(try await runImportOnlyDatabaseCase(
            id: "import-only-generated-series-runtime",
            inputBytes: seriesRuntimeBytes,
            expectedBlockerDescription: "positiveSeriesRuntime"
        ) { sqlDB, eligibility in
            #expect(eligibility.blockingReasons.contains {
                if case .positiveSeriesRuntime(let items) = $0 { return items.count == 1 && items[0].runtime.value == 43 }
                return false
            })
            let retained = try PortableStore.retainedMedia(sqlDB)
            #expect(retained.count == 1 && retained[0].reason == .positiveSeriesRuntime)
        })

        // 6b. generated/legacy-over-v3.json (100,001 episodes in v2)
        let legacyOverV3Bytes = try vectors.buildVector(named: "legacy-over-v3")
        records.append(try await runImportOnlyDatabaseCase(
            id: "import-only-generated-legacy-over-v3-v2-100001-episodes",
            inputBytes: legacyOverV3Bytes,
            expectedBlockerDescription: "episodesExceedV3Limit(100001)"
        ) { sqlDB, eligibility in
            let episodeCount = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM episodes")
            #expect(episodeCount == 100_001)
            #expect(eligibility.blockingReasons.contains(.episodesExceedV3Limit(actual: 100_001, limit: 100_000)))
        })

        // 6c. Both historical limits allow more than the v3 maximum in v1.
        let legacyV1Over100k = Self.buildLegacyV1Over100kEpisodes(episodeCount: 100_001)
        if let confEDir {
            try legacyV1Over100k.write(
                to: confEDir.appendingPathComponent("input-v1-100001-episodes-and-progress.json"),
                options: .atomic
            )
        }
        records.append(try await runImportOnlyDatabaseCase(
            id: "import-only-v1-100001-episodes-and-progress",
            inputBytes: legacyV1Over100k,
            expectedBlockerDescription: "episodesExceedV3Limit(100001)+episodeProgressExceedV3Limit(100001)"
        ) { sqlDB, eligibility in
            let episodes = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM episodes")
            let progress = try Int.fetchOne(sqlDB, sql: "SELECT count(*) FROM episode_viewing")
            #expect(episodes == 100_001 && progress == 100_001)
            #expect(eligibility.blockingReasons.contains(.episodesExceedV3Limit(actual: 100_001, limit: 100_000)))
            #expect(eligibility.blockingReasons.contains(.episodeProgressExceedV3Limit(actual: 100_001, limit: 100_000)))
        })

        // 6d. Metadata-only imported title (zero personal facts) surviving disposable cache pruning & reopen.
        let metadataOnlyBytes = Data(BackupOperationalRestoreTests.sampleImportOnlyBackupJSON().utf8)
        if let confEDir {
            try metadataOnlyBytes.write(to: confEDir.appendingPathComponent("input-import-only-metadata-and-series-runtime.json"), options: .atomic)
        }
        records.append(try await runImportOnlyDatabaseCase(
            id: "import-only-metadata-only-and-series-runtime",
            inputBytes: metadataOnlyBytes,
            expectedBlockerDescription: "metadataOnlyMedia+positiveSeriesRuntime"
        ) { sqlDB, eligibility in
            #expect(eligibility.blockingReasons.count == 2)
            let retained = try String.fetchAll(sqlDB, sql: """
                SELECT a.external_id || ':' || r.source_version || ':' || r.reason || ':' ||
                       coalesce(CAST(m.runtime_minutes AS TEXT), 'NULL')
                FROM retained_media r JOIN media m ON m.id = r.media_id
                JOIN media_aliases a ON a.media_id = m.id
                ORDER BY a.external_id
                """)
            #expect(retained == ["501:2:METADATA_ONLY:NULL", "502:2:POSITIVE_SERIES_RUNTIME:48"])
        })

        if let confEDir {
            try ConformanceHarnessSupport.writeJSONObject(
                records,
                to: confEDir.appendingPathComponent("conf-e-ios-database-verification.json")
            )
        }
    }

    // MARK: - CONF-F: Complete Rejected Corpus Zero-Mutation Verification Through BackupRestoreService

    @Test(.timeLimit(.minutes(3))) func confFDatabaseLevelAllRejectedCorpusInputsCauseZeroMutation() async throws {
        let repoRoot = try ConformanceHarnessSupport.repositoryRoot()
        let bootstrapRoot = repoRoot.appendingPathComponent("ios-bootstrap-v2", isDirectory: true)
        let outcomesURL = bootstrapRoot.appendingPathComponent("backup/expected/fixture-outcomes.json")
        let outcomes = try JSONDecoder().decode(ConfOutcomesManifest.self, from: try Data(contentsOf: outcomesURL))
        let confFDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-F")
        let vectors = DeterministicBoundaryVectorBuilder(bootstrapRoot: bootstrapRoot)

        let approvedDivergences: [String: String] = [
            "generated/duplicate-member.json": "MALFORMED_JSON",
            "generated/alias-resolved-rating-collision.json": "DUPLICATE_IDENTITY"
        ]

        var results: [ConfFRejectedCaseRecord] = []

        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-f-zero-mutation") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

            let suiteName = "Bingee-ConfF-DeviceLocal-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
            try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                AppSettingsStore(defaults: defaults).hasCompletedOnboarding = true
                defaults.set(1.2, forKey: "bingee.device.font_scale")
            }

            let beforeDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let beforeState = try await db.coordinationState()

            let restoreService = BackupRestoreService(
                database: db,
                clock: { ConformanceHarnessSupport.restoreClock },
                timeZone: { ConformanceHarnessSupport.utcTimeZone }
            )

            let tempVectorDir = dbURL.deletingLastPathComponent().appendingPathComponent("vectors", isDirectory: true)
            try FileManager.default.createDirectory(at: tempVectorDir, withIntermediateDirectories: true)

            for entry in outcomes.cases {
                let expectedSwift = approvedDivergences[entry.fixture] ?? entry.expected
                guard expectedSwift != "ACCEPTED" else { continue }

                let fileURL: URL
                if entry.fixture.hasPrefix("generated/") {
                    let name = String(entry.fixture.dropFirst("generated/".count))
                    let vectorBytes = try vectors.buildVector(named: String(name.dropLast(".json".count)))
                    fileURL = tempVectorDir.appendingPathComponent(name)
                    try vectorBytes.write(to: fileURL)
                } else {
                    fileURL = bootstrapRoot.appendingPathComponent(entry.fixture)
                }

                let rawBytes = try Data(contentsOf: fileURL)
                #expect(rawBytes.count == entry.byteCount, "Size mismatch on \(entry.fixture)")
                #expect(ConformanceHarnessSupport.sha256Hex(rawBytes) == entry.sha256, "SHA-256 mismatch on \(entry.fixture)")

                do {
                    _ = try await restoreService.prepareImport(from: fileURL)
                    Issue.record("Expected rejection \(expectedSwift) for \(entry.fixture)")
                } catch BackupRestoreFailure.inputRejected(let failure) {
                    #expect(
                        failure.category.rawValue == expectedSwift,
                        "Expected \(expectedSwift) for \(entry.fixture), got \(failure.category.rawValue)/\(failure.code.rawValue)"
                    )
                    results.append(ConfFRejectedCaseRecord(
                        fixture: entry.fixture,
                        byteCount: entry.byteCount,
                        sha256: entry.sha256,
                        androidPinnedExpected: entry.expected,
                        swiftObservedCategory: failure.category.rawValue,
                        swiftObservedCode: failure.code.rawValue,
                        zeroDatabaseMutationVerified: true
                    ))
                }
                #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
                #expect(try await db.coordinationState() == beforeState)
            }

            // All rejected cases must leave rows, generation, revision and device-local defaults untouched.
            #expect(results.count == 21)
            let afterDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let afterState = try await db.coordinationState()
            #expect(afterDump == beforeDump)
            #expect(afterState.generation == beforeState.generation)
            #expect(afterState.revision == beforeState.revision)

            let (onboarding, fontScale) = try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                return (
                    AppSettingsStore(defaults: defaults).hasCompletedOnboarding,
                    defaults.double(forKey: "bingee.device.font_scale")
                )
            }
            #expect(onboarding && fontScale == 1.2)
            try await db.read { sqlDB in
                let fkIssues = try Row.fetchAll(sqlDB, sql: "PRAGMA foreign_key_check")
                let integrity = try String.fetchOne(sqlDB, sql: "PRAGMA integrity_check")
                #expect(fkIssues.isEmpty)
                #expect(integrity == "ok")
            }
        }

        if let confFDir {
            try ConformanceHarnessSupport.writeJSONObject(
                results,
                to: confFDir.appendingPathComponent("conf-f-ios-rejected-corpus-zero-mutation.json")
            )
        }
    }

    // MARK: - Defensive Parser Differential Vectors (Exact M1.4 Bytes) + Valid Control Fixtures

    @Test func parserDifferentialVectorsAndValidControlsVerification() async throws {
        let diffOutDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "parser-differential")
        let controlsOutDir = diffOutDir?.appendingPathComponent("controls", isDirectory: true)
        if let controlsOutDir {
            try FileManager.default.createDirectory(at: controlsOutDir, withIntermediateDirectories: true)
        }

        // Preserve the five sealed M1.4 differential vectors and their SHA-256 hashes.
        let m14DifferentialSpecs: [(name: String, data: Data, expectedBytes: Int, expectedSHA256: String, limit: String, expectedCode: BackupDiagnosticCode)] = [
            (
                "diff-depth-65-unknown.json",
                Self.wrapWithUnknownRootField(key: "extraDepth", value: String(repeating: "[", count: 65) + String(repeating: "]", count: 65)),
                757,
                "f1c8ab91d625bdcd602f3f08f30d0161b0427b8f96a844496988fa38c248732e",
                "maxNestingDepth = 64 (65 nested arrays inside root object = depth 66)",
                .nestingDepthExceeded
            ),
            (
                "diff-numeric-token-1025-exact.json",
                Self.buildValidV3WithRatingToken("9." + String(repeating: "0", count: 1_023)),
                1_928,
                "d8ea0ce5b0a312be1dc887d9edc41d693d43f3ed5622e3a5c7249322e377af2a",
                "maxNumericTokenBytes = 1,024 (1,025-byte exact rating token 9.000...0)",
                .numericTokenTooLong
            ),
            (
                "diff-unknown-key-8193.json",
                Self.wrapWithUnknownRootField(key: String(repeating: "k", count: 8_193), value: "1"),
                8_811,
                "4745e83189030933e683584eec45aa5706b4c3527d0fc79fb4ea3edb6cbf12be",
                "maxObjectKeyUTF16Units = 8,192 (8,193-char unknown root key)",
                .objectKeyTooLong
            ),
            (
                "diff-unknown-keys-4097.json",
                Self.wrapWithUnknownObjectKeys(count: 4_097),
                40_473,
                "551f98e4d94c925ac3e516b7143e9d034605ec96d9f6ce4a1eae2528d772764c",
                "maxUnknownKeysPerObject = 4,096 (4,097 unknown root keys)",
                .tooManyUnknownKeys
            ),
            (
                "diff-unknown-values-1000001.json",
                Self.wrapWithUnknownZeroArray(count: 1_000_001),
                2_000_631,
                "9f8850fd1ec762422819035d3328fc829a408d1eee47de2539ce2f19463a10d0",
                "maxSkippedUnknownValues = 1,000,000 (1,000,001 zeros in unknown array)",
                .tokenComplexityExceeded
            )
        ]

        // Ordinary valid & at-limit control fixtures (ALL must be ACCEPTED by Swift & Android).
        let controlSpecs: [(name: String, data: Data, description: String)] = [
            (
                "control-ordinary-minimal-v3.json",
                Self.minimalValidV3Control(),
                "Ordinary canonical minimal v3 backup (zero unknown fields)."
            ),
            (
                "control-ordinary-with-unknown-fields.json",
                Self.wrapWithUnknownRootField(key: "futureExtension", value: "{\"flag\":true,\"items\":[1,2,3],\"note\":\"ignored\"}"),
                "Ordinary valid v3 backup with small unknown root object."
            ),
            (
                "control-depth-63-unknown.json",
                Self.wrapWithUnknownRootField(key: "extraDepth", value: String(repeating: "[", count: 63) + String(repeating: "]", count: 63)),
                "At-limit control: 63 nested arrays inside root object (total depth 64 == maxNestingDepth)."
            ),
            (
                "control-numeric-token-1024-exact.json",
                Self.buildValidV3WithRatingToken("9." + String(repeating: "0", count: 1_022)),
                "At-limit control: 1,024-byte exact integer rating token (9.000...0 == maxNumericTokenBytes)."
            ),
            (
                "control-unknown-key-8192.json",
                Self.wrapWithUnknownRootField(key: String(repeating: "k", count: 8_192), value: "1"),
                "At-limit control: 8,192-char unknown root key (== maxObjectKeyUTF16Units)."
            ),
            (
                "control-unknown-keys-4096.json",
                Self.wrapWithUnknownObjectKeys(count: 4_096),
                "At-limit control: 4,096 unknown root keys (== maxUnknownKeysPerObject)."
            ),
            (
                "control-unknown-values-1000.json",
                Self.wrapWithUnknownZeroArray(count: 1_000),
                "Within-limit control: 1,000 zeros inside unknown root array (well below maxSkippedUnknownValues = 1,000,000)."
            )
        ]

        var vectorRecords: [ParserDifferentialRecord] = []

        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "parser-diff") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let beforeDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let restore = BackupRestoreService(
                database: db,
                clock: { ConformanceHarnessSupport.restoreClock },
                timeZone: { ConformanceHarnessSupport.utcTimeZone }
            )

            // Verify all 5 differential vectors reject with exact code + zero DB mutation.
            for spec in m14DifferentialSpecs {
                #expect(spec.data.count == spec.expectedBytes, "Byte mismatch for \(spec.name)")
                let actualSHA = ConformanceHarnessSupport.sha256Hex(spec.data)
                #expect(actualSHA == spec.expectedSHA256, "SHA-256 mismatch for \(spec.name)")

                do {
                    _ = try await restore.prepareImport(data: spec.data)
                    Issue.record("Expected defensive rejection for \(spec.name)")
                } catch BackupRestoreFailure.inputRejected(let failure) {
                    #expect(failure.category == .malformedJSON)
                    #expect(failure.stage == .parse)
                    #expect(failure.code == spec.expectedCode)
                }

                if let diffOutDir {
                    try spec.data.write(to: diffOutDir.appendingPathComponent(spec.name), options: .atomic)
                }

                vectorRecords.append(ParserDifferentialRecord(
                    file: spec.name,
                    kind: "differential_vector",
                    byteCount: spec.data.count,
                    sha256: actualSHA,
                    defensiveBound: spec.limit,
                    swiftOutcome: "MALFORMED_JSON",
                    swiftDiagnosticCode: spec.expectedCode.rawValue,
                    androidOutcome: "PENDING_M1_5B_CORPUS_PROBE"
                ))
            }
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)

            // Verify every control fixture is ACCEPTED by Swift BackupRestoreService, restores cleanly into GRDB, and re-exports cleanly.
            for control in controlSpecs {
                let controlDB = try AppDatabase.makeDatabase(inMemory: true)
                let controlRestore = BackupRestoreService(
                    database: controlDB,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let controlExport = BackupExportService(
                    database: controlDB,
                    clock: { ConformanceHarnessSupport.exportClock }
                )

                let plan = try await controlRestore.prepareImport(data: control.data)
                #expect(!plan.requiresImportOnlyConfirmation)
                let outcome = try await controlRestore.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)
                let exported = try await controlExport.exportCanonicalV3()
                #expect(exported.data.count <= BackupLimits.maxEncodedBytes)

                let controlSHA = ConformanceHarnessSupport.sha256Hex(control.data)
                if let controlsOutDir {
                    try control.data.write(to: controlsOutDir.appendingPathComponent(control.name), options: .atomic)
                }

                vectorRecords.append(ParserDifferentialRecord(
                    file: "controls/\(control.name)",
                    kind: "valid_control",
                    byteCount: control.data.count,
                    sha256: controlSHA,
                    defensiveBound: control.description,
                    swiftOutcome: "ACCEPTED",
                    swiftDiagnosticCode: "NONE",
                    androidOutcome: "PENDING_M1_5B_CORPUS_PROBE"
                ))
            }
        }

        if let diffOutDir {
            try ConformanceHarnessSupport.writeJSONObject(
                vectorRecords,
                to: diffOutDir.appendingPathComponent("vectors.json")
            )
        }
    }

    // MARK: - Case Execution Helpers

    private func runExportableDatabaseCase(
        id: String,
        inputBytes: Data,
        expectLegacyDefaults: Bool,
        outputDir: URL?,
        outputFileName: String,
        exportClock: PortableInstant = ConformanceHarnessSupport.exportClock,
        verifyDB: @escaping @Sendable (Database) throws -> Void
    ) async throws -> ConfECaseRecord {
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-e-\(id)") { dbURL in
            let plan: PreparedBackupImportPlan
            do {
                let db = try AppDatabase.makeDatabase(at: dbURL)
                defer { try? db.close() }
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

                let restore = BackupRestoreService(
                    database: db,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                plan = try await restore.prepareImport(data: inputBytes)
                #expect(!plan.requiresImportOnlyConfirmation, "Expected exportable case for \(id)")
                #expect(plan.preview.normalizations.legacyPreferencesDefaulted == expectLegacyDefaults, "Legacy default mismatch on \(id)")

                let outcome = try await restore.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)
                try await db.read(verifyDB)
            }

            // Reopen from disk to prove durability before export.
            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            #expect(reopened.initialRecoveryOutcome == .clean)
            try await reopened.read(verifyDB)

            let exportService = BackupExportService(
                database: reopened,
                clock: { exportClock }
            )
            let exported = try await exportService.exportCanonicalV3()

            // Unconditional in-process semantic, canonical-wire, and round-trip verification (independent of BINGEE_CONFORMANCE_OUT_DIR).
            let wireDoc = try BackupWireDecoder.decode(exported.data)
            #expect(wireDoc.schemaVersion == .v3, "Expected canonical v3 wire output for \(id)")
            #expect(wireDoc.exportedAt == exportClock, "Expected exact export clock in wire output for \(id)")
            let legacySnapshot = try plan.snapshot
            let expectedCanonicalBytes = try BackupCodec.exportCanonicalV3(plan.snapshot, exportedAt: exportClock)
            #expect(exported.data == expectedCanonicalBytes, "Live DB export diverged from canonical snapshot export for \(id)")

            let reimportContext = RestoreValidationContext.make(
                restoreInstant: max(ConformanceHarnessSupport.restoreClock, exportClock),
                timeZone: ConformanceHarnessSupport.utcTimeZone
            )
            let reimported = try BackupCodec.importBackup(data: exported.data, context: reimportContext)
            #expect(reimported.sourceVersion == .v3, "Expected v3 on reimport for \(id)")
            #expect(reimported.exportedAt == exportClock, "Expected preserved exportClock for \(id)")
            #expect(!reimported.normalizations.hasAnyNormalization, "Exported v3 output was noncanonical for \(id): \(reimported.normalizations)")
            #expect(reimported.exportEligibility.isExportable, "Exported v3 output was not re-exportable for \(id)")
            #expect(reimported.media == legacySnapshot.media, "Portable media facts drifted for \(id)")
            #expect(reimported.seasons == legacySnapshot.seasons, "Portable season facts drifted for \(id)")
            #expect(reimported.episodes == legacySnapshot.episodes, "Portable episode facts drifted for \(id)")
            #expect(reimported.preferences == legacySnapshot.preferences, "Portable preferences drifted for \(id)")
            #expect(reimported.counts == legacySnapshot.counts, "Portable counts drifted for \(id)")
            #expect(reimported.favoriteCount == legacySnapshot.favoriteCount, "Favorite count drifted for \(id)")
            #expect(try BackupCodec.exportCanonicalV3(reimported, exportedAt: exportClock) == exported.data, "Second canonical cycle drifted for \(id)")

            if let outputDir {
                try exported.data.write(to: outputDir.appendingPathComponent(outputFileName), options: .atomic)
            }

            return ConfECaseRecord(
                id: id,
                inputBytes: inputBytes.count,
                inputSHA256: ConformanceHarnessSupport.sha256Hex(inputBytes),
                sourceVersion: plan.preview.sourceVersion.rawValue,
                importOnly: false,
                exportedBytes: exported.data.count,
                exportedSHA256: ConformanceHarnessSupport.sha256Hex(exported.data),
                blockingSummary: nil,
                reopenVerified: true
            )
        }
    }

    private func runImportOnlyDatabaseCase(
        id: String,
        inputBytes: Data,
        expectedBlockerDescription: String,
        verifyDB: @escaping @Sendable (Database, BackupExportEligibility) throws -> Void
    ) async throws -> ConfECaseRecord {
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-e-\(id)") { dbURL in
            let plan: PreparedBackupImportPlan
            do {
                let db = try AppDatabase.makeDatabase(at: dbURL)
                defer { try? db.close() }
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

                let restore = BackupRestoreService(
                    database: db,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                plan = try await restore.prepareImport(data: inputBytes)
                #expect(plan.requiresImportOnlyConfirmation, "Expected import-only confirmation for \(id)")
                let beforeDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
                let beforeState = try await db.coordinationState()

                // Standard confirmation without import-only acknowledgement MUST fail before mutating DB.
                await #expect(throws: BackupRestoreFailure.confirmationInvalid(
                    .importOnlyAcknowledgmentRequired(plan.preview.exportEligibility.blockingReasons)
                )) {
                    _ = try await restore.applyRestore(
                        plan: plan,
                        confirmation: .confirmReplaceAllPortableData(for: plan)
                    )
                }
                #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == beforeDump)
                #expect(try await db.coordinationState() == beforeState)

                // Explicit import-only confirmation succeeds.
                let outcome = try await restore.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableDataAllowingImportOnly(
                        for: plan,
                        acknowledgingReasons: plan.preview.exportEligibility.blockingReasons
                    )
                )
                #expect(outcome.didCommitDatabaseChanges)
            }

            // Reopen from disk and verify durable retention & dynamic export blocking.
            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            #expect(reopened.initialRecoveryOutcome == .clean)
            let exportService = BackupExportService(
                database: reopened,
                clock: { ConformanceHarnessSupport.exportClock }
            )
            let eligibility = try await exportService.evaluateExportEligibility()
            #expect(eligibility == plan.preview.exportEligibility)
            try await reopened.read { sqlDB in
                try verifyDB(sqlDB, eligibility)
            }
            do {
                _ = try await exportService.exportCanonicalV3()
                Issue.record("Expected blocked export for \(id)")
            } catch BackupOperationalExportError.blocked(let blocked) {
                #expect(blocked == eligibility)
            }

            return ConfECaseRecord(
                id: id,
                inputBytes: inputBytes.count,
                inputSHA256: ConformanceHarnessSupport.sha256Hex(inputBytes),
                sourceVersion: plan.preview.sourceVersion.rawValue,
                importOnly: true,
                exportedBytes: nil,
                exportedSHA256: nil,
                blockingSummary: expectedBlockerDescription,
                reopenVerified: true
            )
        }
    }

    // MARK: - Deterministic Fixture & Vector Builders

    private static func legacyV1WithExtensionsAndIgnoredV3Prefs() -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":1,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"701"},"externalRefs":[{"source":"TMDB","externalId":"701"}],"mediaType":"MOVIE","title":"V1 Extended Film","isFavorite":true,"favoriteAddedAt":"2026-06-01T10:00:00.123Z","runtimeMinutes":118,"genres":[{"name":"Action","source":"TMDB","genreId":28},{"name":"LegacyV1","source":null,"genreId":null}]},{"primaryRef":{"source":"TMDB","externalId":"701"},"externalRefs":[{"source":"TMDB","externalId":"701"}],"mediaType":"SERIES","title":"V1 Extended Series","genres":[]},{"primaryRef":{"source":"TMDB","externalId":"702"},"externalRefs":[{"source":"TMDB","externalId":"702"}],"mediaType":"MOVIE","title":"V1 Untyped Target"}],"seasons":[],"episodes":[],"library":[{"mediaRef":{"source":"TMDB","externalId":"701"},"mediaType":"SERIES","addedAt":"2026-06-01T09:00:00Z"},{"mediaRef":{"source":"TMDB","externalId":"702"},"addedAt":"2026-06-01T09:05:00Z"}],"movieProgress":[],"seriesProgress":[{"mediaRef":{"source":"TMDB","externalId":"701"},"completedAt":"2026-06-01T10:00:00Z","watchedDate":"2026-05-30"}],"abandonedSeries":[{"mediaRef":{"source":"TMDB","externalId":"701"}}],"episodeProgress":[],"ratings":[{"mediaRef":{"source":"TMDB","externalId":"701"},"mediaType":"MOVIE","rating":8,"ratedAt":"2026-06-01T10:00:00Z","updatedAt":"2026-06-01T10:00:00Z"},{"mediaRef":{"source":"TMDB","externalId":"702"},"rating":9,"ratedAt":"2026-06-01T10:00:00Z","updatedAt":"2026-06-01T10:00:00Z"}],"preferences":{"notificationLeadDays":7,"notifyMovieReleases":false,"notifySeasonPremieres":true,"notifyEpisodeAirings":false,"theme":"DARK","language":"ITALIAN","hideEpisodeSpoilers":true,"profileDisplayModes":{"watchedMovies":"GRID","watchedTvSeries":"GRID","watchLaterMovies":"GRID","watchLaterTvSeries":"GRID","favoritesMovies":"GRID","favoritesTvSeries":"GRID"}}}}
        """.utf8)
    }

    private static func legacyV2WithoutExtensionsMixedRefs() -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":2,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"801"},"externalRefs":[{"source":"TMDB","externalId":"801"}],"mediaType":"MOVIE","title":"V2 Collision Movie","genres":[]},{"primaryRef":{"source":"TMDB","externalId":"801"},"externalRefs":[{"source":"TMDB","externalId":"801"}],"mediaType":"SERIES","title":"V2 Collision Series","genres":[]},{"primaryRef":{"source":"TMDB","externalId":"802"},"externalRefs":[{"source":"TMDB","externalId":"802"}],"mediaType":"MOVIE","title":"V2 Unique Movie","genres":[{"name":"Comedy","source":"TMDB","genreId":35}]}],"seasons":[],"episodes":[],"library":[{"mediaRef":{"source":"TMDB","externalId":"801"},"mediaType":"MOVIE","addedAt":"2026-06-01T09:00:00Z"},{"mediaRef":{"source":"TMDB","externalId":"802"},"addedAt":"2026-06-01T09:05:00Z"}],"movieProgress":[],"episodeProgress":[],"ratings":[{"mediaRef":{"source":"TMDB","externalId":"801"},"mediaType":"SERIES","rating":7,"ratedAt":"2026-06-01T10:00:00Z","updatedAt":"2026-06-01T10:00:00Z"},{"mediaRef":{"source":"TMDB","externalId":"802"},"rating":8,"ratedAt":"2026-06-01T10:00:00Z","updatedAt":"2026-06-01T10:00:00Z"}],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":false,"notifyEpisodeAirings":true}}}
        """.utf8)
    }

    private static func legacyV2WithIgnoredV3Prefs() -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":2,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"810"},"externalRefs":[{"source":"TMDB","externalId":"810"}],"mediaType":"MOVIE","title":"V2 Prefs Ignored","isFavorite":true,"genres":[]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":0,"notifyMovieReleases":false,"notifySeasonPremieres":false,"notifyEpisodeAirings":false,"theme":"DARK","language":"ITALIAN","hideEpisodeSpoilers":true,"profileDisplayModes":{"watchedMovies":"GRID","watchedTvSeries":"GRID","watchLaterMovies":"GRID","watchLaterTvSeries":"GRID","favoritesMovies":"GRID","favoritesTvSeries":"GRID"}}}}
        """.utf8)
    }

    private static func buildLegacyV1Over100kEpisodes(episodeCount: Int) -> Data {
        var out = Data()
        out.reserveCapacity(episodeCount * 240 + 1024)
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":1,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"SERIES","title":"V1 Large Series"}],"seasons":[{"mediaRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"11"},"seasonNumber":1,"episodeCount":\(episodeCount)}],"episodes":[
        """.utf8)
        for i in 1...episodeCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"seasonRef\":{\"source\":\"TMDB\",\"externalId\":\"11\"},\"externalRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"episodeNumber\":\(i),\"title\":\"E\"}".utf8)
        }
        out.append(contentsOf: "],\"library\":[{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"1\"},\"addedAt\":\"2026-06-01T00:00:00Z\"}],\"movieProgress\":[],\"episodeProgress\":[".utf8)
        for i in 1...episodeCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"watchedAt\":\"2026-06-01T12:00:00.125001009Z\"}".utf8)
        }
        out.append(contentsOf: "],\"ratings\":[],\"preferences\":{\"notificationLeadDays\":1,\"notifyMovieReleases\":true,\"notifySeasonPremieres\":true,\"notifyEpisodeAirings\":true}}}".utf8)
        return out
    }

    private static func minimalValidV3Control() -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
    }

    private static func wrapWithUnknownRootField(key: String, value: String) -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","\(key)":\(value),"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
    }

    private static func wrapWithUnknownObjectKeys(count: Int) -> Data {
        var extra = ""
        extra.reserveCapacity(count * 12)
        for i in 0..<count {
            extra.append("\"u\(i)\":0,")
        }
        return Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z",\(extra)"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
    }

    private static func wrapWithUnknownZeroArray(count: Int) -> Data {
        var out = Data()
        out.reserveCapacity(count * 2 + 1024)
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","extraValues":[
        """.utf8)
        for i in 0..<count {
            if i > 0 { out.append(0x2C) }
            out.append(0x30)
        }
        out.append(contentsOf: """
        ],"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
        return out
    }

    private static func buildValidV3WithRatingToken(_ ratingToken: String) -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"T","genres":[]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[{"mediaRef":{"source":"TMDB","externalId":"1"},"mediaType":"MOVIE","rating":\(ratingToken),"ratedAt":"2026-06-01T00:00:00Z","updatedAt":"2026-06-01T00:00:00Z"}],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
    }

}

private struct ConfOutcomesManifest: Decodable {
    let cases: [Entry]
    struct Entry: Decodable {
        let fixture: String
        let expected: String
        let byteCount: Int
        let sha256: String
    }
}

private struct ConfECaseRecord: Encodable {
    let id: String
    let inputBytes: Int
    let inputSHA256: String
    let sourceVersion: Int
    let importOnly: Bool
    let exportedBytes: Int?
    let exportedSHA256: String?
    let blockingSummary: String?
    let reopenVerified: Bool
}

private struct ConfFRejectedCaseRecord: Encodable {
    let fixture: String
    let byteCount: Int
    let sha256: String
    let androidPinnedExpected: String
    let swiftObservedCategory: String
    let swiftObservedCode: String
    let zeroDatabaseMutationVerified: Bool
}

private struct ParserDifferentialRecord: Encodable {
    let file: String
    let kind: String
    let byteCount: Int
    let sha256: String
    let defensiveBound: String
    let swiftOutcome: String
    let swiftDiagnosticCode: String
    let androidOutcome: String
}
