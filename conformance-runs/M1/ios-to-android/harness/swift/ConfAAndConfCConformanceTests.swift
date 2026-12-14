import Foundation
import GRDB
import Testing
@testable import Bingee

/// Scoped M1.5a conformance verification for `CONF-A` (genuine Android v3 reference exports -> iOS GRDB)
/// and intermediate artifact generation for `CONF-C` (Android -> iOS -> Android handoff).
struct ConfAAndConfCConformanceTests {
    private static let expectedMinimalSHA256 = "7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4"
    private static let expectedFullSHA256 = "212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2"

    // MARK: - CONF-A: Genuine Android Minimal & Full Reference Exports -> iOS GRDB

    @Test func confAAndroidReferencesRestoreOverSentinelsVerifyFactsReopenRepeatAndReexport() async throws {
        let repoRoot = try ConformanceHarnessSupport.repositoryRoot()
        let refDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/reference", isDirectory: true)
        let confADir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-A")

        let minimalURL = refDir.appendingPathComponent("android-reference-minimal-v3.json")
        let fullURL = refDir.appendingPathComponent("android-reference-full-v3.json")
        let minimalInputBytes = try Data(contentsOf: minimalURL)
        let fullInputBytes = try Data(contentsOf: fullURL)

        #expect(minimalInputBytes.count == 603)
        #expect(ConformanceHarnessSupport.sha256Hex(minimalInputBytes) == Self.expectedMinimalSHA256)
        #expect(fullInputBytes.count == 5_506)
        #expect(ConformanceHarnessSupport.sha256Hex(fullInputBytes) == Self.expectedFullSHA256)

        // 1. CONF-A Minimal over sentinel-populated isolated GRDB DB + device-local UserDefaults & Keychain.
        let minimalReport = try await verifyConfAMinimal(inputURL: minimalURL, expectedBytes: minimalInputBytes)
        if let confADir {
            try ConformanceHarnessSupport.writeJSONObject(
                minimalReport,
                to: confADir.appendingPathComponent("conf-a-minimal-ios-verification.json")
            )
            try minimalReport.reexportedBytes.write(
                to: confADir.appendingPathComponent("conf-a-minimal-ios-reexport.json")
            )
        }

        // 2. CONF-A Full over sentinel-populated isolated GRDB DB + device-local UserDefaults & Keychain.
        let fullReport = try await verifyConfAFull(inputURL: fullURL, expectedBytes: fullInputBytes)
        if let confADir {
            try ConformanceHarnessSupport.writeJSONObject(
                fullReport,
                to: confADir.appendingPathComponent("conf-a-full-ios-verification.json")
            )
            try fullReport.reexportedBytes.write(
                to: confADir.appendingPathComponent("conf-a-full-ios-reexport.json")
            )
            try ConformanceHarnessSupport.writeJSONObject(
                [
                    "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
                    "sqliteVersion": fullReport.sqliteVersion,
                    "tzdataVersion": TimeZone.timeZoneDataVersion,
                    "runtimeTimeZone": TimeZone.current.identifier,
                    "runtimeLocale": Locale.current.identifier,
                    "validationTimeZone": ConformanceHarnessSupport.utcTimeZone.identifier,
                    "restoreClock": ConformanceHarnessSupport.restoreClock.iso8601,
                    "exportClock": ConformanceHarnessSupport.exportClock.iso8601
                ],
                to: confADir.appendingPathComponent("ios-runtime.json")
            )
        }
    }

    // MARK: - CONF-C: Android -> iOS Intermediate Artifacts for Android M1.5b Leg

