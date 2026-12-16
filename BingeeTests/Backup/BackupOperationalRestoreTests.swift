import Foundation
import GRDB
import Security
import Testing
@testable import Bingee

struct BackupOperationalRestoreTests {
    private static let fixedClockInstant = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    private static func makeService(
        database: AppDatabase,
        instant: PortableInstant = fixedClockInstant,
        timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!,
        postCommitHandler: any BackupPostCommitHandling = NoOpBackupPostCommitHandler(),
        maxEncodedBytes: Int = BackupLimits.maxEncodedBytes,
        faultInjector: RestoreFaultInjector? = nil
    ) -> BackupRestoreService {
        BackupRestoreService(
            database: database,
            clock: { instant },
            timeZone: { timeZone },
            postCommitHandler: postCommitHandler,
            maxEncodedBytes: maxEncodedBytes,
            faultInjector: faultInjector
        )
    }

    // MARK: - Section 4: Plan Immutability, Confirmation, Staleness & Simultaneous Previews

    @Test func preparesOnceIgnoresSubsequentExternalFileMutationAndCancelLeavesDatabaseUntouched() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(Self.seedAllSentinelTables)
            let beforeSnapshot = try await database.read(Self.fullDatabaseDump)
            let beforeState = try await database.coordinationState()

            let tempDir = dbURL.deletingLastPathComponent()
            let inputFile = tempDir.appendingPathComponent("mutable-backup.json")
            try Data(Self.sampleV3BackupJSON(title: "Restored Movie", language: "ITALIAN").utf8).write(to: inputFile)

            let service = Self.makeService(database: database)
            let plan = try await service.prepareImport(from: inputFile)

            // Mutate and then delete the external file after preview creation.
            try Data("{corrupted".utf8).write(to: inputFile)
            try FileManager.default.removeItem(at: inputFile)

            // Preparing did not modify database contents, preferences, or generation/revision.
            #expect(try await database.read(Self.fullDatabaseDump) == beforeSnapshot)
            let afterPrepareState = try await database.coordinationState()
            #expect(afterPrepareState.generation == beforeState.generation)
            #expect(afterPrepareState.revision == beforeState.revision)

            // Prepare a second plan and explicitly cancel it: zero DB changes, cannot later be applied.
            let cancelledPlan = try await service.prepareImport(
                data: Data(Self.sampleV3BackupJSON(title: "Cancelled", language: "ENGLISH").utf8)
            )
            try await service.cancelImport(cancelledPlan)
            #expect(await service.planStatus(for: cancelledPlan.id) == .cancelled)
            #expect(try await database.read(Self.fullDatabaseDump) == beforeSnapshot)
            #expect(try await database.coordinationState().generation == beforeState.generation)
            #expect(try await database.coordinationState().revision == beforeState.revision)

