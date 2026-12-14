import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupConcurrencyAndLiveExportTests {
    private static let fixedClock = PortableInstant(iso8601: "2026-06-02T12:00:00Z")!

    // MARK: - Section 12: Operational Live Export & Atomic File Publication

    @Test func liveExportIncludesAllEligibleFactsExcludesDisposableCacheAndPublishesAtomically() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            let watchedAt = try #require(PortableInstant(iso8601: "2026-06-01T12:00:00.000000123Z"))
            let ratedAt = try #require(PortableInstant(iso8601: "2026-06-01T10:00:00Z"))
            let addedAt = try #require(PortableInstant(iso8601: "2026-06-01T09:00:00Z"))
            let personalRating = try #require(PersonalRating(value: 9, ratedAt: ratedAt, updatedAt: watchedAt))
            let movieWatchedDate = try #require(CivilDate(iso8601: "2026-05-31"))
            let seasonOne = try #require(SeasonNumber(1))
            let epOne = try #require(EpisodeNumber(1))
            let epTwo = try #require(EpisodeNumber(2))
            let twoEpisodeCoverage = try #require(SeasonCoverage(declaredEpisodeCount: 2))
            let oneEpisodeCoverage = try #require(SeasonCoverage(declaredEpisodeCount: 1))

            try await database.write { db in
                // 1. Out-of-library movie with rating only -> MUST be exported.
                let ratedOnlyID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 10)], title: ExactText("Rated Outside Library")))
                try PortableStore.insertMediaFacts(db, id: ratedOnlyID, facts: .init(
                    rating: personalRating
                ))

                // 2. Out-of-library movie with favorite only -> MUST be exported.
                let favOnlyID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 20)], title: ExactText("Favorite Outside Library")))
                try PortableStore.insertMediaFacts(db, id: favOnlyID, facts: .init(favorite: Favorite(addedAt: addedAt)))

                // 3. Out-of-library movie with movieProgress only -> MUST be exported.
                let movieProgID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 30)], title: ExactText("Watched Outside Library")))
                try PortableStore.insertMediaFacts(db, id: movieProgID, facts: .init(movieViewing: MovieViewing(watchedAt: watchedAt, watchedDate: movieWatchedDate)))

                // 4. Out-of-library series with historical seriesCompletion only -> MUST be exported.
                let seriesCompID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.tvSeries, 40)], title: ExactText("Completed Outside Library")))
                try PortableStore.insertMediaFacts(db, id: seriesCompID, facts: .init(seriesCompletion: SeriesCompletion(completedAt: watchedAt, watchedDate: nil)))

                // 5. Out-of-library series with episodeProgress only -> MUST be exported with all its seasons/episodes.
                let epSeriesRef = try testMediaRef(.tvSeries, 50)
                _ = try PortableStore.insertMedia(db, metadata: try testMetadata([epSeriesRef], title: ExactText("Episode Watched Outside Library")))
                let seasonRef = SeasonReference(identifier: try testIdentifier("501"))
                let seasonID = try PortableStore.insertSeason(
                    db,
                    identity: try #require(SeasonIdentity(reference: seasonRef, series: epSeriesRef, number: seasonOne)),
                    metadata: .init(),
                    coverage: twoEpisodeCoverage
                )
                let ep1ID = try PortableStore.insertEpisode(
                    db,
                    identity: EpisodeIdentity(reference: EpisodeReference(identifier: try testIdentifier("5011")), season: seasonRef, number: epOne),
                    metadata: .init(title: ExactText("Watched Ep"))
                )
                _ = try PortableStore.insertEpisode(
                    db,
                    identity: EpisodeIdentity(reference: EpisodeReference(identifier: try testIdentifier("5012")), season: seasonRef, number: epTwo),
                    metadata: .init(title: ExactText("Unwatched Sibling"))
                )
                try PortableStore.insertEpisodeViewing(db, id: ep1ID, viewing: EpisodeViewing(watchedAt: watchedAt))
                // Add disposable cache freshness on season 501 (must be excluded from export).
                try db.execute(sql: "INSERT INTO season_cache_state VALUES (?, 'ENGLISH', 1000, 0)", arguments: [seasonID.value])

                // 6. Library member abandoned series -> MUST be exported.
                let abandonedID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.tvSeries, 60)], title: ExactText("Abandoned Member")))
                try PortableStore.insertMediaFacts(db, id: abandonedID, facts: .init(membership: LibraryMembership(addedAt: addedAt), isAbandoned: true))

                // 7. Ordinary disposable cache-only media + cached season/episode (no personal facts, no retention) -> MUST be excluded!
                let cacheSeriesRef = try testMediaRef(.tvSeries, 900)
                _ = try PortableStore.insertMedia(db, metadata: try testMetadata([cacheSeriesRef], title: ExactText("Ordinary Disposable Cache")))
                let cacheSeasonRef = SeasonReference(identifier: try testIdentifier("9001"))
                _ = try PortableStore.insertSeason(
                    db,
                    identity: try #require(SeasonIdentity(reference: cacheSeasonRef, series: cacheSeriesRef, number: seasonOne)),
                    metadata: .init(),
                    coverage: oneEpisodeCoverage
                )
                _ = try PortableStore.insertEpisode(
                    db,
                    identity: EpisodeIdentity(reference: EpisodeReference(identifier: try testIdentifier("90011")), season: cacheSeasonRef, number: epOne),
                    metadata: .init(title: ExactText("Cached Unwatched Ep"))
                )
                // Add technical shell row (must be excluded).
                try db.execute(sql: "INSERT INTO foundation_media_items VALUES ('shell', 'movie', 'Shell', NULL, 'planned', NULL, 0, 0)")

                try PortableStore.setPreferences(db, testPreferences)
            }

            let exportService = BackupExportService(database: database, clock: { Self.fixedClock })
            let eligibility = try await exportService.evaluateExportEligibility()
            #expect(eligibility.isExportable)

            let exported = try await exportService.exportCanonicalV3()
            #expect(exported.exportedAt == Self.fixedClock)
            #expect(exported.counts.media == 6) // disposable cache #7 excluded!
            #expect(exported.counts.seasons == 1)
            #expect(exported.counts.episodes == 2)
            #expect(exported.counts.library == 1)
            #expect(exported.counts.ratings == 1)
            #expect(exported.counts.movieProgress == 1)
            #expect(exported.counts.seriesProgress == 1)
            #expect(exported.counts.abandonedSeries == 1)
            #expect(exported.counts.episodeProgress == 1)
            #expect(exported.favoriteCount == 1)
            #expect(exported.preferences == testPreferences)

            let rawJSON = String(decoding: exported.data, as: UTF8.self)
            #expect(!rawJSON.contains("Ordinary Disposable Cache"))
            #expect(!rawJSON.contains("Cached Unwatched Ep"))
            #expect(!rawJSON.contains("foundation_media_items"))
            #expect(!rawJSON.contains("season_cache_state"))

            // Safe atomic file publication: create, replace, and fail-safe existing-destination preservation.
            let outDir = dbURL.deletingLastPathComponent().appendingPathComponent("exports", isDirectory: true)
            let destFile = outDir.appendingPathComponent("bingee-backup.json")
            let fileResult = try await exportService.exportCanonicalV3(to: destFile)
            #expect(fileResult.byteCount == exported.data.count)
            #expect(try Data(contentsOf: destFile) == exported.data)

            // Zero leftover temporary files.
            let filesAfterSuccess = try FileManager.default.contentsOfDirectory(atPath: outDir.path)
            #expect(filesAfterSuccess == ["bingee-backup.json"])

            // Failed file publication (fault after temp write before atomic rename): original destination stays intact & temp cleaned up.
            let existingSentinelBytes = Data("existing-valid-backup".utf8)
            try existingSentinelBytes.write(to: destFile)
            let failingPublisher = BackupExportService(
                database: database,
                clock: { Self.fixedClock },
                fileFaultInjector: ExportFileFaultInjector { stage, tempURL in
                    if stage == .afterTempWriteBeforePublish {
                        #expect(FileManager.default.fileExists(atPath: tempURL.path))
                        throw TestExportFailure.diskFull
                    }
                }
            )
            do {
                _ = try await failingPublisher.exportCanonicalV3(to: destFile)
                Issue.record("Expected filePublicationFailed")
            } catch BackupOperationalExportError.filePublicationFailed {
                // Expected.
            }
            #expect(try Data(contentsOf: destFile) == existingSentinelBytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path) == ["bingee-backup.json"])

            // Blocked export (tight byte ceiling): existing destination stays untouched and zero temp files created.
            let blockedPublisher = BackupExportService(
                database: database,
                clock: { Self.fixedClock },
                maxEncodedBytes: 128
            )
            do {
                _ = try await blockedPublisher.exportCanonicalV3(to: destFile)
                Issue.record("Expected blocked export")
            } catch BackupOperationalExportError.blocked(let blocked) {
                #expect(blocked.blockingReasons.contains {
                    if case .encodedBytesExceedLimit = $0 { return true }
                    return false
                })
            }
            #expect(try Data(contentsOf: destFile) == existingSentinelBytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path) == ["bingee-backup.json"])

            // Long valid filename (230 bytes, < NAME_MAX 255) must not fail with ENAMETOOLONG on temp file creation.
            let longName = String(repeating: "a", count: 225) + ".json"
            let longDestFile = outDir.appendingPathComponent(longName, isDirectory: false)
            let longResult = try await exportService.exportCanonicalV3(to: longDestFile)
            #expect(longResult.byteCount == exported.data.count)
            #expect(try Data(contentsOf: longDestFile) == exported.data)
            let filesAfterLong = try FileManager.default.contentsOfDirectory(atPath: outDir.path).sorted()
            #expect(filesAfterLong == [longName, "bingee-backup.json"].sorted())
        }
    }

    // MARK: - Section 13: All 10 Concurrency & Observation Scenarios (Deterministic Barriers)

    @Test(.timeLimit(.minutes(1))) func concurrentReadersObserversExportsQueuedWritersAndOverlappingRestoresRemainConsistent() async throws {
        try await withDatabaseLocation { dbURL in
            let database = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? database.close() }
            try await database.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let initialFence = try await database.captureFence(checkLanguage: true, checkRevision: true)
            let initialDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)

            // Start a post-commit observer before any replacement runs.
            var observer = Optional(
                database.observe { db -> (media: Int, lang: PortablePreferences.Language) in
                    let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM media") ?? 0
                    let lang = try PortableStore.preferences(db).language
                    return (count, lang)
                }.makeAsyncIterator()
            )
            defer { observer = nil }
            let initialObserved = try await observer?.next()
            #expect(initialObserved?.media == 2)
            #expect(initialObserved?.lang == .english)

            // 1. Hold a failing replacement mid-transaction (after delete + partial insert + pref update -> rollback).
            let rollbackGate = SyncBarrier()
            let rollbackService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .duringPreferenceReplacement {
                        try rollbackGate.signalAndWait()
                        throw TestExportFailure.injectedRollback
                    }
                }
            )
            let rollbackPlan = try await rollbackService.prepareImport(
                data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(title: "Rolled Back", language: "ITALIAN").utf8)
            )
            let rollbackTask = Task {
                try await rollbackService.applyRestore(
                    plan: rollbackPlan,
                    confirmation: .confirmReplaceAllPortableData(for: rollbackPlan)
                )
            }
            await rollbackGate.waitUntilSignaled()
            defer { rollbackGate.release() }

            // Scenario 1 (Concurrent reader during replacement): sees 100% intact pre-restore state, zero partial graph.
            let midReadDump = try await database.read(BackupOperationalRestoreTests.fullDatabaseDump)
            #expect(midReadDump == initialDump)

            // Scenario 7 (Second restore request during active restore): immediately rejected with restoreAlreadyInProgress.
            let overlappingService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! }
            )
            await #expect(throws: BackupRestoreFailure.restoreAlreadyInProgress) {
                _ = try await overlappingService.prepareImport(
                    data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(title: "Overlap", language: "ENGLISH").utf8)
                )
            }

            // Scenario 4 (Queued writer using stale generation during failing restore): deterministically proven enqueued on GRDB's writer queue before releasing barrier!
            let rollbackWriterEnqueued = AsyncStream<Void>.makeStream()
            let queuedStaleGenWriter = Task {
                try await database.write(
                    expecting: initialFence,
                    onEnqueued: {
                        rollbackWriterEnqueued.continuation.yield(())
                        rollbackWriterEnqueued.continuation.finish()
                    }
                ) { _ in
                    throw TestExportFailure.unexpectedWriteExecuted
                }
            }
            var rollbackEnqueueIt = rollbackWriterEnqueued.stream.makeAsyncIterator()
            _ = await rollbackEnqueueIt.next()

            rollbackGate.release()
            await #expect(throws: BackupRestoreFailure.self) {
                _ = try await rollbackTask.value
            }
            await #expect(throws: PersistenceError.staleGeneration) {
                try await queuedStaleGenWriter.value
            }
            #expect(try await database.read(BackupOperationalRestoreTests.fullDatabaseDump) == initialDump)

            // 2. Now prepare and execute a COMMITTING replacement held mid-transaction to test concurrent export + observer!
            let commitGate = SyncBarrier()
            let commitService = BackupRestoreService(
                database: database,
                clock: { Self.fixedClock },
                timeZone: { TimeZone(secondsFromGMT: 0)! },
                faultInjector: RestoreFaultInjector { stage, _ in
                    if stage == .duringPreferenceReplacement {
                        try commitGate.signalAndWait()
                    }
                }
            )
            let commitPlan = try await commitService.prepareImport(
                data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(title: "Committed Replacement", language: "ITALIAN").utf8)
            )
            let preCommitFence = try await database.captureFence(checkLanguage: true, checkRevision: true)

            let commitTask = Task {
                try await commitService.applyRestore(
                    plan: commitPlan,
                    confirmation: .confirmReplaceAllPortableData(for: commitPlan)
                )
            }
            await commitGate.waitUntilSignaled()
            defer { commitGate.release() }

            // Scenario 3 (Export concurrent with replacement): sees complete pre-restore state (which has import-only sentinels -> blocked consistently, never partial 1-title state!).
            let exportService = BackupExportService(database: database, clock: { Self.fixedClock })
            let midExportEligibility = try await exportService.evaluateExportEligibility()
            #expect(midExportEligibility.isImportOnly) // sentinel DB had retained metadata-only + positive series runtime!

            // Queued writer using pre-commit fence is proven enqueued on GRDB's writer queue before releasing commit barrier.
            let commitWriterEnqueued = AsyncStream<Void>.makeStream()
            let queuedAfterCommitFence = Task {
                try await database.write(
                    expecting: preCommitFence,
                    onEnqueued: {
                        commitWriterEnqueued.continuation.yield(())
                        commitWriterEnqueued.continuation.finish()
                    }
                ) { _ in
                    throw TestExportFailure.unexpectedWriteExecuted
                }
            }
            var commitEnqueueIt = commitWriterEnqueued.stream.makeAsyncIterator()
            _ = await commitEnqueueIt.next()

            commitGate.release()
            let commitOutcome = try await commitTask.value
            #expect(commitOutcome.didCommitDatabaseChanges)
            await #expect(throws: PersistenceError.staleGeneration) {
                try await queuedAfterCommitFence.value
            }

            // Scenarios 9 & 10 (Observer after rollback & after commit): never received rolled-back state, receives committed (1, .italian).
            let observedAfterCommit = try await observer?.next()
            observer = nil
            #expect(observedAfterCommit?.media == 1)
            #expect(observedAfterCommit?.lang == .italian)

            // Export right after commit sees the complete new 1-movie ITALIAN snapshot cleanly.
            let postExport = try await exportService.exportCanonicalV3()
            #expect(postExport.counts.media == 1)
            #expect(postExport.preferences.language == .italian)

            // 3. Scenarios 2, 5, 6, 8: Export during another mutation + stale revision + stale language + stale import preview.
            let revFence = try await database.captureFence(checkRevision: true)
            let langFence = try await database.captureFence(checkLanguage: true)
            let previewBeforeMutation = try await overlappingService.prepareImport(
                data: Data(BackupOperationalRestoreTests.sampleV3BackupJSON(title: "Stale Preview", language: "ENGLISH").utf8)
            )

            // Hold a read snapshot while a concurrent writer mutates media + language; export read must see consistent pre-mutation revision.
            let readBarrier = SyncBarrier()
            let snapshotReader = Task {
                try await database.read { db -> (Int, PortablePreferences.Language, Int, PortablePreferences.Language) in
                    let count1 = try Int.fetchOne(db, sql: "SELECT count(*) FROM media") ?? 0
                    let lang1 = try PortableStore.preferences(db).language
                    try readBarrier.signalAndWait()
                    let count2 = try Int.fetchOne(db, sql: "SELECT count(*) FROM media") ?? 0
                    let lang2 = try PortableStore.preferences(db).language
                    return (count1, lang1, count2, lang2)
                }
            }
            await readBarrier.waitUntilSignaled()
            defer { readBarrier.release() }

            // Concurrent writer commits while snapshotReader is paused inside its read transaction.
            try await database.write { db in
                let newMovieID = try PortableStore.insertMedia(db, metadata: try testMetadata([try testMediaRef(.movie, 999)], title: ExactText("Mutated")))
                try PortableStore.insertMediaFacts(db, id: newMovieID, facts: .init(favorite: Favorite(addedAt: Self.fixedClock)))
                var updatedPrefs = try PortableStore.preferences(db)
                updatedPrefs = PortablePreferences(
                    theme: updatedPrefs.theme,
                    language: .english,
                    hideEpisodeSpoilers: updatedPrefs.hideEpisodeSpoilers,
                    displayModes: updatedPrefs.displayModes,
                    notificationLeadDays: updatedPrefs.notificationLeadDays,
                    notifyMovieReleases: updatedPrefs.notifyMovieReleases,
                    notifySeasonPremieres: updatedPrefs.notifySeasonPremieres,
                    notifyEpisodeAirings: updatedPrefs.notifyEpisodeAirings
                )
                try PortableStore.setPreferences(db, updatedPrefs)
            }
            readBarrier.release()

            let consistentRead = try await snapshotReader.value
            #expect(consistentRead.0 == 1 && consistentRead.2 == 1)
            #expect(consistentRead.1 == .italian && consistentRead.3 == .italian)

            // Export after mutation sees both the added movie AND English language together (same revision).
            let afterMutationExport = try await exportService.exportCanonicalV3()
            #expect(afterMutationExport.counts.media == 2)
            #expect(afterMutationExport.preferences.language == .english)

            // Stale revision writer, stale language writer, and stale import preview all fail cleanly.
            await #expect(throws: PersistenceError.staleRevision) {
                try await database.write(expecting: revFence) { _ in }
            }
            await #expect(throws: PersistenceError.staleLanguage) {
                try await database.write(expecting: langFence) { _ in }
            }
            await #expect(throws: BackupRestoreFailure.stalePlan(.languageChanged(expectedLanguage: .italian))) {
                _ = try await overlappingService.applyRestore(
                    plan: previewBeforeMutation,
                    confirmation: .confirmReplaceAllPortableData(for: previewBeforeMutation)
                )
            }
        }
    }
}

private enum TestExportFailure: Error, Equatable {
    case diskFull
    case injectedRollback
    case unexpectedWriteExecuted
}