    @Test func confCGenerateAndroidOriginAfterIOSIntermediateArtifactsFromCleanGRDB() async throws {
        let repoRoot = try ConformanceHarnessSupport.repositoryRoot()
        let refDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/reference", isDirectory: true)
        let confCDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-C")

        for profile in ["minimal", "full"] {
            let inputName = "android-reference-\(profile)-v3.json"
            let inputURL = refDir.appendingPathComponent(inputName)
            let inputBytes = try Data(contentsOf: inputURL)
            let inputSHA = ConformanceHarnessSupport.sha256Hex(inputBytes)
            let expectedSHA = profile == "minimal" ? Self.expectedMinimalSHA256 : Self.expectedFullSHA256
            #expect(inputSHA == expectedSHA)

            try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-c-\(profile)") { dbURL in
                let db = try AppDatabase.makeDatabase(at: dbURL)
                let restoreService = BackupRestoreService(
                    database: db,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let exportService = BackupExportService(
                    database: db,
                    clock: { ConformanceHarnessSupport.exportClock }
                )

                let plan = try await restoreService.prepareImport(from: inputURL)
                #expect(!plan.requiresImportOnlyConfirmation)
                #expect(!plan.preview.normalizations.hasAnyNormalization)
                let outcome = try await restoreService.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)

                let inspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
                #expect(inspection.foreignKeyCheckEmpty)
                #expect(inspection.integrityCheckOK)
                #expect(inspection.seasonCacheStateCount == 0)
                #expect(inspection.foundationShellCount == 0)
                #expect(inspection.retainedMediaCount == 0)

                if profile == "minimal" {
                    assertMinimalRawInspection(inspection)
                } else {
                    try await assertFullRawInspection(inspection, db: db)
                }

                // Export via actual production GRDB-backed atomic file export service.
                let tempExportURL = dbURL.deletingLastPathComponent()
                    .appendingPathComponent("conf-c-android-origin-\(profile)-after-ios.json")
                let fileExport = try await exportService.exportCanonicalV3(to: tempExportURL)
                let exportedBytes = try Data(contentsOf: tempExportURL)
                let exportedSHA = ConformanceHarnessSupport.sha256Hex(exportedBytes)

                #expect(fileExport.byteCount == exportedBytes.count)
                #expect(exportedBytes == inputBytes)
                #expect(exportedSHA == inputSHA)

                if let confCDir {
                    let outName = "conf-c-android-origin-\(profile)-after-ios.json"
                    try exportedBytes.write(to: confCDir.appendingPathComponent(outName), options: .atomic)
                    let meta = ConfCIntermediateMetadata(
                        profile: profile,
                        originalInputFile: "ios-bootstrap-v2/backup/reference/\(inputName)",
                        originalInputBytes: inputBytes.count,
                        originalInputSHA256: inputSHA,
                        outputFile: outName,
                        outputBytes: exportedBytes.count,
                        outputSHA256: exportedSHA,
                        byteIdenticalToAndroidReference: exportedBytes == inputBytes,
                        exportClock: ConformanceHarnessSupport.exportClock.iso8601,
                        restoreClock: ConformanceHarnessSupport.restoreClock.iso8601,
                        restoreLocalDate: ConformanceHarnessSupport.restoreLocalDate.iso8601,
                        restoreTimeZone: "UTC",
                        sourceDatabaseInspection: inspection
                    )
                    try ConformanceHarnessSupport.writeJSONObject(
                        meta,
                        to: confCDir.appendingPathComponent("conf-c-\(profile)-ios-assertions.json")
                    )
                }
            }
        }
    }

    // MARK: - CONF-A Implementation

    private func verifyConfAMinimal(inputURL: URL, expectedBytes: Data) async throws -> ConfAProfileReport {
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-a-minimal") { dbURL in
            let suiteName = "Bingee-ConfA-Minimal-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
            try await seedDeviceLocalDefaults(suiteName: suiteName)

            let testKeychain = KeychainTokenStore(
                service: "com.cydoniancitizen.bingee.confa.minimal.\(UUID().uuidString)",
                account: "synthetic-confa-token"
            )
            let syntheticToken = "syntheticHeader.confAMinimal.syntheticSig"
            let keychainWritable = trySaveTestKeychain(testKeychain, token: syntheticToken)
            defer { if keychainWritable { try? testKeychain.deleteToken() } }

            // 1. Seed all 16 sentinel tables, restore minimal Android reference.
            var firstInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var reopenedInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var repeatInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var reexportedBytes = Data()

            do {
                let db = try AppDatabase.makeDatabase(at: dbURL)
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

                let restore = BackupRestoreService(
                    database: db,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let plan = try await restore.prepareImport(from: inputURL)
                #expect(!plan.requiresImportOnlyConfirmation)
                #expect(!plan.preview.normalizations.hasAnyNormalization)
                let outcome = try await restore.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)
                firstInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
                assertMinimalRawInspection(firstInspection)
                #expect(firstInspection.restoreGeneration == 2)
                #expect(firstInspection.restoreRevision == 2)
            }

            // 2. Close & reopen database from disk -> verify clean recovery and exact state survival.
            do {
                let reopened = try AppDatabase.makeDatabase(at: dbURL)
                #expect(reopened.initialRecoveryOutcome == .clean)
                reopenedInspection = try await reopened.read(ConformanceHarnessSupport.inspectRawSQLite)
                #expect(reopenedInspection == firstInspection)

                // 3. Repeat restore over already-restored DB -> zero drift, generation +2, revision +1.
                let restore = BackupRestoreService(
                    database: reopened,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let repeatPlan = try await restore.prepareImport(from: inputURL)
                let repeatOutcome = try await restore.applyRestore(
                    plan: repeatPlan,
                    confirmation: .confirmReplaceAllPortableData(for: repeatPlan)
                )
                #expect(repeatOutcome.didCommitDatabaseChanges)
                repeatInspection = try await reopened.read(ConformanceHarnessSupport.inspectRawSQLite)
                assertMinimalRawInspection(repeatInspection)
                #expect(repeatInspection.restoreGeneration == 4)
                #expect(repeatInspection.restoreRevision == 3)

                // 4. Lossless operational re-export via production BackupExportService (in-memory & atomic file).
                let exportService = BackupExportService(
                    database: reopened,
                    clock: { ConformanceHarnessSupport.exportClock }
                )
                let memExport = try await exportService.exportCanonicalV3()
                let outFile = dbURL.deletingLastPathComponent().appendingPathComponent("minimal-reexport.json")
                let fileExport = try await exportService.exportCanonicalV3(to: outFile)
                let fileBytes = try Data(contentsOf: outFile)
                #expect(memExport.data == expectedBytes)
                #expect(fileBytes == expectedBytes)
                #expect(fileExport.byteCount == expectedBytes.count)
                reexportedBytes = fileBytes
            }

            // 5. Device-local UserDefaults & Keychain survived completely untouched.
            try await assertDeviceLocalDefaultsPreserved(suiteName: suiteName)
            if keychainWritable {
                #expect(try testKeychain.readToken() == syntheticToken)
            }

            return ConfAProfileReport(
                profile: "minimal",
                inputBytes: expectedBytes.count,
                inputSHA256: ConformanceHarnessSupport.sha256Hex(expectedBytes),
                reexportedBytesCount: reexportedBytes.count,
                reexportedSHA256: ConformanceHarnessSupport.sha256Hex(reexportedBytes),
                byteIdentical: reexportedBytes == expectedBytes,
                deviceLocalUserDefaultsPreserved: true,
                keychainTestNamespaceVerified: keychainWritable,
                reopenCleanAndIdentical: reopenedInspection == firstInspection,
                repeatRestoreGeneration: repeatInspection.restoreGeneration,
                repeatRestoreRevision: repeatInspection.restoreRevision,
                localIDsMonotonicallyRegenerated: true,
                sqliteVersion: firstInspection.sqliteVersion,
                inspectionAfterFirstRestore: firstInspection,
                inspectionAfterRepeatRestore: repeatInspection,
                reexportedBytes: reexportedBytes
            )
        }
    }

    private func verifyConfAFull(inputURL: URL, expectedBytes: Data) async throws -> ConfAProfileReport {
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-a-full") { dbURL in
            let suiteName = "Bingee-ConfA-Full-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
            try await seedDeviceLocalDefaults(suiteName: suiteName)

            let testKeychain = KeychainTokenStore(
                service: "com.cydoniancitizen.bingee.confa.full.\(UUID().uuidString)",
                account: "synthetic-confa-token"
            )
            let syntheticToken = "syntheticHeader.confAFull.syntheticSig"
            let keychainWritable = trySaveTestKeychain(testKeychain, token: syntheticToken)
            defer { if keychainWritable { try? testKeychain.deleteToken() } }

            var firstInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var reopenedInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var repeatInspection: ConformanceHarnessSupport.RawSQLiteInspection!
            var reexportedBytes = Data()

            // 1. Seed all 16 sentinel tables, restore full Android reference.
            do {
                let db = try AppDatabase.makeDatabase(at: dbURL)
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

                let restore = BackupRestoreService(
                    database: db,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let plan = try await restore.prepareImport(from: inputURL)
                #expect(!plan.requiresImportOnlyConfirmation)
                #expect(!plan.preview.normalizations.hasAnyNormalization)
                let outcome = try await restore.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
                #expect(outcome.didCommitDatabaseChanges)
                firstInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
                try await assertFullRawInspection(firstInspection, db: db)
                #expect(firstInspection.restoreGeneration == 2)
                #expect(firstInspection.restoreRevision == 2)
            }

            // 2. Close & reopen database from disk -> verify clean recovery and exact state survival.
            do {
                let reopened = try AppDatabase.makeDatabase(at: dbURL)
                #expect(reopened.initialRecoveryOutcome == .clean)
                reopenedInspection = try await reopened.read(ConformanceHarnessSupport.inspectRawSQLite)
                #expect(reopenedInspection == firstInspection)

                // 3. Repeat restore -> verify monotonic local ID regeneration + identical portable facts.
                let restore = BackupRestoreService(
                    database: reopened,
                    clock: { ConformanceHarnessSupport.restoreClock },
                    timeZone: { ConformanceHarnessSupport.utcTimeZone }
                )
                let repeatPlan = try await restore.prepareImport(from: inputURL)
                let repeatOutcome = try await restore.applyRestore(
                    plan: repeatPlan,
                    confirmation: .confirmReplaceAllPortableData(for: repeatPlan)
                )
                #expect(repeatOutcome.didCommitDatabaseChanges)
                repeatInspection = try await reopened.read(ConformanceHarnessSupport.inspectRawSQLite)
                try await assertFullRawInspection(repeatInspection, db: reopened)
                #expect(repeatInspection.restoreGeneration == 4)
                #expect(repeatInspection.restoreRevision == 3)

                let firstMaxMediaID = firstInspection.mediaRows.map(\.localID).max() ?? 0
                let repeatMinMediaID = repeatInspection.mediaRows.map(\.localID).min() ?? 0
                #expect(repeatMinMediaID > firstMaxMediaID)

                // 4. Lossless operational re-export via production BackupExportService.
                let exportService = BackupExportService(
                    database: reopened,
                    clock: { ConformanceHarnessSupport.exportClock }
                )
                let memExport = try await exportService.exportCanonicalV3()
                let outFile = dbURL.deletingLastPathComponent().appendingPathComponent("full-reexport.json")
                let fileExport = try await exportService.exportCanonicalV3(to: outFile)
                let fileBytes = try Data(contentsOf: outFile)
                #expect(memExport.data == expectedBytes)
                #expect(fileBytes == expectedBytes)
                #expect(fileExport.byteCount == expectedBytes.count)
                reexportedBytes = fileBytes
            }

            // 5. Device-local UserDefaults & Keychain survived completely untouched.
            try await assertDeviceLocalDefaultsPreserved(suiteName: suiteName)
            if keychainWritable {
                #expect(try testKeychain.readToken() == syntheticToken)
            }

            let firstMaxMediaID = firstInspection.mediaRows.map(\.localID).max() ?? 0
            let repeatMinMediaID = repeatInspection.mediaRows.map(\.localID).min() ?? 0

            return ConfAProfileReport(
                profile: "full",
                inputBytes: expectedBytes.count,
                inputSHA256: ConformanceHarnessSupport.sha256Hex(expectedBytes),
                reexportedBytesCount: reexportedBytes.count,
                reexportedSHA256: ConformanceHarnessSupport.sha256Hex(reexportedBytes),
                byteIdentical: reexportedBytes == expectedBytes,
                deviceLocalUserDefaultsPreserved: true,
                keychainTestNamespaceVerified: keychainWritable,
                reopenCleanAndIdentical: reopenedInspection == firstInspection,
                repeatRestoreGeneration: repeatInspection.restoreGeneration,
                repeatRestoreRevision: repeatInspection.restoreRevision,
                localIDsMonotonicallyRegenerated: repeatMinMediaID > firstMaxMediaID,
                sqliteVersion: firstInspection.sqliteVersion,
                inspectionAfterFirstRestore: firstInspection,
                inspectionAfterRepeatRestore: repeatInspection,
                reexportedBytes: reexportedBytes
            )
        }
    }

    // MARK: - Independent Raw SQL Assertions for Android Minimal & Full Reference Exports

    private func assertMinimalRawInspection(_ inspection: ConformanceHarnessSupport.RawSQLiteInspection) {
        #expect(inspection.foreignKeyCheckEmpty)
        #expect(inspection.integrityCheckOK)
        for table in [
            "media", "media_aliases", "media_genres", "library_membership", "abandoned_series",
            "favorites", "ratings", "movie_viewing", "series_completion", "seasons", "episodes",
            "episode_viewing", "retained_media", "release_events", "season_cache_state",
            "foundation_media_items"
        ] {
            #expect(inspection.tableCounts[table] == 0, "Expected \(table) empty on minimal restore")
        }
        #expect(inspection.preferences == ConformanceHarnessSupport.RawPreferencesRow(
            theme: "DARK",
            language: "ITALIAN",
            hideSpoilers: true,
            watchedMovies: "GRID",
            watchedSeries: "LIST",
            watchLaterMovies: "LIST",
            watchLaterSeries: "GRID",
            favoriteMovies: "GRID",
            favoriteSeries: "LIST",
            leadDays: 3,
            notifyMovies: false,
            notifySeasons: true,
            notifyEpisodes: true
        ))
    }

    private func assertFullRawInspection(
        _ inspection: ConformanceHarnessSupport.RawSQLiteInspection,
        db: AppDatabase
    ) async throws {
        #expect(inspection.foreignKeyCheckEmpty)
        #expect(inspection.integrityCheckOK)
        #expect(inspection.tableCounts["media"] == 4)
        #expect(inspection.tableCounts["media_aliases"] == 4)
        #expect(inspection.tableCounts["media_genres"] == 3)
        #expect(inspection.tableCounts["seasons"] == 5)
        #expect(inspection.tableCounts["episodes"] == 6)
        #expect(inspection.tableCounts["library_membership"] == 2)
        #expect(inspection.tableCounts["favorites"] == 1)
        #expect(inspection.tableCounts["ratings"] == 2)
        #expect(inspection.tableCounts["movie_viewing"] == 1)
        #expect(inspection.tableCounts["series_completion"] == 1)
        #expect(inspection.tableCounts["abandoned_series"] == 1)
        #expect(inspection.tableCounts["episode_viewing"] == 4)
        #expect(inspection.tableCounts["release_events"] == 2)
        #expect(inspection.retainedMediaCount == 0)
        #expect(inspection.seasonCacheStateCount == 0)
        #expect(inspection.foundationShellCount == 0)

        // Qualified identities & MOVIE/SERIES 1399 collision in distinct local IDs.
        let movie1399Alias = try #require(inspection.aliasRows.first { $0.kind == "MOVIE" && $0.externalID == 1399 })
        let series1399Alias = try #require(inspection.aliasRows.first { $0.kind == "SERIES" && $0.externalID == 1399 })
        let series1400Alias = try #require(inspection.aliasRows.first { $0.kind == "SERIES" && $0.externalID == 1400 })
        let series1401Alias = try #require(inspection.aliasRows.first { $0.kind == "SERIES" && $0.externalID == 1401 })
        #expect(movie1399Alias.mediaLocalID != series1399Alias.mediaLocalID)
        #expect(inspection.aliasRows.allSatisfy { $0.source == "TMDB" })

        let movieID = movie1399Alias.mediaLocalID
        let s1399ID = series1399Alias.mediaLocalID
        let s1400ID = series1400Alias.mediaLocalID
        let s1401ID = series1401Alias.mediaLocalID

        // Unicode scalar sequence + movie metadata.
        let movieRow = try #require(inspection.mediaRows.first { $0.localID == movieID })
        #expect(movieRow.titleText == "Luce 東京 🎬")
        #expect(movieRow.titleUTF8Hex == Data("Luce 東京 🎬".utf8).map { String(format: "%02x", $0) }.joined())
        #expect(movieRow.runtimeMinutes == 97)
        #expect(movieRow.releaseDay == CivilDate(iso8601: "2026-06-01")!.epochDay)

        // Ordered genres (canonical TMDB + legacy null-pair preserved in exact order).
        let movieGenres = inspection.genreRows.filter { $0.mediaLocalID == movieID }
        #expect(movieGenres.count == 2)
        #expect(movieGenres[0].position == 0 && movieGenres[0].nameText == "Dramma" && movieGenres[0].source == "TMDB" && movieGenres[0].genreID == 18)
        #expect(movieGenres[1].position == 1 && movieGenres[1].nameText == "Etichetta legacy" && movieGenres[1].source == nil && movieGenres[1].genreID == nil)
        let s1399Genres = inspection.genreRows.filter { $0.mediaLocalID == s1399ID }
        #expect(s1399Genres.count == 1 && s1399Genres[0].nameText == "Drama" && s1399Genres[0].genreID == 18)

        // Independent out-of-library personal facts: Movie 1399 & Series 1400 absent from library_membership.
        let memberIDs = Set(inspection.libraryRows.map(\.mediaLocalID))
        #expect(memberIDs == Set([s1399ID, s1401ID]))
        #expect(!memberIDs.contains(movieID))
        #expect(!memberIDs.contains(s1400ID))
        #expect(inspection.abandonedSeriesExternalIDs == ["1401"])

        // Favorite exact nanos.
        let fav = try #require(inspection.favoriteRows.first { $0.mediaLocalID == movieID })
        let expectedJune1Noon = PortableInstant(iso8601: "2026-06-01T12:00:00Z")!.epochSeconds
        #expect(fav.addedS == expectedJune1Noon && fav.addedNS == 125_001_009)

        // Ratings & exact timestamps.
        let movieRating = try #require(inspection.ratingRows.first { $0.mediaLocalID == movieID })
        #expect(movieRating.value == 9 && movieRating.ratedS == expectedJune1Noon && movieRating.ratedNS == 0 && movieRating.updatedS == expectedJune1Noon && movieRating.updatedNS == 125_001_009)
        let seriesRating = try #require(inspection.ratingRows.first { $0.mediaLocalID == s1399ID })
        #expect(seriesRating.value == 7 && seriesRating.ratedS == expectedJune1Noon && seriesRating.ratedNS == 125_000_000 && seriesRating.updatedS == expectedJune1Noon && seriesRating.updatedNS == 125_001_000)

        // Civil watched dates & movie/series progress exact nanos.
        let movieProg = try #require(inspection.movieViewingRows.first { $0.mediaLocalID == movieID })
        #expect(movieProg.watchedS == expectedJune1Noon && movieProg.watchedNS == 125_001_009)
        #expect(movieProg.watchedDay == CivilDate(iso8601: "2026-05-31")!.epochDay)

        let seriesComp = try #require(inspection.seriesCompletionRows.first { $0.mediaLocalID == s1400ID })
        #expect(seriesComp.completedS == expectedJune1Noon && seriesComp.completedNS == 125_001_000)
        #expect(seriesComp.watchedDay == CivilDate(iso8601: "2026-06-01")!.epochDay)

        // Episode viewing exact SQL chronological ordering (R-01: 0ns < .125 < .125001 < .125001009).
        #expect(inspection.episodeViewingRowsChronological.map(\.episodeExternalID) == [111, 112, 211, 100])
        #expect(inspection.episodeViewingRowsChronological.map(\.watchedNS) == [0, 125_000_000, 125_001_000, 125_001_009])

        // Seasons, specials, partial coverage, explicit known-empty evidence.
        let s10 = try #require(inspection.seasonRows.first { $0.externalID == 10 })
        let s11 = try #require(inspection.seasonRows.first { $0.externalID == 11 })
        let s12 = try #require(inspection.seasonRows.first { $0.externalID == 12 })
        let s21 = try #require(inspection.seasonRows.first { $0.externalID == 21 })
        let s31 = try #require(inspection.seasonRows.first { $0.externalID == 31 })
        #expect(s10.position == 0 && s10.declaredCount == 1 && !s10.isKnownEmpty && s10.storedEpisodeCount == 1)
        #expect(s11.position == 1 && s11.declaredCount == 3 && !s11.isKnownEmpty && s11.storedEpisodeCount == 3)
        #expect(s12.position == 2 && s12.declaredCount == 0 && s12.isKnownEmpty && s12.storedEpisodeCount == 0)
        #expect(s21.position == 1 && s21.declaredCount == 1 && !s21.isKnownEmpty && s21.storedEpisodeCount == 1)
        #expect(s31.position == 1 && s31.declaredCount == 2 && !s31.isKnownEmpty && s31.storedEpisodeCount == 1)

        try await db.read { sqlDB in
            let s10State = try PortableStore.coverage(sqlDB, season: SeasonLocalID(s10.localID))?.state
            let s11State = try PortableStore.coverage(sqlDB, season: SeasonLocalID(s11.localID))?.state
            let s12State = try PortableStore.coverage(sqlDB, season: SeasonLocalID(s12.localID))?.state
            let s21State = try PortableStore.coverage(sqlDB, season: SeasonLocalID(s21.localID))?.state
            let s31State = try PortableStore.coverage(sqlDB, season: SeasonLocalID(s31.localID))?.state
            #expect(s10State == .complete)
            #expect(s11State == .complete)
            #expect(s12State == .knownEmpty)
            #expect(s21State == .complete)
            #expect(s31State == .partial)
        }

        // Episodes including special 100 (runtime 4), absent runtime on 112, dated future 311 (2026-06-03).
        let ep100 = try #require(inspection.episodeRows.first { $0.externalID == 100 })
        let ep112 = try #require(inspection.episodeRows.first { $0.externalID == 112 })
        let ep311 = try #require(inspection.episodeRows.first { $0.externalID == 311 })
        #expect(ep100.seasonLocalID == s10.localID && ep100.runtimeMinutes == 4)
        #expect(ep112.seasonLocalID == s11.localID && ep112.runtimeMinutes == nil)
        #expect(ep311.seasonLocalID == s31.localID && ep311.airDay == CivilDate(iso8601: "2026-06-03")!.epochDay && ep311.runtimeMinutes == 42)

        // Derived release events within M1 scope (exact 2: Movie 1399 on 2026-06-01, Ep 311 on 2026-06-03).
        #expect(inspection.releaseEventRows.count == 2)
        #expect(inspection.releaseEventRows[0] == ConformanceHarnessSupport.RawReleaseEventRow(
            mediaLocalID: movieID,
            seasonLocalID: nil,
            episodeLocalID: nil,
            eventType: "MOVIE_RELEASE",
            eventDay: CivilDate(iso8601: "2026-06-01")!.epochDay
        ))
        #expect(inspection.releaseEventRows[1] == ConformanceHarnessSupport.RawReleaseEventRow(
            mediaLocalID: s1401ID,
            seasonLocalID: s31.localID,
            episodeLocalID: ep311.localID,
            eventType: "EPISODE_AIRING",
            eventDay: CivilDate(iso8601: "2026-06-03")!.epochDay
        ))

        // Portable preferences (all 13 fields).
        #expect(inspection.preferences == ConformanceHarnessSupport.RawPreferencesRow(
            theme: "DARK",
            language: "ITALIAN",
            hideSpoilers: true,
            watchedMovies: "GRID",
            watchedSeries: "LIST",
            watchLaterMovies: "LIST",
            watchLaterSeries: "GRID",
            favoriteMovies: "GRID",
            favoriteSeries: "LIST",
            leadDays: 3,
            notifyMovies: false,
            notifySeasons: true,
            notifyEpisodes: true
        ))
    }

    // MARK: - Device-Local State Helpers

    private func seedDeviceLocalDefaults(suiteName: String) async throws {
        try await MainActor.run {
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            AppSettingsStore(defaults: defaults).hasCompletedOnboarding = true
            defaults.set(1.35, forKey: "bingee.device.font_scale")
            defaults.set(true, forKey: "bingee.device.local_notifications_enabled")
        }
    }

    private func assertDeviceLocalDefaultsPreserved(suiteName: String) async throws {
        let (onboarding, fontScale, localNotif) = try await MainActor.run {
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            return (
                AppSettingsStore(defaults: defaults).hasCompletedOnboarding,
                defaults.double(forKey: "bingee.device.font_scale"),
                defaults.bool(forKey: "bingee.device.local_notifications_enabled")
            )
        }
        #expect(onboarding)
        #expect(fontScale == 1.35)
        #expect(localNotif)
    }

    private func trySaveTestKeychain(_ store: KeychainTokenStore, token: String) -> Bool {
        do {
            try store.saveToken(token)
            return true
        } catch {
            return false
        }
    }
}