            await #expect(throws: BackupRestoreFailure.planCancelled(cancelledPlan.id)) {
                _ = try await service.applyRestore(
                    plan: cancelledPlan,
                    confirmation: .confirmReplaceAllPortableData(for: cancelledPlan)
                )
            }

            // Original plan still restores cleanly using its immutable validated snapshot even though file is gone.
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)
            #expect(await service.planStatus(for: plan.id) == .consumed)

            // Re-applying an already consumed plan is rejected without touching DB or advancing generation.
            let stateAfterCommit = try await database.coordinationState()
            await #expect(throws: BackupRestoreFailure.planAlreadyConsumed(plan.id)) {
                _ = try await service.applyRestore(
                    plan: plan,
                    confirmation: .confirmReplaceAllPortableData(for: plan)
                )
            }
            #expect(try await database.coordinationState().generation == stateAfterCommit.generation)
            #expect(try await database.coordinationState().revision == stateAfterCommit.revision)
        }
    }

    @Test func confirmationSafetyWrongDatabaseStaleMutationAndSimultaneousPreviewSessions() async throws {
        try await withDatabaseLocation { dbURLA in
            let dbURLB = dbURLA.deletingLastPathComponent().appendingPathComponent("other.sqlite")
            let dbA = try AppDatabase.makeDatabase(at: dbURLA)
            defer { try? dbA.close() }
            let dbB = try AppDatabase.makeDatabase(at: dbURLB)
            defer { try? dbB.close() }

            let serviceA = Self.makeService(database: dbA)
            let serviceA2 = Self.makeService(database: dbA)
            let serviceB = Self.makeService(database: dbB)

            let losslessData = Data(Self.sampleV3BackupJSON(title: "Alpha", language: "ENGLISH").utf8)
            let importOnlyData = Data(Self.sampleImportOnlyBackupJSON().utf8)

            let plan1 = try await serviceA.prepareImport(data: losslessData)
            let plan2 = try await serviceA.prepareImport(data: losslessData)
            let crossServicePlan = try await serviceA2.prepareImport(data: losslessData)
            let importOnlyPlan = try await serviceA.prepareImport(data: importOnlyData)
            #expect(importOnlyPlan.requiresImportOnlyConfirmation)

            // 1. Confirmation built for Plan 2 cannot apply Plan 1.
            await #expect(throws: BackupRestoreFailure.confirmationInvalid(
                .planMismatch(expectedPlanID: plan1.id, confirmationPlanID: plan2.id)
            )) {
                _ = try await serviceA.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan2)
                )
            }

            // 2. Plan prepared for dbA cannot be applied or cancelled on dbB.
            await #expect(throws: BackupRestoreFailure.wrongDatabase(expected: dbB.instanceID, actual: dbA.instanceID)) {
                _ = try await serviceB.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan1)
                )
            }
            await #expect(throws: BackupRestoreFailure.wrongDatabase(expected: dbB.instanceID, actual: dbA.instanceID)) {
                try await serviceB.cancelImport(plan1)
            }

            // 3. Import-only plan requires separate explicit acknowledgement of exact blocking reasons.
            let expectedReasons = importOnlyPlan.preview.exportEligibility.blockingReasons
            #expect(!expectedReasons.isEmpty)
            await #expect(throws: BackupRestoreFailure.confirmationInvalid(
                .importOnlyAcknowledgmentRequired(expectedReasons)
            )) {
                _ = try await serviceA.applyRestore(
                    plan: importOnlyPlan,
                    confirmation: .confirmReplaceAllPortableData(for: importOnlyPlan)
                )
            }
            await #expect(throws: BackupRestoreFailure.confirmationInvalid(
                .importOnlyAcknowledgmentMismatch(expected: expectedReasons, acknowledged: [])
            )) {
                _ = try await serviceA.applyRestore(
                    plan: importOnlyPlan,
                    confirmation: .confirmReplaceAllPortableDataAllowingImportOnly(
                        for: importOnlyPlan,
                        acknowledgingReasons: []
                    )
                )
            }

            // 4. Personal-data mutation after preview invalidates Plan 1 (never silently overwrites).
            try await dbA.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 888)]))
            }
            await #expect(throws: BackupRestoreFailure.stalePlan(.databaseMutated(expectedRevision: 0))) {
                _ = try await serviceA.applyRestore(
                    plan: plan1,
                    confirmation: .confirmReplaceAllPortableData(for: plan1)
                )
            }

            // 5. Simultaneous preview sessions: prepare fresh Plan X & Plan Y, commit Plan X -> Plan Y superseded.
            let freshX = try await serviceA.prepareImport(data: losslessData)
            let freshY = try await serviceA.prepareImport(data: losslessData)
            let outcomeX = try await serviceA.applyRestore(
                plan: freshX,
                confirmation: .confirmReplaceAllPortableData(for: freshX)
            )
            #expect(outcomeX.didCommitDatabaseChanges)
            #expect(await serviceA.planStatus(for: freshY.id) == .superseded(by: freshX.id))

            await #expect(throws: BackupRestoreFailure.stalePlan(.supersededByRestore(planID: freshX.id))) {
                _ = try await serviceA.applyRestore(
                    plan: freshY,
                    confirmation: .confirmReplaceAllPortableData(for: freshY)
                )
            }

            // 6. Cross-service plan captured before Plan X's restore fails via DB generation fence.
            await #expect(throws: BackupRestoreFailure.stalePlan(.generationChanged(expected: 0))) {
                _ = try await serviceA2.applyRestore(
                    plan: crossServicePlan,
                    confirmation: .confirmReplaceAllPortableData(for: crossServicePlan)
                )
            }
        }
    }

    @Test func localizedPreviewCountsPluralsAndDiagnosticsRenderInEnglishAndItalian() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let service = Self.makeService(database: database)

        // Singular counts (1 title, 1 season, 1 episode, 1 favorite, 1 rating, 1 watched film, etc.) + import-only.
        let singleImportOnly = try await service.prepareImport(data: Data(Self.sampleImportOnlyBackupJSON().utf8))
        let enSingle = BackupPreviewPresenter.present(singleImportOnly.preview, language: .english)
        let itSingle = BackupPreviewPresenter.present(singleImportOnly.preview, language: .italian)

        #expect(enSingle.titleCountText == "2 titles")
        #expect(itSingle.titleCountText == "2 titoli")
        #expect(enSingle.seasonCountText == "1 season")
        #expect(itSingle.seasonCountText == "1 stagione")
        #expect(enSingle.episodeCountText == "1 episode")
        #expect(itSingle.episodeCountText == "1 episodio")
        #expect(enSingle.favoriteCountText == "1 favorite")
        #expect(itSingle.favoriteCountText == "1 preferito")
        #expect(enSingle.ratingCountText == "0 ratings")
        #expect(itSingle.ratingCountText == "0 valutazioni")
        #expect(enSingle.replaceWarning.contains("replaces"))
        #expect(itSingle.replaceWarning.contains("sostituisce"))
        #expect(enSingle.importOnlyWarning != nil)
        #expect(itSingle.importOnlyWarning != nil)
        #expect(enSingle.blockingReasonDescriptions.count == 2)
        #expect(itSingle.blockingReasonDescriptions.count == 2)
        #expect(enSingle.blockingReasonDescriptions.contains { $0.contains("1 imported title") })
        #expect(itSingle.blockingReasonDescriptions.contains { $0.contains("1 titolo importato") })
        #expect(enSingle.blockingReasonDescriptions.contains { $0.contains("1 imported TV series") })
        #expect(itSingle.blockingReasonDescriptions.contains { $0.contains("1 serie TV importata") })

        // Verify all 11 canonical error categories localize distinctly in EN and IT.
        for category in BackupErrorCategory.allCases {
            let en = BackupPreviewPresenter.describeErrorCategory(category, language: .english)
            let it = BackupPreviewPresenter.describeErrorCategory(category, language: .italian)
            #expect(!en.isEmpty && !en.hasPrefix("backup.error."))
            #expect(!it.isEmpty && !it.hasPrefix("backup.error."))
            #expect(en != it)
        }
        #expect(BackupPreviewPresenter.describeStalePlan(language: .english) != BackupPreviewPresenter.describeStalePlan(language: .italian))
    }

    // MARK: - Sections 6 & 11: Sentinel Cleanup (R-05) & Device-Local Protection

    @Test func replacementClearsAllPortableAndTechnicalSentinelsWhilePreservingDeviceLocalStateAndCredentials() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(Self.seedAllSentinelTables)

            // Isolated device-local preferences and isolated test-only Keychain namespace (never touches real credentials).
            let suiteName = "Bingee-M14-DeviceLocal-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
            try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                AppSettingsStore(defaults: defaults).hasCompletedOnboarding = true
                defaults.set(1.25, forKey: "bingee.device.font_scale")
                defaults.set(true, forKey: "bingee.device.local_notifications_enabled")
            }

            let testKeychain = KeychainTokenStore(
                service: "com.cydoniancitizen.bingee.test.\(UUID().uuidString)",
                account: "synthetic-test-token"
            )
            let syntheticToken = "syntheticHeader.syntheticPayload.syntheticSignature"
            try testKeychain.saveToken(syntheticToken)
            defer { try? testKeychain.deleteToken() }
            #expect(try testKeychain.readToken() == syntheticToken)

            let service = Self.makeService(database: database)
            let emptyV3 = """
            {
              "formatId": "bingee-backup",
              "schemaVersion": 3,
              "exportedAt": "2026-06-02T00:00:00Z",
              "data": {
                "media": [], "seasons": [], "episodes": [],
                "library": [], "movieProgress": [], "seriesProgress": [],
                "abandonedSeries": [], "episodeProgress": [], "ratings": [],
                "preferences": {
                  "notificationLeadDays": 7,
                  "notifyMovieReleases": false,
                  "notifySeasonPremieres": true,
                  "notifyEpisodeAirings": false,
                  "theme": "LIGHT",
                  "language": "ITALIAN",
                  "hideEpisodeSpoilers": true,
                  "profileDisplayModes": {
                    "watchedMovies": "GRID", "watchedTvSeries": "LIST",
                    "watchLaterMovies": "GRID", "watchLaterTvSeries": "GRID",
                    "favoritesMovies": "LIST", "favoritesTvSeries": "GRID"
                  }
                }
              }
            }
            """
            let plan = try await service.prepareImport(data: Data(emptyV3.utf8))
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            #expect(outcome.didCommitDatabaseChanges)

            // Every portable, retention, derived, and disposable technical table must be 100% empty.
            let clearedTables = [
                "media", "media_aliases", "media_genres", "library_membership", "abandoned_series",
                "favorites", "ratings", "movie_viewing", "series_completion", "seasons", "episodes",
                "episode_viewing", "retained_media", "release_events", "season_cache_state",
                "foundation_media_items"
            ]
            try await database.read { db in
                for table in clearedTables {
                    let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM \"\(table)\"")
                    #expect(count == 0, "Expected table \(table) to be empty after empty restore, got \(String(describing: count))")
                }
                let prefs = try PortableStore.preferences(db)
                #expect(prefs.theme == .light)
                #expect(prefs.language == .italian)
                #expect(prefs.hideEpisodeSpoilers)
                #expect(prefs.notificationLeadDays == .seven)
                #expect(prefs.displayModes.watchedMovies == .grid)
                #expect(prefs.displayModes.favoritesTvSeries == .grid)
                let migrations = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
                #expect(migrations == ["v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity", "v3_release_event_indexes", "v4_media_details", "v5_calendar_refresh", "v6_background_refresh", "v7_release_notifications"])
                let fkIssues = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
                #expect(fkIssues.isEmpty)
            }

            // Device-local UserDefaults & Keychain survived untouched.
            let (onboarding, fontScale, localNotif) = try await MainActor.run {
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                return (
                    AppSettingsStore(defaults: defaults).hasCompletedOnboarding,
                    defaults.double(forKey: "bingee.device.font_scale"),
                    defaults.bool(forKey: "bingee.device.local_notifications_enabled")
                )
            }
            #expect(onboarding)
            #expect(fontScale == 1.25)
            #expect(localNotif)
            #expect(try testKeychain.readToken() == syntheticToken)
        }
    }

    // MARK: - Section 10: Release-Event Reconstruction & Coverage/Freshness Separation (R-02, R-07, R-11)

    @Test func reconstructsAliasSafeReleaseEventsPreservesCoverageWithoutFabricatingFreshness() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let service = Self.makeService(database: database)

        let json = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "100"},
                "externalRefs": [{"source": "TMDB", "externalId": "100"}, {"source": "TMDB", "externalId": "900100"}],
                "mediaType": "MOVIE",
                "title": "Multi-Alias Film",
                "releaseDate": "2026-07-01",
                "isFavorite": true,
                "genres": []
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "101"},
                "externalRefs": [{"source": "TMDB", "externalId": "101"}],
                "mediaType": "MOVIE",
                "title": "Undated Film",
                "releaseDate": null,
                "isFavorite": true,
                "genres": []
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "200"},
                "externalRefs": [
                  {"source": "TMDB", "externalId": "200"},
                  {"source": "TMDB", "externalId": "800200"},
                  {"source": "TMDB", "externalId": "900200"}
                ],
                "mediaType": "SERIES",
                "title": "Multi-Alias Series",
                "releaseDate": "2025-01-01",
                "isFavorite": false,
                "genres": []
              }
            ],
            "seasons": [
              {
                "mediaRef": {"source": "TMDB", "externalId": "800200"},
                "externalRef": {"source": "TMDB", "externalId": "2001"},
                "seasonNumber": 1,
                "airDate": "2026-08-10",
                "episodeCount": 5,
                "isKnownEmpty": false
              },
              {
                "mediaRef": {"source": "TMDB", "externalId": "900200"},
                "externalRef": {"source": "TMDB", "externalId": "2002"},
                "seasonNumber": 2,
                "airDate": "2026-09-01",
                "episodeCount": 0,
                "isKnownEmpty": true
              },
              {
                "mediaRef": {"source": "TMDB", "externalId": "200"},
                "externalRef": {"source": "TMDB", "externalId": "2003"},
                "seasonNumber": 3,
                "airDate": null,
                "episodeCount": 0,
                "isKnownEmpty": false
              }
            ],
            "episodes": [
              {
                "seasonRef": {"source": "TMDB", "externalId": "2001"},
                "externalRef": {"source": "TMDB", "externalId": "20011"},
                "episodeNumber": 1,
                "title": "Dated Ep",
                "airDate": "2026-08-10"
              },
              {
                "seasonRef": {"source": "TMDB", "externalId": "2001"},
                "externalRef": {"source": "TMDB", "externalId": "20012"},
                "episodeNumber": 2,
                "title": "Undated Ep",
                "airDate": null
              }
            ],
            "library": [{"mediaRef": {"source": "TMDB", "externalId": "900200"}, "mediaType": "SERIES", "addedAt": "2026-06-01T00:00:00Z"}],
            "movieProgress": [], "seriesProgress": [], "abandonedSeries": [], "episodeProgress": [], "ratings": [],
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

        // Run replacement twice to verify idempotent alias-safe reconstruction.
        for _ in 1...2 {
            let plan = try await service.prepareImport(data: Data(json.utf8))
            let outcome = try await service.applyRestore(
                plan: plan,
                confirmation: .confirmReplaceAllPortableData(for: plan)
            )
            let summary = try #require(outcome.commitSummary)
            // Exact 4 events: 1 movie release (100), 2 season premieres (2001, 2002), 1 episode airing (20011).
            // Multi-alias movie (2 aliases) and series (3 aliases) produce ZERO duplicates; undated items & series releaseDate produce 0 events.
            #expect(summary.reconstructedReleaseEventCount == 4)

            try await database.read { db in
                let events = try PortableStore.releaseEvents(db)
                #expect(events.count == 4)

                // Coverage independent of freshness (R-07).
                let s1 = try #require(PortableStore.season(db, reference: SeasonReference(identifier: try testIdentifier("2001"))))
                let s2 = try #require(PortableStore.season(db, reference: SeasonReference(identifier: try testIdentifier("2002"))))
                let s3 = try #require(PortableStore.season(db, reference: SeasonReference(identifier: try testIdentifier("2003"))))
                let s1Cov = try PortableStore.coverage(db, season: s1.id)?.state
                let s2Cov = try PortableStore.coverage(db, season: s2.id)?.state
                let s3Cov = try PortableStore.coverage(db, season: s3.id)?.state
                #expect(s1Cov == .partial)
                #expect(s2Cov == .knownEmpty)
                #expect(s3Cov == .unknown)

                let cacheRows = try Int.fetchOne(db, sql: "SELECT count(*) FROM season_cache_state")
                #expect(cacheRows == 0)

                // Both aliases resolve to the same local movie ID and all three aliases resolve to the same series ID.
                let m1 = try PortableStore.resolveMedia(db, reference: try testMediaRef(.movie, 100))
                let m2 = try PortableStore.resolveMedia(db, reference: try testMediaRef(.movie, 900100))
                #expect(m1 != nil && m1 == m2)
                let ser1 = try PortableStore.resolveMedia(db, reference: try testMediaRef(.tvSeries, 200))
                let ser2 = try PortableStore.resolveMedia(db, reference: try testMediaRef(.tvSeries, 800200))
                let ser3 = try PortableStore.resolveMedia(db, reference: try testMediaRef(.tvSeries, 900200))
                #expect(ser1 != nil && ser1 == ser2 && ser2 == ser3)
            }
        }
    }

    // MARK: - Section 9: D-02 Option A Durable Import-Only Integration

    @Test func importOnlyFactsSurviveReopenMigrationCacheCleanupMutationsAndFailedRestore() async throws {
        try await withDatabaseLocation { dbURL in
            let db1 = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db1.close() }
            let restoreService = Self.makeService(database: db1)

            let plan = try await restoreService.prepareImport(data: Data(Self.sampleImportOnlyBackupJSON().utf8))
            #expect(plan.requiresImportOnlyConfirmation)

            let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableDataAllowingImportOnly(
                for: plan,
                acknowledgingReasons: plan.preview.exportEligibility.blockingReasons
            )
            let outcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
            #expect(outcome.didCommitDatabaseChanges)
            #expect(outcome.commitSummary?.retainedRowCount == 2)

            // Insert an ordinary disposable cache-only title (retention: nil) alongside protected metadata-only title.
            try await db1.write { db in
                _ = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 9999)], title: ExactText("Disposable Cache")))
                try PortableStore.setPreferences(db, testPreferences)
            }

            // Prune disposable cache: ordinary cache title is deleted, protected imported metadata-only title survives!
            let pruned = try await db1.write { try PortableStore.pruneDisposableCacheMedia($0) }
            #expect(pruned == 1)

            // Execute an additive future migration and reopen database.
            try db1.close()
            do {
                let pool = try DatabasePool(path: dbURL.path)
                defer { try? pool.close() }
                var migrator = AppDatabase.migrator
                migrator.registerMigration("v99_test_additive_m14") { db in
                    try db.execute(sql: "CREATE TABLE test_additive_m14 (id INT NOT NULL PRIMARY KEY) STRICT")
                }
                try migrator.migrate(pool)
            }

            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            let reopenedExport = BackupExportService(database: reopened, clock: { Self.fixedClockInstant })

            // Trigger a failed replacement attempt and verify import-only retention still survives completely.
            let failingRestore = Self.makeService(
                database: reopened,
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .duringRetentionInsertion {
                        throw TestRestoreError.injected
                    }
                }
            )
            let doomedPlan = try await failingRestore.prepareImport(
                data: Data(Self.sampleV3BackupJSON(title: "Doomed", language: "ENGLISH").utf8)
            )
            await #expect(throws: BackupRestoreFailure.self) {
                _ = try await failingRestore.applyRestore(
                    plan: doomedPlan,
                    confirmation: .confirmReplaceAllPortableData(for: doomedPlan)
                )
            }

            // Repeated live eligibility evaluation dynamically detects both blockers after reopen + migration + failed replace.
            for _ in 1...2 {
                let liveEligibility = try await reopenedExport.evaluateExportEligibility()
                #expect(liveEligibility.isImportOnly)
                #expect(liveEligibility.blockingReasons.count == 2)
                #expect(liveEligibility.blockingReasons.contains {
                    if case .metadataOnlyMedia(let entries) = $0 { return entries.count == 1 }
                    return false
                })
                #expect(liveEligibility.blockingReasons.contains {
                    if case .positiveSeriesRuntime(let entries) = $0 { return entries.count == 1 && entries[0].runtime.value == 48 }
                    return false
                })
                do {
                    _ = try await reopenedExport.exportCanonicalV3()
                    Issue.record("Expected blocked export while import-only facts remain unresolved")
                } catch BackupOperationalExportError.blocked(let blocked) {
                    #expect(blocked.blockingReasons.count == 2)
                }
            }

            // Adding a personal fact to the metadata-only movie resolves the metadata-only blocker dynamically,
            // while positiveSeriesRuntime continues blocking lossy export.
            let metaOnlyID = try await reopened.read { db in
                try PortableStore.resolveMedia(db, reference: try testMediaRef(.movie, 501))
            }
            let resolvedMetaOnlyID = try #require(metaOnlyID)
            try await reopened.write { db in
                try PortableStore.insertMediaFacts(db, id: resolvedMetaOnlyID, facts: .init(favorite: Favorite(addedAt: Self.fixedClockInstant)))
            }
            let afterFactEligibility = try await reopenedExport.evaluateExportEligibility()
            #expect(afterFactEligibility.isImportOnly)
            #expect(afterFactEligibility.blockingReasons.count == 1)
            #expect(afterFactEligibility.blockingReasons.contains {
                if case .positiveSeriesRuntime = $0 { return true }
                return false
            })

            // Removing that personal fact re-exposes the protected metadata-only blocker (never silently dropped as cache).
            try await reopened.write { db in
                try db.execute(sql: "DELETE FROM favorites WHERE media_id = ?", arguments: [resolvedMetaOnlyID.value])
            }
            let afterRemovalEligibility = try await reopenedExport.evaluateExportEligibility()
            #expect(afterRemovalEligibility.blockingReasons.count == 2)

            // Verify byte-ceiling blocking on live export too (tight custom maxEncodedBytes).
            let tightExport = BackupExportService(
                database: reopened,
                clock: { Self.fixedClockInstant },
                maxEncodedBytes: 200
            )
            let tightEligibility = try await tightExport.evaluateExportEligibility()
            #expect(tightEligibility.blockingReasons.contains {
                if case .encodedBytesExceedLimit(let limit, let observed) = $0 {
                    return limit == 200 && observed > 200
                }
                return false
            })
        }
    }

    // MARK: - Shared Helpers

    static func sampleV3BackupJSON(title: String, language: String) -> String {
        """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "77"},
                "externalRefs": [{"source": "TMDB", "externalId": "77"}],
                "mediaType": "MOVIE",
                "title": "\(title)",
                "releaseDate": "2026-06-01",
                "isFavorite": true,
                "favoriteAddedAt": "2026-06-01T10:00:00Z",
                "runtimeMinutes": 110,
                "genres": [{"name": "Sci-Fi", "source": "TMDB", "genreId": 878}]
              }
            ],
            "seasons": [], "episodes": [],
            "library": [{"mediaRef": {"source": "TMDB", "externalId": "77"}, "mediaType": "MOVIE", "addedAt": "2026-06-01T10:00:00Z"}],
            "movieProgress": [{"mediaRef": {"source": "TMDB", "externalId": "77"}, "watchedAt": "2026-06-01T12:00:00.000000001Z", "watchedDate": "2026-06-01"}],
            "seriesProgress": [], "abandonedSeries": [], "episodeProgress": [],
            "ratings": [{"mediaRef": {"source": "TMDB", "externalId": "77"}, "mediaType": "MOVIE", "rating": 8, "ratedAt": "2026-06-01T12:00:00Z", "updatedAt": "2026-06-01T12:00:00Z"}],
            "preferences": {
              "notificationLeadDays": 3,
              "notifyMovieReleases": true,
              "notifySeasonPremieres": false,
              "notifyEpisodeAirings": true,
              "theme": "DARK",
              "language": "\(language)",
              "hideEpisodeSpoilers": true,
              "profileDisplayModes": {
                "watchedMovies": "GRID", "watchedTvSeries": "LIST",
                "watchLaterMovies": "LIST", "watchLaterTvSeries": "GRID",
                "favoritesMovies": "GRID", "favoritesTvSeries": "LIST"
              }
            }
          }
        }
        """
    }

    static func sampleImportOnlyBackupJSON() -> String {
        """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 2,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "501"},
                "externalRefs": [{"source": "TMDB", "externalId": "501"}],
                "mediaType": "MOVIE",
                "title": "Imported Meta Only",
                "genres": []
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "502"},
                "externalRefs": [{"source": "TMDB", "externalId": "502"}],
                "mediaType": "SERIES",
                "title": "Series With Runtime",
                "isFavorite": true,
                "runtimeMinutes": 48,
                "genres": []
              }
            ],
            "seasons": [
              {"mediaRef": {"source": "TMDB", "externalId": "502"}, "externalRef": {"source": "TMDB", "externalId": "5021"}, "seasonNumber": 1, "episodeCount": 1}
            ],
            "episodes": [
              {"seasonRef": {"source": "TMDB", "externalId": "5021"}, "externalRef": {"source": "TMDB", "externalId": "50211"}, "episodeNumber": 1, "title": "Pilot"}
            ],
            "library": [], "movieProgress": [], "seriesProgress": [], "abandonedSeries": [], "episodeProgress": [], "ratings": [],
            "preferences": {"notificationLeadDays": 1, "notifyMovieReleases": true, "notifySeasonPremieres": true, "notifyEpisodeAirings": true}
          }
        }
        """
    }

    static func seedAllSentinelTables(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO media (id, kind, title, original_title, overview, poster_url, release_day, runtime_minutes)
            VALUES
                (10, 'MOVIE', X'53656E74696E656C4D', NULL, NULL, NULL, 100, 95),
                (20, 'SERIES', X'53656E74696E656C53', NULL, NULL, NULL, NULL, 42);
            INSERT INTO media_aliases VALUES
                ('TMDB', 'MOVIE', 9001, 10),
                ('TMDB', 'MOVIE', 9002, 10),
                ('TMDB', 'SERIES', 9001, 20);
            INSERT INTO media_genres VALUES
                (10, 0, X'4472616D61', 'TMDB', 18),
                (20, 0, X'4C6567616379', NULL, NULL);
            INSERT INTO library_membership VALUES (10, 1000, 1), (20, 2000, 2);
            INSERT INTO abandoned_series (media_id) VALUES (20);
            INSERT INTO favorites VALUES (10, 1000, 5), (20, NULL, NULL);
            INSERT INTO ratings VALUES (10, 8, 1000, 0, 1001, 0), (20, 6, 2000, 0, 2000, 9);
            INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (10, 1000, 7, 100);
            INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day) VALUES (20, 2000, 8, 101);
            INSERT INTO retained_media VALUES (10, 2, 'METADATA_ONLY'), (20, 2, 'POSITIVE_SERIES_RUNTIME');
            INSERT INTO seasons (id, media_id, source, external_id, position, air_day, declared_count, is_known_empty)
            VALUES (30, 20, 'TMDB', 9030, 1, 105, 2, 0);
            INSERT INTO episodes (id, season_id, source, external_id, position, title, air_day, runtime_minutes)
            VALUES (40, 30, 'TMDB', 9040, 1, X'457031', 105, 50);
            INSERT INTO episode_viewing VALUES (40, 3000, 123);
            INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES
                (10, NULL, NULL, 'MOVIE_RELEASE', 100),
                (20, 30, NULL, 'SEASON_PREMIERE', 105),
                (20, 30, 40, 'EPISODE_AIRING', 105);
            INSERT INTO season_cache_state VALUES (30, 'ITALIAN', 4000, 0);
            INSERT INTO foundation_media_items VALUES ('sentinel-shell', 'movie', 'Sentinel Shell', 2020, 'planned', NULL, 5000, 0);
            """)
        try PortableStore.setPreferences(db, PortablePreferences(
            theme: .dark,
            language: .english,
            hideEpisodeSpoilers: false,
            displayModes: .init(watchedMovies: .grid, favoritesTvSeries: .grid),
            notificationLeadDays: .three,
            notifyMovieReleases: false,
            notifySeasonPremieres: false,
            notifyEpisodeAirings: true
        ))
    }

    static func fullDatabaseDump(_ db: Database) throws -> [String: [String]] {
        let tables = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
              AND name NOT IN ('grdb_migrations', 'restore_state')
            ORDER BY name
            """)
        var dump: [String: [String]] = [:]
        for table in tables {
            let columns = try String.fetchAll(
                db,
                sql: "SELECT name FROM pragma_table_info(?) ORDER BY cid",
                arguments: [table]
            )
            let expr = columns.map { "quote(\"\($0)\")" }.joined(separator: " || '|' || ")
            dump[table] = try String.fetchAll(db, sql: "SELECT \(expr) FROM \"\(table)\" ORDER BY rowid")
        }
        return dump
    }
}

private enum TestRestoreError: Error, Equatable {
    case injected
}
