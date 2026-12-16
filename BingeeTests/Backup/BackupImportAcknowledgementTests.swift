import Foundation
import GRDB
import os
import Testing
@testable import Bingee

@Suite(.serialized)
struct BackupImportAcknowledgementTests {
    private static let instant = PortableInstant(iso8601: "2026-06-02T00:00:00Z")!
    private static let utc = TimeZone(secondsFromGMT: 0)!
    private static let ceiling = 52_428_800

    @Test(.timeLimit(.minutes(10)))
    func originalIA01VectorRequiresAcknowledgementAndPreservesAllFacts() async throws {
        let bytes = try Self.favoriteBackup(titleLength: 8_192)
        try #require(bytes.count == 52_254_638)
        try #require(ConformanceHarnessSupport.sha256Hex(bytes) == "0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370")
        // The six null members add 118 bytes to each row. Neither the fixed envelope nor the alias spelling changes.
        #expect(bytes.count + 6_250 * 118 == 52_992_138)

        try await withDatabaseLocation { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            #expect(before.count == 24)
            #expect(Set(before.filter { $0.value.isEmpty }.keys) == ["media_details", "calendar_refresh", "background_refresh_schedule", "background_refresh_titles", "release_notification_ledger", "release_notification_aliases"])
            let state = try await db.coordinationState()
            let namespace = "Bingee-IA01-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: namespace))
            defer { defaults.removePersistentDomain(forName: namespace) }
            defaults.set(1.25, forKey: "bingee.device.font_scale")
            defaults.set(true, forKey: "bingee.device.local_notifications_enabled")
            let keychain = KeychainTokenStore(service: namespace, account: "synthetic")
            let credential = "synthetic.ia01.credential"
            try keychain.saveToken(credential)
            defer { try? keychain.deleteToken() }

            // Even a configured ceiling above the approved writer limit cannot weaken the protocol ceiling.
            let restore = BackupRestoreService(database: db, clock: { Self.instant }, timeZone: { Self.utc },
                                               maxEncodedBytes: 53_000_000)
            let plan = try await restore.prepareImport(data: bytes)
            #expect(plan.preview.sourceVersion == .v3 && plan.preview.exportedAt == Self.instant)
            #expect(plan.preview.counts == .init(
                media: 6_250, seasons: 0, episodes: 0, library: 0, movieProgress: 0,
                seriesProgress: 0, abandonedSeries: 0, episodeProgress: 0, ratings: 0
            ))
            #expect(plan.preview.favoriteCount == 6_250)
            #expect(!plan.preview.normalizations.hasAnyNormalization)
            // In lexicographic ID order, the title for 939 starts at byte offset 52,423,822.
            let expected = BackupExportEligibility(blockedBy:
                .encodedBytesExceedLimit(limit: Self.ceiling, minimumObservedBytes: 52_423_822 + 8_192)
            )
            #expect(plan.preview.exportEligibility == expected)
            let presentation = BackupPreviewPresenter.present(plan.preview, language: .english)
            #expect(presentation.importOnlyWarning != nil && presentation.blockingReasonDescriptions.count == 1)
            let ordinary = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)
            #expect(ordinary.importOnlyAcknowledgment == nil)
            await #expect(throws: BackupRestoreFailure.confirmationInvalid(.importOnlyAcknowledgmentRequired(expected.blockingReasons))) {
                try await restore.applyRestore(plan: plan, confirmation: ordinary)
            }

            #expect(await restore.planStatus(for: plan.id) == .ready)
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            #expect(try await db.coordinationState() == state)
            #expect(defaults.double(forKey: "bingee.device.font_scale") == 1.25)
            #expect(defaults.bool(forKey: "bingee.device.local_notifications_enabled"))
            #expect(try keychain.readToken() == credential)

            let explicit = BackupRestoreConfirmation.confirmReplaceAllPortableDataAllowingImportOnly(
                for: plan, acknowledgingReasons: expected.blockingReasons
            )
            let result = try await restore.applyRestore(plan: plan, confirmation: explicit)
            let summary = try #require(result.commitSummary)
            #expect(summary.committedGeneration == 2 && summary.committedRevision == 2)
            #expect(summary.retainedRowCount == 0 && summary.favoriteCount == 6_250)
            #expect(try keychain.readToken() == credential)

            let reopened = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? reopened.close() }
            try await reopened.read { sql in
                let titles = try Int.fetchOne(sql, sql: """
                    SELECT count(*) FROM media
                    WHERE kind = 'MOVIE' AND title = ?
                      AND original_title IS NULL AND overview IS NULL AND poster_url IS NULL
                      AND release_day IS NULL AND runtime_minutes IS NULL
                    """, arguments: [Data(repeating: 120, count: 8_192)])
                #expect(titles == 6_250)
                let aliases = try Int.fetchAll(sql, sql: """
                    SELECT a.external_id FROM media_aliases a JOIN favorites f ON f.media_id = a.media_id
                    WHERE a.source = 'TMDB' AND a.kind = 'MOVIE' AND f.added_s IS NULL AND f.added_ns IS NULL
                    ORDER BY a.external_id
                    """)
                #expect(aliases == Array(1...6_250))
                #expect(try Int.fetchOne(sql, sql: "SELECT COUNT(DISTINCT media_id) FROM media_aliases") == 6_250)
                let tables = try String.fetchAll(sql, sql: """
                    SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
                    """)
                #expect(tables.count == 26)
                for table in tables where table != "grdb_migrations" {
                    let expectedCount = switch table {
                    case "media", "favorites", "media_aliases", "media_requirements": 6_250
                    case "portable_preferences", "restore_state": 1
                    default: 0
                    }
                    #expect(try Int.fetchOne(sql, sql: "SELECT count(*) FROM \"\(table)\"") == expectedCount,
                            "Unexpected committed rows in \(table)")
                }
                #expect(try Int.fetchOne(sql, sql: """
                    SELECT count(*) FROM portable_preferences
                    WHERE theme = 'DARK' AND language = 'ITALIAN' AND hide_spoilers = 1
                      AND watched_movies = 'GRID' AND watched_series = 'LIST'
                      AND watch_later_movies = 'LIST' AND watch_later_series = 'GRID'
                      AND favorite_movies = 'GRID' AND favorite_series = 'LIST'
                      AND lead_days = 3 AND notify_movies = 0 AND notify_seasons = 1 AND notify_episodes = 1
                    """) == 1)
                #expect(try Row.fetchAll(sql, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try String.fetchOne(sql, sql: "PRAGMA integrity_check") == "ok")
            }
            let exporter = BackupExportService(database: reopened, clock: { Self.instant })
            let destination = dbURL.deletingLastPathComponent().appendingPathComponent("existing-backup.json")
            let sentinel = Data("existing backup".utf8)
            try sentinel.write(to: destination)
            #expect(try await exporter.evaluateExportEligibility() == expected)
            await #expect(throws: BackupOperationalExportError.blocked(expected)) {
                try await exporter.exportCanonicalV3(to: destination)
            }
            #expect(try Data(contentsOf: destination) == sentinel)
            print("IA-01 input=\(bytes.count) v3 media=6250 favorites=6250 canonical=52992138 preview=\(expected) ordinary=rejected snapshot=unchanged explicit=committed live=blocked")
        }
    }

    @Test(.timeLimit(.minutes(10)), arguments: [0, 1])
    func protocolCeilingIsInclusive(extraByte: Int) async throws {
        // Shortening all 6,250 titles by 90 and the last title by another 838 removes 563,338 bytes.
        let bytes = try Self.favoriteBackup(titleLength: 8_102, lastTitleAdjustment: extraByte - 838)
        try #require(bytes.count == 51_691_300 + extraByte)
        #expect(bytes.count + 6_250 * 118 == Self.ceiling + extraByte)
        try await withDatabaseLocation { dbURL in
            let db = try AppDatabase.makeDatabase(at: dbURL)
            defer { try? db.close() }
            let restore = BackupRestoreService(database: db, clock: { Self.instant }, timeZone: { Self.utc })
            let plan: PreparedBackupImportPlan
            if extraByte == 0 {
                let input = dbURL.deletingLastPathComponent().appendingPathComponent("at-ceiling.json")
                try bytes.write(to: input)
                plan = try await restore.prepareImport(from: input)
                try FileManager.default.removeItem(at: input)
                #expect(plan.preview.exportEligibility.isExportable && plan.preview.exportEligibility.estimatedEncodedBytes == Self.ceiling)
                #expect(BackupPreviewPresenter.present(plan.preview, language: .english).importOnlyWarning == nil)
                let result = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
                #expect(result.didCommitDatabaseChanges)
                let exporter = BackupExportService(database: db, clock: { Self.instant })
                let export = try await exporter.exportCanonicalV3()
                #expect(export.data.count == Self.ceiling)
                #expect(try await exporter.evaluateExportEligibility() == plan.preview.exportEligibility)
            } else {
                var source = MemoryBackupByteSource(bytes)
                plan = try await restore.prepareImport(from: &source)
                // The final four braces are written as one chunk, ending at ceiling + 1.
                let reason = BackupExportBlockingReason.encodedBytesExceedLimit(
                    limit: Self.ceiling, minimumObservedBytes: Self.ceiling + 1
                )
                #expect(plan.preview.exportEligibility.blockingReasons == [reason])
                await #expect(throws: BackupRestoreFailure.confirmationInvalid(.importOnlyAcknowledgmentRequired([reason]))) {
                    try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
                }
                #expect(try await db.coordinationState().generation == 0)
                #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM media") } == 0)
            }
            print("IA-01 boundary input=\(bytes.count) canonical=\(Self.ceiling + extraByte) limit=\(Self.ceiling) eligibility=\(plan.preview.exportEligibility)")
        }
    }

    @Test func configuredCeilingAndClockWidthChangesRequireFreshConfirmation() async throws {
        let bytes = try Self.favoriteBackup(count: 1, titleLength: 1)
        try #require(bytes.count == 766)
        let limit = 884 // 766 input bytes + 118 bytes for six explicit nulls.
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let clock = OSAllocatedUnfairLock(initialState: Self.instant)
        let restore = BackupRestoreService(database: db, clock: { clock.withLock { $0 } },
                                           timeZone: { Self.utc }, maxEncodedBytes: limit)
        let ordinary = try await restore.prepareImport(data: bytes)
        #expect(ordinary.preview.exportEligibility.isExportable && ordinary.preview.exportEligibility.estimatedEncodedBytes == limit)
        let fractional = Self.instant.adding(nanoseconds: 1)!
        clock.withLock { $0 = fractional } // .000000001 adds ten envelope bytes.
        await #expect(throws: BackupRestoreFailure.confirmationInvalid(.previewSnapshotMismatch)) {
            try await restore.applyRestore(plan: ordinary, confirmation: .confirmReplaceAllPortableData(for: ordinary))
        }
        let restricted = try await restore.prepareImport(data: bytes)
        let reason = BackupExportBlockingReason.encodedBytesExceedLimit(limit: limit, minimumObservedBytes: 885)
        #expect(restricted.preview.exportEligibility.blockingReasons == [reason])
        let explicit = BackupRestoreConfirmation.confirmReplaceAllPortableDataAllowingImportOnly(
            for: restricted, acknowledgingReasons: [reason]
        )
        await #expect(throws: BackupRestoreFailure.confirmationInvalid(
            .planMismatch(expectedPlanID: ordinary.id, confirmationPlanID: restricted.id)
        )) { try await restore.applyRestore(plan: ordinary, confirmation: explicit) }
        #expect(try await db.coordinationState().generation == 0)
        let result = try await restore.applyRestore(plan: restricted, confirmation: explicit)
        #expect(result.didCommitDatabaseChanges)
        let exporter = BackupExportService(database: db, clock: { clock.withLock { $0 } }, maxEncodedBytes: limit)
        #expect(try await exporter.evaluateExportEligibility() == restricted.preview.exportEligibility)
        await #expect(throws: BackupOperationalExportError.blocked(restricted.preview.exportEligibility)) {
            try await exporter.exportCanonicalV3()
        }
        await #expect(throws: BackupRestoreFailure.planAlreadyConsumed(restricted.id)) {
            try await restore.applyRestore(plan: restricted, confirmation: explicit)
        }
        await #expect(throws: BackupRestoreFailure.stalePlan(.supersededByRestore(planID: restricted.id))) {
            try await restore.applyRestore(plan: ordinary, confirmation: .confirmReplaceAllPortableData(for: ordinary))
        }
    }

    @Test func acknowledgedOverLimitPlanCommitsAcrossClockWidthChanges() async throws {
        let bytes = try Self.favoriteBackup(count: 1, titleLength: 1)
        let limit = 860 // Always over limit regardless of 20..30-byte ISO-8601 exportedAt width.
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let clock = OSAllocatedUnfairLock(initialState: Self.instant) // 20 bytes (.000Z omitted)
        let restore = BackupRestoreService(
            database: db,
            clock: { clock.withLock { $0 } },
            timeZone: { Self.utc },
            maxEncodedBytes: limit
        )
        let plan = try await restore.prepareImport(data: bytes)
        #expect(plan.requiresImportOnlyConfirmation)
        let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableDataAllowingImportOnly(
            for: plan,
            acknowledgingReasons: plan.preview.exportEligibility.importOnlyReasons
        )

        // Advance clock to 9 fractional digits (+10 envelope bytes); plan remains over the same limit.
        clock.withLock { $0 = Self.instant.adding(nanoseconds: 1)! }
        let outcome = try await restore.applyRestore(plan: plan, confirmation: confirmation)
        #expect(outcome.didCommitDatabaseChanges)
    }

    private static func favoriteBackup(count: Int = 6_250, titleLength: Int, lastTitleAdjustment: Int = 0) throws -> Data {
        let root = try ConformanceHarnessSupport.repositoryRoot()
        let minimal = try String(
            contentsOf: root.appendingPathComponent("ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json"),
            encoding: .utf8
        )
        let envelope = minimal.components(separatedBy: "\"media\":[]")
        try #require(envelope.count == 2)
        let title = String(repeating: "x", count: titleLength)
        let lastTitle = String(repeating: "x", count: titleLength + lastTitleAdjustment)
        var data = Data()
        data.reserveCapacity(minimal.utf8.count + count * (titleLength + 150))
        data.append(contentsOf: (envelope[0] + "\"media\":[").utf8)
        for id in 1...count {
            let ref = #"{"source":"TMDB","externalId":"\#(id)"}"#
            if id > 1 { data.append(44) }
            let row = #"{"primaryRef":\#(ref),"externalRefs":[\#(ref)],"title":"\#(id == count ? lastTitle : title)","mediaType":"MOVIE","isFavorite":true,"genres":[]}"#
            data.append(contentsOf: row.utf8)
        }
        data.append(contentsOf: ("]" + envelope[1]).utf8)
        return data
    }
}