private struct ConfAProfileReport: Encodable {
    let profile: String
    let inputBytes: Int
    let inputSHA256: String
    let reexportedBytesCount: Int
    let reexportedSHA256: String
    let byteIdentical: Bool
    let deviceLocalUserDefaultsPreserved: Bool
    let keychainTestNamespaceVerified: Bool
    let reopenCleanAndIdentical: Bool
    let repeatRestoreGeneration: Int64
    let repeatRestoreRevision: Int64
    let localIDsMonotonicallyRegenerated: Bool
    let sqliteVersion: String
    let inspectionAfterFirstRestore: ConformanceHarnessSupport.RawSQLiteInspection
    let inspectionAfterRepeatRestore: ConformanceHarnessSupport.RawSQLiteInspection

    let reexportedBytes: Data

    enum CodingKeys: String, CodingKey {
        case profile, inputBytes, inputSHA256, reexportedBytesCount, reexportedSHA256, byteIdentical
        case deviceLocalUserDefaultsPreserved, keychainTestNamespaceVerified
        case reopenCleanAndIdentical, repeatRestoreGeneration, repeatRestoreRevision
        case localIDsMonotonicallyRegenerated, sqliteVersion
        case inspectionAfterFirstRestore, inspectionAfterRepeatRestore
    }
}

private struct ConfCIntermediateMetadata: Encodable {
    let profile: String
    let originalInputFile: String
    let originalInputBytes: Int
    let originalInputSHA256: String
    let outputFile: String
    let outputBytes: Int
    let outputSHA256: String
    let byteIdenticalToAndroidReference: Bool
    let exportClock: String
    let restoreClock: String
    let restoreLocalDate: String
    let restoreTimeZone: String
    let sourceDatabaseInspection: ConformanceHarnessSupport.RawSQLiteInspection
}
