import Foundation
import GRDB
import Testing
@testable import Bingee

/// Test-only Swift conformance harness that seeds genuine iOS-origin GRDB databases directly
/// through production persistence APIs (independently of the Android backup reader and without
/// manual JSON construction), verifies committed SQLite facts, and exports canonical v3 backups
/// through the production `BackupExportService`.
///
/// Limitation explicitly documented per M1.5a Section 4:
/// Full M2 domain mutation use cases (e.g., high-level `RatingService` / `LibraryTrackingService`)
/// are not yet implemented in M1. This harness therefore seeds persistence through existing M1.2
/// transactional GRDB primitives (`AppDatabase.write`, `PortableStore.insertMedia`,
/// `PortableStore.insertMediaFacts`, `PortableStore.insertSeason`, `PortableStore.insertEpisode`,
/// `PortableStore.insertEpisodeViewing`, `PortableStore.setPreferences`) and performs subsequent
/// rating edits inside a separate `AppDatabase.write` transaction updating `ratings`.
struct IOSOriginExportHarnessTests {
    // MARK: - Genuine iOS-Origin Minimal Export

    @Test func generateAndVerifyGenuineIOSOriginMinimalExport() async throws {
        let confBDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-B")

        let expectedPrefs = PortablePreferences(
            theme: .light,
            language: .english,
            hideEpisodeSpoilers: true,
            displayModes: .init(
                watchedMovies: .grid,
                watchedTvSeries: .grid,
                watchLaterMovies: .list,
                watchLaterTvSeries: .grid,
                favoritesMovies: .list,
                favoritesTvSeries: .grid
            ),
            notificationLeadDays: .seven,
            notifyMovieReleases: false,
            notifySeasonPremieres: true,
            notifyEpisodeAirings: false
        )

        var exportedBytes = Data()
        var sourceInspection: ConformanceHarnessSupport.RawSQLiteInspection!
        var restoredInspection: ConformanceHarnessSupport.RawSQLiteInspection!

        // 1. Seed actual GRDB database independently of backup reader, verify committed DB, export via BackupExportService.
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "ios-origin-minimal-src") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write { sqlDB in
                try PortableStore.setPreferences(sqlDB, expectedPrefs)
            }

            sourceInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            assertMinimalSourceFacts(sourceInspection)

            let exportService = BackupExportService(
                database: db,
                clock: { ConformanceHarnessSupport.exportClock }
            )
            let eligibility = try await exportService.evaluateExportEligibility()
            #expect(eligibility.isExportable)

