import Foundation
import GRDB
import os
import Testing
@testable import Bingee

struct ExportEligibilityAndCodecR3Tests {
    private static let utc = TimeZone(secondsFromGMT: 0)!

    // MARK: - Section 4: Authoritative Live Export Eligibility

    @Test func liveEligibilityExcludesDisposableCacheAtMediaRecordCapBoundary() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let clock = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

        // Seed exactly 50,000 eligible favorite movies (v3 media cap) + 5 disposable cache movies (50,005 raw rows).
        try await db.write { sql in
            try sql.execute(sql: """
                WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM seq WHERE i < 50005)
                INSERT INTO media (id, kind, title) SELECT i, 'MOVIE', X'4D' FROM seq;
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) SELECT 'TMDB', 'MOVIE', id, id, 0 FROM media;
                INSERT INTO favorites SELECT id, NULL, NULL FROM media WHERE id <= 50000;
                """)
        }

        #expect(try await db.read(PortableStore.recordCounts).media == 50_005)
        let exporter = BackupExportService(database: db, clock: { clock })

        let atCap = try await exporter.evaluateExportEligibility()
        #expect(atCap.isExportable)
        #expect(!atCap.isImportOnly)
        #expect(!atCap.isTemporarilyBlocked)
        let exported = try await exporter.exportCanonicalV3()
        #expect(exported.counts.media == 50_000)
        #expect(atCap.estimatedEncodedBytes == exported.data.count)

        // Making one disposable row eligible crosses the 50,000 v3 media cap; still excludes remaining 4 disposable rows.
        try await db.write { sql in
            try sql.execute(sql: "INSERT INTO favorites VALUES (50001, NULL, NULL)")
        }
        let overCap = try await exporter.evaluateExportEligibility()
        #expect(!overCap.isExportable && overCap.isImportOnly && !overCap.isTemporarilyBlocked)
        #expect(overCap.blockingReasons == [.recordCapExceeded(collection: .media, actual: 50_001, limit: 50_000)])
        await #expect(throws: BackupOperationalExportError.blocked(overCap)) {
            _ = try await exporter.exportCanonicalV3()
        }
    }

    @Test func liveEligibilityCoversSimultaneousBlockersExactByteBoundsAndClockRecovery() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let watchedDay = CivilDate(year: 2026, month: 6, day: 3)!
        let cutoff = watchedDay.utcPlus14Midnight
        let beforeCutoff = cutoff.adding(nanoseconds: -1)!
        let runtime = try #require(RuntimeMinutes(47))

        // Seed:
        // 1. Tracked movie with watchedDate -> triggers D-02.3 cutoff before `cutoff`.
        // 2. Protected imported metadata-only movie.
        // 3. Protected imported series with positive runtime.
        // 4. Legacy series with 100,001 episodes and 100,001 episode viewings.
        // 5. Ordinary disposable cache movie (must stay excluded).
        let metaOnlyRef = try testMediaRef(.movie, 2)
        let runtimeRef = try testMediaRef(.tvSeries, 3)

        try await db.write { sql in
            let tracked = try PortableStore.insertMedia(sql, metadata: testMetadata([testMediaRef(.movie, 1)], title: ExactText("Tracked Movie")))
            try PortableStore.insertMediaFacts(sql, id: tracked, facts: .init(
                movieViewing: MovieViewing(watchedAt: beforeCutoff, watchedDate: watchedDay)
            ))
            _ = try PortableStore.insertMedia(
                sql,
                metadata: testMetadata([metaOnlyRef], title: ExactText("Protected Meta")),
                retention: PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly])
            )
            _ = try PortableStore.insertMedia(
                sql,
                metadata: testMetadata([runtimeRef], title: ExactText("Protected Runtime Series"), runtime: runtime),
                retention: PortableStore.ImportRetention(sourceVersion: .v2, reasons: [.metadataOnly, .positiveSeriesRuntime])
            )
            let legacySeries = try PortableStore.insertMedia(sql, metadata: testMetadata([testMediaRef(.tvSeries, 4)], title: ExactText("Legacy")))
            _ = try PortableStore.insertMedia(sql, metadata: testMetadata([testMediaRef(.movie, 5)], title: ExactText("Disposable")))
            try sql.execute(sql: """
                INSERT INTO seasons (id, media_id, source, external_id, position, declared_count) VALUES (1, ?, 'TMDB', 1, 1, 100001);
                WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM seq WHERE i < 100001)
                INSERT INTO episodes (id, season_id, source, external_id, position, title)
                    SELECT i, 1, 'TMDB', i, i, X'45' FROM seq;
                INSERT INTO episode_viewing SELECT id, 1700000000, 0 FROM episodes;
                """, arguments: [legacySeries.value])
        }

        let clockState = OSAllocatedUnfairLock(initialState: beforeCutoff)
        let tightExporter = BackupExportService(
            database: db,
            clock: { clockState.withLock { $0 } },
            maxEncodedBytes: 256
        )

        // All 6 blockers must be reported simultaneously and agree exactly between eligibility and export.
        let combined = try await tightExporter.evaluateExportEligibility()
        #expect(!combined.isExportable)
        #expect(combined.isImportOnly)
        #expect(combined.isTemporarilyBlocked)
        #expect(combined.estimatedEncodedBytes == nil)
        #expect(combined.temporaryReasons == [.watchedDateCutoff(exportedAt: beforeCutoff, earliestSafeExportAt: cutoff)])
        #expect(combined.blockingReasons.contains(.episodesExceedV3Limit(actual: 100_001, limit: 100_000)))
        #expect(combined.blockingReasons.contains(.episodeProgressExceedV3Limit(actual: 100_001, limit: 100_000)))
        #expect(combined.blockingReasons.contains(.metadataOnlyMedia([
            .init(reference: metaOnlyRef, sourceVersion: .v2),
            .init(reference: runtimeRef, sourceVersion: .v2)
        ])))
        #expect(combined.blockingReasons.contains(.positiveSeriesRuntime([
            .init(reference: runtimeRef, runtime: runtime, sourceVersion: .v2)
        ])))
        #expect(combined.blockingReasons.contains {
            if case .encodedBytesExceedLimit(let limit, let observed) = $0 { return limit == 256 && observed > 256 }
            return false
        })
        #expect(combined.blockingReasons.count == 6)
        #expect(combined.importOnlyReasons.count == 5)
        await #expect(throws: BackupOperationalExportError.blocked(combined)) {
            _ = try await tightExporter.exportCanonicalV3()
        }

        // Clock recovery while structural blockers remain: temporary cutoff clears, all 5 structural blockers remain.
        clockState.withLock { $0 = cutoff }
        let afterClockOnly = try await tightExporter.evaluateExportEligibility()
        #expect(!afterClockOnly.isExportable)
        #expect(afterClockOnly.isImportOnly)
        #expect(!afterClockOnly.isTemporarilyBlocked)
        #expect(afterClockOnly.temporaryReasons.isEmpty)
        #expect(afterClockOnly.blockingReasons == combined.importOnlyReasons)
        await #expect(throws: BackupOperationalExportError.blocked(afterClockOnly)) {
            _ = try await tightExporter.exportCanonicalV3()
        }

        // Remove structural blockers (keep tracked movie + disposable cache movie); verify exact byte ceiling and clock recovery.
        try await db.write { sql in
            try sql.execute(sql: "DELETE FROM media WHERE id IN (2, 3, 4)")
        }
        let normalExporter = BackupExportService(database: db, clock: { clockState.withLock { $0 } })
        clockState.withLock { $0 = beforeCutoff }
        let tempOnly = try await normalExporter.evaluateExportEligibility()
        #expect(!tempOnly.isExportable && !tempOnly.isImportOnly && tempOnly.isTemporarilyBlocked)
        #expect(tempOnly.blockingReasons == [.watchedDateCutoff(exportedAt: beforeCutoff, earliestSafeExportAt: cutoff)])
        #expect(tempOnly.estimatedEncodedBytes == nil)

        clockState.withLock { $0 = cutoff }
        let recovered = try await normalExporter.evaluateExportEligibility()
        #expect(recovered.isExportable && !recovered.isImportOnly && !recovered.isTemporarilyBlocked)
        let exactOutput = try await normalExporter.exportCanonicalV3()
        #expect(exactOutput.counts.media == 1)
        #expect(recovered.estimatedEncodedBytes == exactOutput.data.count)

        // Exact configured ceiling passes; 1 byte below blocks and agrees with exportCanonicalV3().
        let exactCeilingExporter = BackupExportService(database: db, clock: { cutoff }, maxEncodedBytes: exactOutput.data.count)
        let exactVerdict = try await exactCeilingExporter.evaluateExportEligibility()
        #expect(exactVerdict.isExportable && exactVerdict.estimatedEncodedBytes == exactOutput.data.count)
        #expect(try await exactCeilingExporter.exportCanonicalV3().data == exactOutput.data)

        let oneBelowExporter = BackupExportService(database: db, clock: { cutoff }, maxEncodedBytes: exactOutput.data.count - 1)
        let oneBelowVerdict = try await oneBelowExporter.evaluateExportEligibility()
        #expect(oneBelowVerdict.blockingReasons == [
            .encodedBytesExceedLimit(limit: exactOutput.data.count - 1, minimumObservedBytes: exactOutput.data.count)
        ])
        await #expect(throws: BackupOperationalExportError.blocked(oneBelowVerdict)) {
            _ = try await oneBelowExporter.exportCanonicalV3()
        }

        // Combined temporary cutoff + 1-byte-below configured ceiling on the exact same DB!
        let combinedSmallExporter = BackupExportService(database: db, clock: { beforeCutoff }, maxEncodedBytes: exactOutput.data.count - 1)
        let combinedSmall = try await combinedSmallExporter.evaluateExportEligibility()
        #expect(combinedSmall.isImportOnly && combinedSmall.isTemporarilyBlocked)
        #expect(combinedSmall.blockingReasons == [
            .watchedDateCutoff(exportedAt: beforeCutoff, earliestSafeExportAt: cutoff),
            .encodedBytesExceedLimit(limit: exactOutput.data.count - 1, minimumObservedBytes: exactOutput.data.count)
        ])
        await #expect(throws: BackupOperationalExportError.blocked(combinedSmall)) {
            _ = try await combinedSmallExporter.exportCanonicalV3()
        }
    }

    // MARK: - Sections 8 & 9: Explicit Export Timestamp, Combined Blockers, and Limit Clamping

    @Test func directCodecUsesExplicitExportTimestampAndForwardsClampedLimits() async throws {
        // Historical backup accepted under BACKUP-002 local-day rule: exportedAt 2026-06-01T00:00:00Z < 2026-06-02 UTC+14 midnight (2026-06-01T10:00:00Z).
        let historicalExportedAt = PortableInstant(iso8601: "2026-06-01T00:00:00Z")!
        let watchedDay = CivilDate(year: 2026, month: 6, day: 2)!
        let cutoff = watchedDay.utcPlus14Midnight
        let beforeCutoff = cutoff.adding(nanoseconds: -1)!
        let newExportedAt = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

        let historicalJSON = """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-01T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"Historical","genres":[]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[{"mediaRef":{"source":"TMDB","externalId":"1"},"watchedAt":"2026-06-01T00:00:00Z","watchedDate":"2026-06-02"}],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """
        let inputData = Data(historicalJSON.utf8)
        let context = RestoreValidationContext(restoreInstant: newExportedAt, restoreLocalDate: watchedDay)
        let snapshot = try BackupCodec.importBackup(data: inputData, context: context)
        #expect(snapshot.exportedAt == historicalExportedAt)
        #expect(snapshot.exportEligibility.isExportable)

        // New export with explicit safe timestamp succeeds, emits that timestamp, and preserves personal watchedDate.
        let atCutoffBytes = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: cutoff)
        let atNewBytes = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: newExportedAt)
        #expect(String(decoding: atCutoffBytes, as: UTF8.self).contains(#""exportedAt":"2026-06-01T10:00:00Z""#))
        #expect(String(decoding: atNewBytes, as: UTF8.self).contains(#""exportedAt":"2026-06-02T12:00:00Z""#))
        #expect(String(decoding: atNewBytes, as: UTF8.self).contains(#""watchedDate":"2026-06-02""#))

        // Explicitly requesting historical timestamp or cutoff - 1 ns blocks with exact cutoff boundary.
        for early in [historicalExportedAt, beforeCutoff] {
            #expect(throws: BackupExportError.blocked(.init(blockedBy:
                .watchedDateCutoff(exportedAt: early, earliestSafeExportAt: cutoff)
            ))) {
                _ = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: early)
            }
        }

        // Combined cutoff + tight custom limit in both validateForExport and exportCanonicalV3.
        let graph = PortableBackupGraph(
            media: snapshot.media.map { .init(metadata: $0.metadata, facts: $0.facts, retention: $0.retention) },
            preferences: snapshot.preferences
        )
        let tightLimit = atCutoffBytes.count - 1
        let validatedExact = try BackupCodec.validateForExport(graph, exportedAt: cutoff, maxEncodedBytes: atCutoffBytes.count)
        let encodedWithSnap = try CanonicalBackupV3Encoder.encodeWithSnapshot(graph, exportedAt: cutoff, maxEncodedBytes: atCutoffBytes.count)
        #expect(encodedWithSnap.data == atCutoffBytes)
        #expect(encodedWithSnap.snapshot.exportEligibility == validatedExact.exportEligibility)
        #expect(encodedWithSnap.snapshot.exportEligibility.estimatedEncodedBytes == atCutoffBytes.count)

        let validatedTight = try BackupCodec.validateForExport(graph, exportedAt: beforeCutoff, maxEncodedBytes: tightLimit)
        let expectedCombined = BackupExportEligibility(blockedBy:
            .watchedDateCutoff(exportedAt: beforeCutoff, earliestSafeExportAt: cutoff),
            .encodedBytesExceedLimit(limit: tightLimit, minimumObservedBytes: atCutoffBytes.count)
        )
        #expect(validatedTight.exportEligibility == expectedCombined)
        #expect(throws: BackupExportError.blocked(expectedCombined)) {
            _ = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: beforeCutoff, maxEncodedBytes: tightLimit)
        }
        #expect(throws: BackupExportError.blocked(expectedCombined)) {
            _ = try BackupCodec.exportCanonicalV3(graph, exportedAt: beforeCutoff, maxEncodedBytes: tightLimit)
        }

        // Custom limit below production ceiling forwarded through all 4 BackupCodec.importBackup overloads:
        // inputData fits in `inputData.count`, but canonical expansion (6 explicit nulls = +118 bytes) exceeds `tightLimit`!
        #expect(inputData.count < tightLimit && atNewBytes.count == tightLimit + 1)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("bingee-r3-codec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("historical.json")
        try inputData.write(to: fileURL)

        var source = MemoryBackupByteSource(inputData)
        let importedViaAllRoutes = [
            try BackupCodec.importBackup(data: inputData, context: context, maxBytes: tightLimit),
            try BackupCodec.importBackup(fileURL: fileURL, context: context, maxBytes: tightLimit),
            try await BackupCodec.importBackupAsync(fileURL: fileURL, context: context, maxBytes: tightLimit),
            try BackupCodec.importBackup(from: &source, context: context, maxBytes: tightLimit)
        ]
        for snap in importedViaAllRoutes {
            #expect(snap.exportEligibility.isImportOnly)
            #expect(snap.exportEligibility.blockingReasons == [
                .encodedBytesExceedLimit(limit: tightLimit, minimumObservedBytes: atNewBytes.count)
            ])
        }

        // Exact configured limit passes cleanly across import and restore; unacknowledged over-limit restore leaves DB unchanged.
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
        let sentinelDump = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        let tightRestore = BackupRestoreService(database: db, clock: { newExportedAt }, timeZone: { Self.utc }, maxEncodedBytes: tightLimit)
        let blockedPlan = try await tightRestore.prepareImport(data: inputData)
        #expect(blockedPlan.requiresImportOnlyConfirmation)
        await #expect(throws: BackupRestoreFailure.confirmationInvalid(.importOnlyAcknowledgmentRequired([
            .encodedBytesExceedLimit(limit: tightLimit, minimumObservedBytes: atNewBytes.count)
        ]))) {
            _ = try await tightRestore.applyRestore(plan: blockedPlan, confirmation: .confirmReplaceAllPortableData(for: blockedPlan))
        }
        #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == sentinelDump)

        let ackOutcome = try await tightRestore.applyRestore(
            plan: blockedPlan,
            confirmation: .confirmReplaceAllPortableDataAllowingImportOnly(
                for: blockedPlan,
                acknowledgingReasons: blockedPlan.preview.exportEligibility.importOnlyReasons
            )
        )
        #expect(ackOutcome.didCommitDatabaseChanges)
        try await db.read { sql throws in
            let storedDay = try Int64.fetchOne(sql, sql: "SELECT watched_day FROM movie_viewing")
            #expect(storedDay == watchedDay.epochDay)
        }

        // Configurable test limit ABOVE production protocol ceiling cannot weaken 52,428,800-byte limit.
        let oversized = Data(repeating: 0x20, count: BackupLimits.maxEncodedBytes + 1)
        let inflatedLimit = BackupLimits.maxEncodedBytes + 1_000_000
        #expect(throws: BackupFailure.self) {
            _ = try BackupInputReader.acquire(data: oversized, maxBytes: inflatedLimit)
        }
        var oversizedSource = MemoryBackupByteSource(oversized)
        do {
            _ = try BackupCodec.importBackup(from: &oversizedSource, context: context, maxBytes: inflatedLimit)
            Issue.record("Expected protocol ceiling enforcement despite inflated caller limit")
        } catch let failure as BackupFailure {
            #expect(failure.category == .tooLarge && failure.code == .byteLimitExceeded)
        }
    }

    // MARK: - Section 10: Preview Presenter Normalizations, Blockers, and Diagnostic Distinctions

    @Test func presenterLocalizesAllSevenNormalizationsAllEightBlockersAndDiagnosticDistinctions() throws {
        // Build a valid noncanonical legacy v2 backup triggering ALL 7 normalization counters (both singular=1 and plural=2).
        for count in [1, 2] {
            let mediaItems: String
            if count == 1 {
                mediaItems = """
                {"primaryRef":{"source":"TMDB","externalId":"0010"},"externalRefs":[{"source":"TMDB","externalId":"0010"}],"mediaType":"MOVIE","title":"Norm 1","posterUrl":"https://example.com/bad.jpg","runtimeMinutes":1e2,"genres":[{"name":"LegacyLabel"}],"extraIgnored":true}
                """
            } else {
                mediaItems = """
                {"primaryRef":{"source":"TMDB","externalId":"0010"},"externalRefs":[{"source":"TMDB","externalId":"0010"}],"mediaType":"MOVIE","title":"Norm 1","posterUrl":"https://example.com/bad1.jpg","runtimeMinutes":1e2,"genres":[{"name":"Legacy1"}],"extraIgnored1":true},
                {"primaryRef":{"source":"TMDB","externalId":"0020"},"externalRefs":[{"source":"TMDB","externalId":"0020"}],"mediaType":"MOVIE","title":"Norm 2","posterUrl":"https://example.com/bad2.jpg","runtimeMinutes":2.0,"genres":[{"name":"Legacy2"}],"extraIgnored2":true}
                """
            }
            let libraryItems: String
            if count == 1 {
                libraryItems = """
                {"mediaRef":{"source":"TMDB","externalId":"10"},"mediaType":"MOVIE","addedAt":"2026-06-01T14:00:00+02:00"}
                """
            } else {
                libraryItems = """
                {"mediaRef":{"source":"TMDB","externalId":"10"},"mediaType":"MOVIE","addedAt":"2026-06-01T14:00:00+02:00"},
                {"mediaRef":{"source":"TMDB","externalId":"20"},"mediaType":"MOVIE","addedAt":"2026-06-01T15:00:00+02:00"}
                """
            }
            let json = """
            {
              "formatId": "bingee-backup",
              "schemaVersion": 2,
              "exportedAt": "2026-06-02T00:00:00Z",
              "data": {
                "media": [\(mediaItems)],
                "seasons": [],
                "episodes": [],
                "library": [\(libraryItems)],
                "movieProgress": [],
                "episodeProgress": [],
                "ratings": [],
                "preferences": {"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}
              }
            }
            """
            let snap = try BackupCodec.importBackup(data: Data(json.utf8), context: BackupTestJSON.defaultRestoreContext())
            // Accepted normalization is distinct from malformed input and import-only restrictions.
            #expect(snap.exportEligibility.isExportable)
            #expect(!snap.preview.requiresImportOnlyConfirmation)
            #expect(snap.normalizations.legacyPreferencesDefaulted)
            #expect(snap.normalizations.tmdbLeadingZerosCount == count * 2)
            #expect(snap.normalizations.nonCanonicalNumericCount == count)
            #expect(snap.normalizations.nonCanonicalInstantCount == count)
            #expect(snap.normalizations.unsupportedArtworkStrippedCount == count)
            #expect(snap.normalizations.legacyGenreIdentityOmittedCount == count)
            #expect(snap.normalizations.unknownFieldsIgnoredCount == count)

            let en = BackupPreviewPresenter.present(snap.preview, language: .english)
            let it = BackupPreviewPresenter.present(snap.preview, language: .italian)
            #expect(en.importOnlyWarning == nil && it.importOnlyWarning == nil)
            #expect(en.blockingReasonDescriptions.isEmpty && it.blockingReasonDescriptions.isEmpty)
            #expect(en.normalizationDescriptions.count == 7)
            #expect(it.normalizationDescriptions.count == 7)
            for idx in 0..<7 {
                #expect(!en.normalizationDescriptions[idx].isEmpty)
                #expect(!it.normalizationDescriptions[idx].isEmpty)
                #expect(!en.normalizationDescriptions[idx].hasPrefix("backup.normalization."))
                #expect(!it.normalizationDescriptions[idx].hasPrefix("backup.normalization."))
                #expect(en.normalizationDescriptions[idx] != it.normalizationDescriptions[idx])
            }
        }

        // All 8 BackupExportBlockingReason cases localize cleanly in EN and IT.
        let movieRef = try testMediaRef(.movie, 1)
        let seriesRef = try testMediaRef(.tvSeries, 2)
        let cutoff = PortableInstant(iso8601: "2026-06-02T10:00:00Z")!
        let earlier = cutoff.adding(nanoseconds: -1)!
        let allReasons: [BackupExportBlockingReason] = [
            .episodesExceedV3Limit(actual: 100_001, limit: 100_000),
            .episodeProgressExceedV3Limit(actual: 100_002, limit: 100_000),
            .recordCapExceeded(collection: .media, actual: 50_001, limit: 50_000),
            .metadataOnlyMedia([.init(reference: movieRef, sourceVersion: .v2)]),
            .positiveSeriesRuntime([.init(reference: seriesRef, runtime: try #require(RuntimeMinutes(45)), sourceVersion: .v2)]),
            .watchedDateCutoff(exportedAt: earlier, earliestSafeExportAt: cutoff),
            .encodedBytesExceedLimit(limit: 52_428_800, minimumObservedBytes: 52_428_801),
            .unsupportedExternalProvider(path: "$.data.media[0]", provider: .imdb)
        ]
        for reason in allReasons {
            let en = BackupPreviewPresenter.describeBlockingReason(reason, language: .english)
            let it = BackupPreviewPresenter.describeBlockingReason(reason, language: .italian)
            #expect(!en.isEmpty && !en.hasPrefix("backup.blocking."))
            #expect(!it.isEmpty && !it.hasPrefix("backup.blocking."))
            #expect(en != it)
            if case .watchedDateCutoff = reason {
                #expect(en.contains(cutoff.iso8601) && it.contains(cutoff.iso8601))
            }
        }

        // Temporary cutoff alone is NOT an import-only warning in preview presentation, while structural blockers ARE.
        let minimalSnap = try BackupCodec.importBackup(data: BackupTestJSON.minimalV3(), context: BackupTestJSON.defaultRestoreContext())
        let tempPreview = BackupImportPreview(
            sourceVersion: .v3,
            exportedAt: earlier,
            counts: minimalSnap.counts,
            favoriteCount: 0,
            preferences: minimalSnap.preferences,
            normalizations: BackupNormalizationSummary(),
            exportEligibility: BackupExportEligibility(blockedBy:
                .watchedDateCutoff(exportedAt: earlier, earliestSafeExportAt: cutoff)
            )
        )
        #expect(!tempPreview.requiresImportOnlyConfirmation)
        #expect(tempPreview.exportEligibility.isTemporarilyBlocked)
        #expect(!tempPreview.exportEligibility.isImportOnly)
        let tempPresented = BackupPreviewPresenter.present(tempPreview, language: .english)
        #expect(tempPresented.importOnlyWarning == nil)
        #expect(tempPresented.blockingReasonDescriptions.isEmpty)

        // Malformed input vs defensive parser-limit rejection distinction (D-02.1).
        let syntaxFailure = BackupFailure(category: .malformedJSON, stage: .parse, code: .jsonSyntaxError, detail: "syntax")
        #expect(!syntaxFailure.code.isDefensiveParserLimit)
        let limitCodes: [BackupDiagnosticCode] = [
            .nestingDepthExceeded, .tokenComplexityExceeded, .numericTokenTooLong, .objectKeyTooLong, .tooManyUnknownKeys
        ]
        for lang in [PortablePreferences.Language.english, .italian] {
            let syntaxText = BackupPreviewPresenter.describeFailure(syntaxFailure, language: lang)
            for code in limitCodes {
                #expect(code.isDefensiveParserLimit)
                let limitFailure = BackupFailure(category: .malformedJSON, stage: .parse, code: code, detail: "limit")
                let limitText = BackupPreviewPresenter.describeFailure(limitFailure, language: lang)
                #expect(!limitText.isEmpty && !limitText.hasPrefix("backup.error."))
                #expect(limitText != syntaxText)
            }
        }
    }
}