            let outURL = dbURL.deletingLastPathComponent().appendingPathComponent("ios-origin-minimal-v3.json")
            let fileResult = try await exportService.exportCanonicalV3(to: outURL)
            exportedBytes = try Data(contentsOf: outURL)
            #expect(fileResult.byteCount == exportedBytes.count)
            #expect(fileResult.exportedAt == ConformanceHarnessSupport.exportClock)
            #expect(fileResult.counts == PortableStore.PortableRecordCounts(
                media: 0, seasons: 0, episodes: 0, library: 0, movieProgress: 0,
                seriesProgress: 0, abandonedSeries: 0, episodeProgress: 0, ratings: 0
            ))
        }

        // 2. Independently verify the generated export restores cleanly over sentinels with zero normalizations & zero drift.
        #expect(exportedBytes.count == 605)
        #expect(ConformanceHarnessSupport.sha256Hex(exportedBytes) == "c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e")
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "ios-origin-minimal-verify") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

            let restoreService = BackupRestoreService(
                database: db,
                clock: { ConformanceHarnessSupport.restoreClock },
                timeZone: { ConformanceHarnessSupport.utcTimeZone }
            )
            let exportService = BackupExportService(
                database: db,
                clock: { ConformanceHarnessSupport.exportClock }
            )

            let plan = try await restoreService.prepareImport(data: exportedBytes)
            #expect(!plan.requiresImportOnlyConfirmation)
            #expect(!plan.preview.normalizations.hasAnyNormalization)
            let outcome = try await restoreService.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)

            restoredInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            assertMinimalSourceFacts(restoredInspection)

            let reexported = try await exportService.exportCanonicalV3()
            #expect(reexported.data == exportedBytes)
        }

        if let confBDir {
            try exportedBytes.write(
                to: confBDir.appendingPathComponent("ios-origin-minimal-v3.json"),
                options: .atomic
            )
            let provenance = IOSOriginExportMetadata(
                profile: "minimal",
                outputFile: "ios-origin-minimal-v3.json",
                byteCount: exportedBytes.count,
                sha256: ConformanceHarnessSupport.sha256Hex(exportedBytes),
                exportClock: ConformanceHarnessSupport.exportClock.iso8601,
                restoreValidationClock: ConformanceHarnessSupport.restoreClock.iso8601,
                restoreLocalDate: ConformanceHarnessSupport.restoreLocalDate.iso8601,
                restoreTimeZone: "UTC",
                seedingMethod: "Direct production AppDatabase + PortableStore transactional persistence primitives (M2 domain mutations not yet implemented).",
                sourceDatabaseInspection: sourceInspection,
                restoredDatabaseInspection: restoredInspection
            )
            try ConformanceHarnessSupport.writeJSONObject(
                provenance,
                to: confBDir.appendingPathComponent("ios-origin-minimal-source-assertions.json")
            )
        }
    }

    // MARK: - Genuine iOS-Origin Full Export

    @Test func generateAndVerifyGenuineIOSOriginFullExport() async throws {
        let confBDir = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-B")

        var exportedBytes = Data()
        var sourceInspection: ConformanceHarnessSupport.RawSQLiteInspection!
        var restoredInspection: ConformanceHarnessSupport.RawSQLiteInspection!

        // 1. Seed actual GRDB database in real transactions (including initial rating insert + subsequent rating edit transaction).
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "ios-origin-full-src") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            let seededIDs = try await seedIOSOriginFullPersistence(db)

            // Verify intermediate pre-edit rating values were actually committed in Transaction 1.
            try await db.read { sqlDB in
                let r1 = try PortableStore.mediaFacts(sqlDB, id: seededIDs.movie5501ID)?.rating
                let r2 = try PortableStore.mediaFacts(sqlDB, id: seededIDs.movieMaxID)?.rating
                #expect(r1?.value == 6 && r1?.ratedAt == r1?.updatedAt)
                #expect(r2?.value == 4 && r2?.ratedAt == r2?.updatedAt)
            }

            // Transaction 2: Perform subsequent rating edits (1: normal edit advancing updatedAt to 10; 2: clock-rollback edit keeping updatedAt == ratedAt to 1).
            try await applySubsequentRatingEdits(db, movie5501ID: seededIDs.movie5501ID, movieMaxID: seededIDs.movieMaxID)

            // Independently verify committed source database (still includes disposable cache title 999999 & cache freshness before export).
            sourceInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            #expect(sourceInspection.tableCounts["media"] == 7) // 6 eligible + 1 disposable cache
            #expect(sourceInspection.seasonCacheStateCount == 1)
            try assertFullPortableFactsInInspection(sourceInspection, includesDisposableCache: true)

            // Export via production GRDB-backed BackupExportService.
            let exportService = BackupExportService(
                database: db,
                clock: { ConformanceHarnessSupport.exportClock }
            )
            let eligibility = try await exportService.evaluateExportEligibility()
            #expect(eligibility.isExportable)

            let outURL = dbURL.deletingLastPathComponent().appendingPathComponent("ios-origin-full-v3.json")
            let fileResult = try await exportService.exportCanonicalV3(to: outURL)
            exportedBytes = try Data(contentsOf: outURL)
            #expect(fileResult.byteCount == exportedBytes.count)
            #expect(fileResult.exportedAt == ConformanceHarnessSupport.exportClock)
            #expect(fileResult.counts == PortableStore.PortableRecordCounts(
                media: 6, seasons: 6, episodes: 6, library: 4, movieProgress: 3,
                seriesProgress: 1, abandonedSeries: 1, episodeProgress: 4, ratings: 3
            ))
            #expect(fileResult.favoriteCount == 2)

            // Disposable cache title & season_cache_state must never appear in canonical v3 export.
            let rawText = String(decoding: exportedBytes, as: UTF8.self)
            #expect(!rawText.contains("Disposable Cache Excluded"))
            #expect(!rawText.contains("\"externalId\":\"999999\""))
            #expect(!rawText.contains("\"externalId\":\"9999991\""))
            // Int64.max genreId and media externalId must be serialized verbatim without Double rounding!
            #expect(rawText.contains("\"genreId\":9223372036854775807"))
            #expect(rawText.contains("\"externalId\":\"9223372036854775807\""))
            #expect(rawText.contains("\"runtimeMinutes\":2147483647"))
        }

        // 2. Independently verify the generated export restores cleanly into a fresh sentinel-seeded GRDB DB
        //    with zero normalizations, exact committed facts, and byte-identical re-export.
        #expect(exportedBytes.count == 7_868)
        #expect(ConformanceHarnessSupport.sha256Hex(exportedBytes) == "3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf")
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "ios-origin-full-verify") { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)

            let restoreService = BackupRestoreService(
                database: db,
                clock: { ConformanceHarnessSupport.restoreClock },
                timeZone: { ConformanceHarnessSupport.utcTimeZone }
            )
            let exportService = BackupExportService(
                database: db,
                clock: { ConformanceHarnessSupport.exportClock }
            )

            let plan = try await restoreService.prepareImport(data: exportedBytes)
            #expect(!plan.requiresImportOnlyConfirmation)
            #expect(!plan.preview.normalizations.hasAnyNormalization)
            let outcome = try await restoreService.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)

            restoredInspection = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            #expect(restoredInspection.tableCounts["media"] == 6)
            #expect(restoredInspection.seasonCacheStateCount == 0)
            #expect(restoredInspection.foundationShellCount == 0)
            #expect(restoredInspection.retainedMediaCount == 0)
            try assertFullPortableFactsInInspection(restoredInspection, includesDisposableCache: false)
            #expect(restoredInspection.releaseEventRows.count == 7)

            let reexported = try await exportService.exportCanonicalV3()
            #expect(reexported.data == exportedBytes)
        }

        if let confBDir {
            try exportedBytes.write(
                to: confBDir.appendingPathComponent("ios-origin-full-v3.json"),
                options: .atomic
            )
            let provenance = IOSOriginExportMetadata(
                profile: "full",
                outputFile: "ios-origin-full-v3.json",
                byteCount: exportedBytes.count,
                sha256: ConformanceHarnessSupport.sha256Hex(exportedBytes),
                exportClock: ConformanceHarnessSupport.exportClock.iso8601,
                restoreValidationClock: ConformanceHarnessSupport.restoreClock.iso8601,
                restoreLocalDate: ConformanceHarnessSupport.restoreLocalDate.iso8601,
                restoreTimeZone: "UTC",
                seedingMethod: "Direct production AppDatabase + PortableStore transactional persistence primitives across 2 write transactions (Tx 1 initial seed + disposable cache, Tx 2 rating edits; M2 domain mutations not yet implemented).",
                sourceDatabaseInspection: sourceInspection,
                restoredDatabaseInspection: restoredInspection
            )
            try ConformanceHarnessSupport.writeJSONObject(
                provenance,
                to: confBDir.appendingPathComponent("ios-origin-full-source-assertions.json")
            )
        }
    }

    // MARK: - Production Persistence Seeding (Independent of Backup Reader)

    private struct SeededIDs: Sendable {
        let movie5501ID: MediaLocalID
        let movieMaxID: MediaLocalID
    }

    private enum HarnessSeedError: Error {
        case unexpectedNil(String)
    }

    private static func unwrap<T>(_ value: T?, _ label: String) throws -> T {
        guard let value else { throw HarnessSeedError.unexpectedNil(label) }
        return value
    }

    private func seedIOSOriginFullPersistence(_ db: AppDatabase) async throws -> SeededIDs {
        try await db.write { sqlDB in
            func tmdb(_ id: String) throws -> ExternalIdentifier {
                try Self.unwrap(ExternalIdentifier(provider: .tmdb, literal: id), "tmdb:\(id)")
            }
            func ref(_ kind: MediaKind, _ id: String) throws -> MediaReference {
                MediaReference(kind: kind, identifier: try tmdb(id))
            }
            func instant(_ iso: String) throws -> PortableInstant {
                try Self.unwrap(PortableInstant(iso8601: iso), "instant:\(iso)")
            }
            func civil(_ iso: String) throws -> CivilDate {
                try Self.unwrap(CivilDate(iso8601: iso), "civil:\(iso)")
            }
            func runtime(_ minutes: Int32) throws -> RuntimeMinutes {
                try Self.unwrap(RuntimeMinutes(minutes), "runtime:\(minutes)")
            }
            func seasonNum(_ n: Int32) throws -> SeasonNumber {
                try Self.unwrap(SeasonNumber(n), "seasonNumber:\(n)")
            }
            func epNum(_ n: Int32) throws -> EpisodeNumber {
                try Self.unwrap(EpisodeNumber(n), "episodeNumber:\(n)")
            }
            func coverage(_ count: Int32, knownEmpty: Bool = false) throws -> SeasonCoverage {
                try Self.unwrap(SeasonCoverage(declaredEpisodeCount: count, isKnownEmpty: knownEmpty), "coverage:\(count)")
            }

            // 1. Movie 1 (OUT-OF-LIBRARY): multi-alias ["1005501", "5501", "905501"] overlapping TMDB 5501 with Series 3,
            //    NFC/NFD Unicode + CJK + emoji, valid TMDB poster, Int64.max genre + legacy null genre + Drama in non-alpha order,
            //    initial rating = 6 (subsequently edited to 10 in Tx 2).
            let movie1Aliases = try Self.unwrap(MediaAliases([
                try ref(.movie, "5501"),
                try ref(.movie, "905501"),
                try ref(.movie, "1005501")
            ]), "movie1Aliases")
            let maxGenreID = try Self.unwrap(GenreIdentity(provider: .tmdb, id: Int64.max), "maxGenreID")
            let dramaGenreID = try Self.unwrap(GenreIdentity(provider: .tmdb, id: 18), "dramaGenreID")
            let movie1Meta = try Self.unwrap(MediaItem.PortableMetadata(
                aliases: movie1Aliases,
                title: ExactText("Caf\u{00E9} vs Cafe\u{0301} 東京 🎬"),
                originalTitle: ExactText("Cafe\u{0301} Original \u{00E9}"),
                overview: ExactText("iOS-origin synthetic movie exercising NFC/NFD, multi-aliases, out-of-library facts, rating edits, and Int64.max genre."),
                posterURL: ExactText("https://image.tmdb.org/t/p/w500/ios_poster_5501.jpg"),
                releaseDate: try civil("2026-06-04"),
                runtime: try runtime(142),
                genres: [
                    try Self.unwrap(GenreLabel(name: ExactText("Zeta Max \u{00E9}"), identity: maxGenreID), "genre0"),
                    try Self.unwrap(GenreLabel(name: ExactText("Legacy NFD e\u{0301}"), identity: nil), "genre1"),
                    try Self.unwrap(GenreLabel(name: ExactText("Drama"), identity: dramaGenreID), "genre2")
                ]
            ), "movie1Meta")
            let movie5501ID = try PortableStore.insertMedia(sqlDB, metadata: movie1Meta)
            let ratedInitial1 = try instant("2026-06-01T08:00:00Z")
            let nano9Instant = try instant("2026-06-01T12:00:00.125001009Z")
            try PortableStore.insertMediaFacts(sqlDB, id: movie5501ID, facts: .init(
                membership: nil,
                favorite: Favorite(addedAt: nano9Instant),
                rating: try Self.unwrap(PersonalRating(value: 6, ratedAt: ratedInitial1, updatedAt: ratedInitial1), "rating1"),
                movieViewing: MovieViewing(watchedAt: nano9Instant, watchedDate: try civil("2026-05-31"))
            ))

            // 2. Movie 2 (IN-LIBRARY): Int64.max externalId, Int32.max runtime, extended release date and pre-epoch leap watched date,
            //    pre-epoch -1ns instant, favorite with addedAt = nil, initial rating = 4 (subsequently edited to 1 keeping updatedAt == ratedAt).
            let movieMaxRef = try ref(.movie, String(Int64.max))
            let movieMaxMeta = try Self.unwrap(MediaItem.PortableMetadata(
                aliases: try Self.unwrap(MediaAliases([movieMaxRef]), "movieMaxAliases"),
                title: ExactText("Boundary Film Max"),
                originalTitle: nil,
                overview: nil,
                posterURL: nil,
                releaseDate: try civil("-0001-12-31"),
                runtime: try runtime(Int32.max),
                genres: []
            ), "movieMaxMeta")
            let movieMaxID = try PortableStore.insertMedia(sqlDB, metadata: movieMaxMeta)
            let preEpochMinus1ns = try instant("1969-12-31T23:59:59.999999999Z")
            let ratedInitial2 = try instant("2026-06-01T09:00:00.000001Z")
            try PortableStore.insertMediaFacts(sqlDB, id: movieMaxID, facts: .init(
                membership: LibraryMembership(addedAt: preEpochMinus1ns),
                favorite: Favorite(addedAt: nil),
                rating: try Self.unwrap(PersonalRating(value: 4, ratedAt: ratedInitial2, updatedAt: ratedInitial2), "rating2"),
                movieViewing: MovieViewing(watchedAt: preEpochMinus1ns, watchedDate: try civil("1968-02-29"))
            ))

            // 3. Series 1 (IN-LIBRARY, overlaps TMDB 5501 with Movie 1, multi-alias ["5501", "95501"]):
            //    Specials (season 0, ID 5501 overlapping media/season/episode namespaces), complete season 1 (incl. empty episode title & Int32.max runtime & nil runtime),
            //    explicit known-empty season 2, unknown-coverage season 3.
            let series5501Primary = try ref(.tvSeries, "5501")
            let series5501Aliases = try Self.unwrap(MediaAliases([
                series5501Primary,
                try ref(.tvSeries, "95501")
            ]), "series5501Aliases")
            let scifiGenreID = try Self.unwrap(GenreIdentity(provider: .tmdb, id: 10_765), "scifiGenreID")
            let series5501Meta = try Self.unwrap(MediaItem.PortableMetadata(
                aliases: series5501Aliases,
                title: ExactText("Overlap Series 5501"),
                originalTitle: ExactText("Serie Sovrapposta"),
                overview: ExactText("Shares TMDB ID 5501 with Movie 1; exercises specials, complete/known-empty/unknown coverage, and exact nanos."),
                posterURL: ExactText("https://image.tmdb.org/t/p/w780/Series-5501.WEBP"),
                releaseDate: try civil("2020-02-29"),
                runtime: nil,
                genres: [
                    try Self.unwrap(GenreLabel(name: ExactText("Sci-Fi & Fantasy"), identity: scifiGenreID), "scifiGenre")
                ]
            ), "series5501Meta")
            let series5501ID = try PortableStore.insertMedia(sqlDB, metadata: series5501Meta)
            try PortableStore.insertMediaFacts(sqlDB, id: series5501ID, facts: .init(
                membership: LibraryMembership(addedAt: try instant("2026-06-01T10:00:00Z")),
                rating: try Self.unwrap(PersonalRating(
                    value: 7,
                    ratedAt: try instant("2026-06-01T12:00:00.125Z"),
                    updatedAt: try instant("2026-06-01T12:00:00.125001Z")
                ), "rating3")
            ))

            // Season 0 (Specials, externalId = 5501) + Episode 5501 watched at pre-epoch -1ns.
            let s0Ref = SeasonReference(identifier: try tmdb("5501"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s0Ref, series: series5501Primary, number: try seasonNum(0)), "s0Identity"),
                metadata: .init(
                    name: ExactText("Specials \u{00E9}"),
                    overview: ExactText("Special episodes"),
                    posterURL: ExactText("https://image.tmdb.org/t/p/w342/s0_special.png"),
                    airDate: try civil("2020-02-29")
                ),
                coverage: try coverage(1, knownEmpty: false)
            )
            let ep5501ID = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("5501")), season: s0Ref, number: try epNum(1)),
                metadata: .init(
                    title: ExactText("Special Pilot"),
                    overview: ExactText("First special"),
                    airDate: try civil("2020-02-29"),
                    runtime: try runtime(12),
                    stillURL: ExactText("https://image.tmdb.org/t/p/w300/still_5501.jpeg")
                )
            )
            try PortableStore.insertEpisodeViewing(sqlDB, id: ep5501ID, viewing: EpisodeViewing(watchedAt: preEpochMinus1ns))

            // Season 1 (Complete: 3/3 episodes; ep 1 has empty title "" and whole-second watch; ep 2 has nil runtime and .125Z watch; ep 3 has Int32.max runtime unwatched).
            let s1Ref = SeasonReference(identifier: try tmdb("5511"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s1Ref, series: series5501Primary, number: try seasonNum(1)), "s1Identity"),
                metadata: .init(),
                coverage: try coverage(3, knownEmpty: false)
            )
            let ep55111ID = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("55111")), season: s1Ref, number: try epNum(1)),
                metadata: .init(title: ExactText(""), runtime: try runtime(45))
            )
            let ep55112ID = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("55112")), season: s1Ref, number: try epNum(2)),
                metadata: .init(title: ExactText("Mid Fraction"), runtime: nil)
            )
            _ = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("55113")), season: s1Ref, number: try epNum(3)),
                metadata: .init(title: ExactText("Unwatched Max Runtime"), runtime: try runtime(Int32.max))
            )
            try PortableStore.insertEpisodeViewing(sqlDB, id: ep55111ID, viewing: EpisodeViewing(watchedAt: try instant("2026-06-01T12:00:00Z")))
            try PortableStore.insertEpisodeViewing(sqlDB, id: ep55112ID, viewing: EpisodeViewing(watchedAt: try instant("2026-06-01T12:00:00.125Z")))

            // Season 2 (Explicit known-empty).
            let s2Ref = SeasonReference(identifier: try tmdb("5512"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s2Ref, series: series5501Primary, number: try seasonNum(2)), "s2Identity"),
                metadata: .init(),
                coverage: try coverage(0, knownEmpty: true)
            )

            // Season 3 (Unknown coverage: coverage = nil in GRDB -> exported episodeCount = 0, isKnownEmpty = false).
            let s3Ref = SeasonReference(identifier: try tmdb("5513"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s3Ref, series: series5501Primary, number: try seasonNum(3)), "s3Identity"),
                metadata: .init(),
                coverage: nil
            )

            // 4. Series 2 (OUT-OF-LIBRARY): independent historical seriesCompletion + partial season + episodeProgress.
            let series5502Ref = try ref(.tvSeries, "5502")
            let series5502ID = try PortableStore.insertMedia(sqlDB, metadata: try Self.unwrap(MediaItem.PortableMetadata(
                aliases: try Self.unwrap(MediaAliases([series5502Ref]), "series5502Aliases"),
                title: ExactText("Completed Outside Library")
            ), "series5502Meta"))
            let micro6Instant = try instant("2026-06-01T12:00:00.125001Z")
            try PortableStore.insertMediaFacts(sqlDB, id: series5502ID, facts: .init(
                membership: nil,
                seriesCompletion: SeriesCompletion(completedAt: micro6Instant, watchedDate: try civil("2026-06-01"))
            ))
            let s5521Ref = SeasonReference(identifier: try tmdb("5521"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s5521Ref, series: series5502Ref, number: try seasonNum(1)), "s5521Identity"),
                metadata: .init(),
                coverage: try coverage(2, knownEmpty: false)
            )
            let ep55211ID = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("55211")), season: s5521Ref, number: try epNum(1)),
                metadata: .init(title: ExactText("Finale"), runtime: try runtime(55))
            )
            try PortableStore.insertEpisodeViewing(sqlDB, id: ep55211ID, viewing: EpisodeViewing(watchedAt: micro6Instant))

            // 5. Series 3 (IN-LIBRARY + ABANDONED + partial season + future premiere & episode airing for release events).
            let series5503Ref = try ref(.tvSeries, "5503")
            let series5503ID = try PortableStore.insertMedia(sqlDB, metadata: try Self.unwrap(MediaItem.PortableMetadata(
                aliases: try Self.unwrap(MediaAliases([series5503Ref]), "series5503Aliases"),
                title: ExactText("Abandoned Partial Series")
            ), "series5503Meta"))
            try PortableStore.insertMediaFacts(sqlDB, id: series5503ID, facts: .init(
                membership: LibraryMembership(addedAt: try instant("2026-06-01T11:00:00Z")),
                isAbandoned: true
            ))
            let s5531Ref = SeasonReference(identifier: try tmdb("5531"))
            _ = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: s5531Ref, series: series5503Ref, number: try seasonNum(1)), "s5531Identity"),
                metadata: .init(airDate: try civil("2026-06-04")),
                coverage: try coverage(2, knownEmpty: false)
            )
            _ = try PortableStore.insertEpisode(
                sqlDB,
                identity: EpisodeIdentity(reference: EpisodeReference(identifier: try tmdb("55311")), season: s5531Ref, number: try epNum(1)),
                metadata: .init(title: ExactText("Upcoming Episode"), airDate: try civil("2026-06-05"), runtime: try runtime(42))
            )

            // 6. Movie 3 (IN-LIBRARY + future release date + movieProgress with nil watchedDate).
            let movie5504Ref = try ref(.movie, "5504")
            let movie5504ID = try PortableStore.insertMedia(sqlDB, metadata: try Self.unwrap(MediaItem.PortableMetadata(
                aliases: try Self.unwrap(MediaAliases([movie5504Ref]), "movie5504Aliases"),
                title: ExactText("In-Library Undated Watch"),
                releaseDate: try civil("2026-06-04"),
                runtime: try runtime(95)
            ), "movie5504Meta"))
            try PortableStore.insertMediaFacts(sqlDB, id: movie5504ID, facts: .init(
                membership: LibraryMembership(addedAt: try instant("2026-06-01T11:30:00Z")),
                movieViewing: MovieViewing(watchedAt: try instant("2026-06-01T11:30:00.500Z"), watchedDate: nil)
            ))

            // 7. Disposable cache-only Series 999999 (retention = nil, zero personal facts) + season_cache_state freshness:
            //    must be excluded automatically by production BackupExportService.
            let cacheRef = try ref(.tvSeries, "999999")
            _ = try PortableStore.insertMedia(sqlDB, metadata: try Self.unwrap(MediaItem.PortableMetadata(
                aliases: try Self.unwrap(MediaAliases([cacheRef]), "cacheAliases"),
                title: ExactText("Disposable Cache Excluded")
            ), "cacheMeta"), retention: nil)
            let cacheSeasonRef = SeasonReference(identifier: try tmdb("9999991"))
            let cacheSeasonID = try PortableStore.insertSeason(
                sqlDB,
                identity: try Self.unwrap(SeasonIdentity(reference: cacheSeasonRef, series: cacheRef, number: try seasonNum(1)), "cacheSeasonIdentity"),
                metadata: .init(),
                coverage: try coverage(1, knownEmpty: false)
            )
            try sqlDB.execute(
                sql: "INSERT INTO season_cache_state (season_id, language, fetched_s, fetched_ns) VALUES (?, 'ITALIAN', ?, 0)",
                arguments: [cacheSeasonID.value, ConformanceHarnessSupport.exportClock.epochSeconds]
            )

            // Portable preferences (all 13 fields explicitly set).
            try PortableStore.setPreferences(sqlDB, PortablePreferences(
                theme: .dark,
                language: .italian,
                hideEpisodeSpoilers: true,
                displayModes: .init(
                    watchedMovies: .grid,
                    watchedTvSeries: .list,
                    watchLaterMovies: .grid,
                    watchLaterTvSeries: .list,
                    favoritesMovies: .list,
                    favoritesTvSeries: .grid
                ),
                notificationLeadDays: .three,
                notifyMovieReleases: true,
                notifySeasonPremieres: false,
                notifyEpisodeAirings: true
            ))

            return SeededIDs(movie5501ID: movie5501ID, movieMaxID: movieMaxID)
        }
    }

    /// Transaction 2: Simulates real subsequent rating edits via validated domain values and
    /// transactional GRDB updates (since M2 rating use cases are not yet implemented).
    private func applySubsequentRatingEdits(
        _ db: AppDatabase,
        movie5501ID: MediaLocalID,
        movieMaxID: MediaLocalID
    ) async throws {
        let updated1 = try Self.unwrap(PortableInstant(iso8601: "2026-06-01T12:00:00.125001009Z"), "updated1")
        try await db.write { sqlDB in
            let existing1 = try Self.unwrap(try PortableStore.mediaFacts(sqlDB, id: movie5501ID)?.rating, "existing1")
            let edited1 = try Self.unwrap(PersonalRating(value: 10, ratedAt: existing1.ratedAt, updatedAt: updated1), "edited1")
            try sqlDB.execute(
                sql: "UPDATE ratings SET value = ?, updated_s = ?, updated_ns = ? WHERE media_id = ?",
                arguments: [edited1.value, edited1.updatedAt.epochSeconds, edited1.updatedAt.nanoseconds, movie5501ID.value]
            )

            // Monotonic clock-rollback edit: keep prior updatedAt (== ratedAt) when editing score 4 -> 1.
            let existing2 = try Self.unwrap(try PortableStore.mediaFacts(sqlDB, id: movieMaxID)?.rating, "existing2")
            let edited2 = try Self.unwrap(PersonalRating(value: 1, ratedAt: existing2.ratedAt, updatedAt: existing2.updatedAt), "edited2")
            try sqlDB.execute(
                sql: "UPDATE ratings SET value = ?, updated_s = ?, updated_ns = ? WHERE media_id = ?",
                arguments: [edited2.value, edited2.updatedAt.epochSeconds, edited2.updatedAt.nanoseconds, movieMaxID.value]
            )
        }
    }

    // MARK: - Independent Raw SQL Assertions Against Deterministic Expected Facts

    private func assertMinimalSourceFacts(_ inspection: ConformanceHarnessSupport.RawSQLiteInspection) {
        #expect(inspection.foreignKeyCheckEmpty)
        #expect(inspection.integrityCheckOK)
        for table in [
            "media", "media_aliases", "media_genres", "library_membership", "abandoned_series",
            "favorites", "ratings", "movie_viewing", "series_completion", "seasons", "episodes",
            "episode_viewing", "retained_media", "release_events", "season_cache_state",
            "foundation_media_items"
        ] {
            #expect(inspection.tableCounts[table] == 0, "Expected \(table) empty for iOS-origin minimal")
        }
        #expect(inspection.preferences == ConformanceHarnessSupport.RawPreferencesRow(
            theme: "LIGHT",
            language: "ENGLISH",
            hideSpoilers: true,
            watchedMovies: "GRID",
            watchedSeries: "GRID",
            watchLaterMovies: "LIST",
            watchLaterSeries: "GRID",
            favoriteMovies: "LIST",
            favoriteSeries: "GRID",
            leadDays: 7,
            notifyMovies: false,
            notifySeasons: true,
            notifyEpisodes: false
        ))
    }

    private func assertFullPortableFactsInInspection(
        _ inspection: ConformanceHarnessSupport.RawSQLiteInspection,
        includesDisposableCache: Bool
    ) throws {
        #expect(inspection.foreignKeyCheckEmpty)
        #expect(inspection.integrityCheckOK)
        #expect(inspection.tableCounts["media"] == (includesDisposableCache ? 7 : 6))
        #expect(inspection.tableCounts["media_aliases"] == (includesDisposableCache ? 10 : 9))
        #expect(inspection.tableCounts["media_genres"] == 4)
        #expect(inspection.tableCounts["seasons"] == (includesDisposableCache ? 7 : 6))
        #expect(inspection.tableCounts["episodes"] == 6)
        #expect(inspection.tableCounts["library_membership"] == 4)
        #expect(inspection.tableCounts["favorites"] == 2)
        #expect(inspection.tableCounts["ratings"] == 3)
        #expect(inspection.tableCounts["movie_viewing"] == 3)
        #expect(inspection.tableCounts["series_completion"] == 1)
        #expect(inspection.tableCounts["abandoned_series"] == 1)
        #expect(inspection.tableCounts["episode_viewing"] == 4)

        // Overlapping TMDB 5501 across MOVIE, SERIES, SEASON, and EPISODE.
        let movie5501Alias = try #require(inspection.aliasRows.first { $0.kind == "MOVIE" && $0.externalID == 5501 })
        let series5501Alias = try #require(inspection.aliasRows.first { $0.kind == "SERIES" && $0.externalID == 5501 })
        #expect(movie5501Alias.mediaLocalID != series5501Alias.mediaLocalID)

        // Multi-alias sets preserved cleanly.
        let movie5501Aliases = inspection.aliasRows.filter { $0.mediaLocalID == movie5501Alias.mediaLocalID }.map(\.externalID)
        #expect(movie5501Aliases == [5501, 905_501, 1_005_501])
        let series5501Aliases = inspection.aliasRows.filter { $0.mediaLocalID == series5501Alias.mediaLocalID }.map(\.externalID)
        #expect(series5501Aliases == [5501, 95_501])

        // NFC vs NFD raw UTF-8 scalar preservation on Movie 1.
        let movie1 = try #require(inspection.mediaRows.first { $0.localID == movie5501Alias.mediaLocalID })
        let expectedTitle = "Caf\u{00E9} vs Cafe\u{0301} 東京 🎬"
        #expect(movie1.titleUTF8Hex == Data(expectedTitle.utf8).map { String(format: "%02x", $0) }.joined())
        #expect(movie1.posterURLText == "https://image.tmdb.org/t/p/w500/ios_poster_5501.jpg")
        #expect(movie1.runtimeMinutes == 142)

        // Ordered genres including exact Int64.max integer storage and legacy NULL pair.
        let movie1Genres = inspection.genreRows.filter { $0.mediaLocalID == movie5501Alias.mediaLocalID }
        #expect(movie1Genres.count == 3)
        #expect(movie1Genres[0].position == 0 && movie1Genres[0].genreID == Int64.max && movie1Genres[0].genreIDSQLiteType == "integer")
        #expect(movie1Genres[0].nameUTF8Hex == Data("Zeta Max \u{00E9}".utf8).map { String(format: "%02x", $0) }.joined())
        #expect(movie1Genres[1].position == 1 && movie1Genres[1].source == nil && movie1Genres[1].genreID == nil && movie1Genres[1].genreIDSQLiteType == "null")
        #expect(movie1Genres[1].nameUTF8Hex == Data("Legacy NFD e\u{0301}".utf8).map { String(format: "%02x", $0) }.joined())
        #expect(movie1Genres[2].position == 2 && movie1Genres[2].source == "TMDB" && movie1Genres[2].genreID == 18)

        // Post-edit ratings verified (10 with updatedAt > ratedAt on Movie 1; 1 with updatedAt == ratedAt on Movie Max; 7 on Series 5501).
        let movieMaxAlias = try #require(inspection.aliasRows.first { $0.kind == "MOVIE" && $0.externalID == Int64.max })
        let r1 = try #require(inspection.ratingRows.first { $0.mediaLocalID == movie5501Alias.mediaLocalID })
        let rMax = try #require(inspection.ratingRows.first { $0.mediaLocalID == movieMaxAlias.mediaLocalID })
        let rSeries = try #require(inspection.ratingRows.first { $0.mediaLocalID == series5501Alias.mediaLocalID })
        #expect(r1.value == 10 && r1.ratedNS == 0 && r1.updatedNS == 125_001_009 && r1.updatedS > r1.ratedS)
        #expect(rMax.value == 1 && rMax.ratedS == rMax.updatedS && rMax.ratedNS == 1_000 && rMax.updatedNS == 1_000)
        #expect(rSeries.value == 7 && rSeries.ratedNS == 125_000_000 && rSeries.updatedNS == 125_001_000)

        // Numeric boundary film (Int64.max externalId, Int32.max runtime, pre-epoch -1ns, pre-epoch 1968-02-29, favorite nil addedAt).
        let movieMaxRow = try #require(inspection.mediaRows.first { $0.localID == movieMaxAlias.mediaLocalID })
        #expect(movieMaxRow.runtimeMinutes == Int32.max)
        #expect(movieMaxRow.releaseDay == CivilDate(iso8601: "-0001-12-31")!.epochDay)
        let favMax = try #require(inspection.favoriteRows.first { $0.mediaLocalID == movieMaxAlias.mediaLocalID })
        #expect(favMax.addedS == nil && favMax.addedNS == nil)
        let mvMax = try #require(inspection.movieViewingRows.first { $0.mediaLocalID == movieMaxAlias.mediaLocalID })
        #expect(mvMax.watchedS == -1 && mvMax.watchedNS == 999_999_999 && mvMax.watchedDay == CivilDate(iso8601: "1968-02-29")!.epochDay)

        // Episode viewing exact chronological order (pre-epoch -1ns < 0ns < .125Z < .125001Z).
        #expect(inspection.episodeViewingRowsChronological.map(\.episodeExternalID) == [5501, 55_111, 55_112, 55_211])
        #expect(inspection.episodeViewingRowsChronological.map(\.watchedS) == [
            -1,
            PortableInstant(iso8601: "2026-06-01T12:00:00Z")!.epochSeconds,
            PortableInstant(iso8601: "2026-06-01T12:00:00Z")!.epochSeconds,
            PortableInstant(iso8601: "2026-06-01T12:00:00Z")!.epochSeconds
        ])
        #expect(inspection.episodeViewingRowsChronological.map(\.watchedNS) == [999_999_999, 0, 125_000_000, 125_001_000])

        // Empty episode title preserved & Int32.max episode runtime preserved.
        let ep55111 = try #require(inspection.episodeRows.first { $0.externalID == 55_111 })
        let ep55113 = try #require(inspection.episodeRows.first { $0.externalID == 55_113 })
        #expect(ep55111.titleText == "" && ep55111.titleUTF8Hex == "")
        #expect(ep55113.runtimeMinutes == Int32.max)

        // Coverage states: special season 5501 (1/1), complete 5511 (3/3), known-empty 5512 (0/0 true), unknown 5513 (0 false), partial 5521 & 5531 (1/2).
        let s5512 = try #require(inspection.seasonRows.first { $0.externalID == 5512 })
        let s5513 = try #require(inspection.seasonRows.first { $0.externalID == 5513 })
        let s5531 = try #require(inspection.seasonRows.first { $0.externalID == 5531 })
        #expect(s5512.isKnownEmpty && s5512.declaredCount == 0 && s5512.storedEpisodeCount == 0)
        #expect(!s5513.isKnownEmpty && s5513.storedEpisodeCount == 0)
        #expect(!s5531.isKnownEmpty && s5531.declaredCount == 2 && s5531.storedEpisodeCount == 1)

        // Abandoned series & out-of-library independence.
        #expect(inspection.abandonedSeriesExternalIDs == ["5503"])
        let series5502Alias = try #require(inspection.aliasRows.first { $0.kind == "SERIES" && $0.externalID == 5502 })
        let memberIDs = Set(inspection.libraryRows.map(\.mediaLocalID))
        #expect(!memberIDs.contains(movie5501Alias.mediaLocalID))
        #expect(!memberIDs.contains(series5502Alias.mediaLocalID))

        // Preferences (all 13 fields).
        #expect(inspection.preferences == ConformanceHarnessSupport.RawPreferencesRow(
            theme: "DARK",
            language: "ITALIAN",
            hideSpoilers: true,
            watchedMovies: "GRID",
            watchedSeries: "LIST",
            watchLaterMovies: "GRID",
            watchLaterSeries: "LIST",
            favoriteMovies: "LIST",
            favoriteSeries: "GRID",
            leadDays: 3,
            notifyMovies: true,
            notifySeasons: false,
            notifyEpisodes: true
        ))
    }
}

private struct IOSOriginExportMetadata: Encodable {
    let profile: String
    let outputFile: String
    let byteCount: Int
    let sha256: String
    let exportClock: String
    let restoreValidationClock: String
    let restoreLocalDate: String
    let restoreTimeZone: String
    let seedingMethod: String
    let sourceDatabaseInspection: ConformanceHarnessSupport.RawSQLiteInspection
    let restoredDatabaseInspection: ConformanceHarnessSupport.RawSQLiteInspection
}
