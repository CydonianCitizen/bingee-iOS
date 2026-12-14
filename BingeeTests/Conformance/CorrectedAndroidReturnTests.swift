import Foundation
import GRDB
import os
import Security
import Testing
@testable import Bingee

struct CorrectedAndroidReturnTests {
    @Test(arguments: [
        ("minimal", "c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e"),
        ("full", "3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf")
    ])
    func confDReturnsThroughProductionRestoreAndExport(profile: String, inputHash: String) async throws {
        let input = Self.fixture("conf-d-ios-origin-\(profile)-after-android")
        let expectedBytes = try Data(contentsOf: input)
        #expect(ConformanceHarnessSupport.sha256Hex(expectedBytes) == inputHash)

        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "conf-d-\(profile)") { dbURL in
            let suiteName = "Bingee-ConfD-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            try await MainActor.run {
                let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
                AppSettingsStore(defaults: isolatedDefaults).hasCompletedOnboarding = true
            }
            defaults.set(1.35, forKey: "bingee.device.font_scale")
            defaults.set(true, forKey: "bingee.device.local_notifications_enabled")

            let keychain = KeychainTokenStore(service: suiteName, account: "synthetic-conformance-token")
            let token = "syntheticHeader.confD.syntheticSig"
            let keychainStatus: String
            do {
                try keychain.saveToken(token)
                keychainStatus = "verified"
            } catch BingeeError.keychainFailure(errSecMissingEntitlement) {
                keychainStatus = "missingEntitlement"
            }
            defer { if keychainStatus == "verified" { try? keychain.deleteToken() } }

            let first: ConformanceHarnessSupport.RawSQLiteInspection
            do {
                let db = try AppDatabase.makeDatabase(at: dbURL)
                try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
                let before = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
                let sentinelTables = before.tableCounts.filter { $0.value > 0 }
                #expect(sentinelTables.count >= 16)
                #expect(before.aliasRows.contains { $0.externalID == 9001 })
                try await restore(from: input, database: db)
                first = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
                #expect(first.restoreGeneration == 2 && first.restoreRevision == 2)
                try assertReceivedFacts(first, profile: profile)
                let exported = try await exporter(db).exportCanonicalV3()
                #expect(exported.data == expectedBytes)
            }

            let db = try AppDatabase.makeDatabase(at: dbURL)
            #expect(db.initialRecoveryOutcome == .clean)
            let reopened = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            #expect(reopened == first)
            try await restore(from: input, database: db)
            let repeated = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
            #expect(repeated.restoreGeneration == 4 && repeated.restoreRevision == 3)
            try assertReceivedFacts(repeated, profile: profile)

            let output = try ConformanceHarnessSupport.outputDirectory(subdirectory: "CONF-D")
            let destination = (output ?? dbURL.deletingLastPathComponent())
                .appendingPathComponent("conf-d-\(profile)-after-swift.json")
            let file = try await exporter(db).exportCanonicalV3(to: destination)
            let actualBytes = try Data(contentsOf: destination)
            #expect(file.byteCount == expectedBytes.count)
            #expect(actualBytes == expectedBytes)

            let onboarding = try await MainActor.run {
                let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
                return AppSettingsStore(defaults: isolatedDefaults).hasCompletedOnboarding
            }
            #expect(onboarding)
            #expect(defaults.double(forKey: "bingee.device.font_scale") == 1.35)
            #expect(defaults.bool(forKey: "bingee.device.local_notifications_enabled"))
            if keychainStatus == "verified" {
                #expect(try keychain.readToken() == token)
            }

            if let output {
                let evidence = ReturnEvidence(
                    inputSHA256: inputHash,
                    outputSHA256: ConformanceHarnessSupport.sha256Hex(actualBytes),
                    keychainStatus: keychainStatus,
                    first: first,
                    reopened: reopened,
                    repeated: repeated
                )
                try ConformanceHarnessSupport.writeJSONObject(
                    evidence, to: output.appendingPathComponent("conf-d-\(profile)-swift-sqlite.json")
                )
            }
        }
    }

    @Test func episodeTitleWhitespaceIsStoredAndExportedExactlyButNullIsRejected() async throws {
        let original = try String(contentsOf: Self.fixture("conf-d-ios-origin-full-after-android"), encoding: .utf8)
        let emptyTitle = #""title":"""#
        #expect(original.components(separatedBy: emptyTitle).count == 2)
        let whitespaceTitle = #""title":" \t\n\u2003""#
        let whitespace = Data(original.replacingOccurrences(of: emptyTitle, with: whitespaceTitle).utf8)
        let null = Data(original.replacingOccurrences(of: emptyTitle, with: #""title":null"#).utf8)
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let service = receiver(db)
        let plan = try await service.prepareImport(data: whitespace)
        _ = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))

        let rows = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
        let episode = try #require(rows.episodeRows.first { $0.externalID == 55_111 })
        #expect(episode.titleUTF8Hex == "20090ae28083")
        let ordinary = try #require(rows.episodeRows.first { $0.externalID == 55_112 })
        #expect(ordinary.titleText == "Mid Fraction")
        let exported = try await exporter(db).exportCanonicalV3()
        let document = try BackupWireDecoder.decode(exported.data)
        #expect(document.data.episodes.contains { $0.title == ExactText(" \t\n\u{2003}") })

        let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        do {
            _ = try await service.prepareImport(data: null)
            Issue.record("Expected null episode title to fail preflight")
        } catch BackupRestoreFailure.inputRejected(let failure) {
            #expect(failure.category == .invalidStructure)
            #expect(failure.code == .unexpectedNull)
        }
        #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
    }

    @Test func clockRollbackBlocksPublicationAndRecoveryReproducesCoherentWriterBytes() async throws {
        let coherent = Self.fixture("e-future-date-at-cutoff-clocks-coherent-clock")
        let originalClock = Self.fixture("e-future-date-at-cutoff-clocks-original-clock")
        let cutoff = try #require(PortableInstant(iso8601: "2026-06-02T10:00:00Z"))
        try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "cutoff-source") { sourceURL in
            let db = try AppDatabase.makeDatabase(at: sourceURL)
            try await restore(from: coherent, database: db)
            let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let clock = OSAllocatedUnfairLock(initialState: ConformanceHarnessSupport.restoreClock)
            let exporter = BackupExportService(database: db, clock: { clock.withLock { $0 } })
            let directory = sourceURL.deletingLastPathComponent()
            let destination = directory.appendingPathComponent("existing.json")
            let absentDestination = directory.appendingPathComponent("new-directory/new.json")
            let coherentBytes = try Data(contentsOf: coherent)
            #expect(try await exporter.evaluateExportEligibility().isExportable)
            _ = try await exporter.exportCanonicalV3(to: destination)
            #expect(try Data(contentsOf: destination) == coherentBytes)

            clock.withLock { $0 = ConformanceHarnessSupport.exportClock }
            let blocked = try await exporter.evaluateExportEligibility()
            #expect(!blocked.isImportOnly && blocked.importOnlyReasons.isEmpty)
            #expect(blocked.blockingReasons == [.watchedDateCutoff(
                exportedAt: ConformanceHarnessSupport.exportClock, earliestSafeExportAt: cutoff
            )])
            let originalDirectoryContents = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            for url in [destination, absentDestination] {
                await #expect(throws: BackupOperationalExportError.blocked(blocked)) {
                    try await exporter.exportCanonicalV3(to: url)
                }
            }
            #expect(try Data(contentsOf: destination) == coherentBytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == originalDirectoryContents)
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)

            clock.withLock { $0 = ConformanceHarnessSupport.restoreClock }
            #expect(try await exporter.evaluateExportEligibility().isExportable)
            let recovered = try await exporter.exportCanonicalV3(to: absentDestination)
            #expect(recovered.exportedAt == ConformanceHarnessSupport.restoreClock)
            let recoveredBytes = try Data(contentsOf: absentDestination)
            #expect(recoveredBytes == coherentBytes)
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)

            try await ConformanceHarnessSupport.withIsolatedSQLiteDatabase(label: "cutoff-receiver") { destURL in
                let dest = try AppDatabase.makeDatabase(at: destURL)
                try await dest.write(BackupOperationalRestoreTests.seedAllSentinelTables)
                let service = receiver(dest)
                let before = try await dest.read(BackupOperationalRestoreTests.fullDatabaseDump)
                do {
                    _ = try await service.prepareImport(from: originalClock)
                    Issue.record("Expected the earlier envelope clock to fail the receiving cutoff")
                } catch BackupRestoreFailure.inputRejected(let failure) {
                    #expect(failure.category == .validation && failure.code == .futureWatchedDate)
                }
                #expect(try await dest.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)

                let plan = try await service.prepareImport(data: recoveredBytes)
                _ = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
                let inspected = try await dest.read(ConformanceHarnessSupport.inspectRawSQLite)
                #expect(inspected.movieViewingRows.map(\.watchedDay) == [20_607]) // 2026-06-03
                let roundTrip = try await BackupExportService(database: dest, clock: { ConformanceHarnessSupport.restoreClock })
                    .exportCanonicalV3()
                #expect(roundTrip.data == coherentBytes)

                // A receiver whose local day has reached the historical date can still import that file.
                let laterReceiver = BackupRestoreService(database: dest, clock: {
                    ConformanceHarnessSupport.restoreClock.adding(seconds: 86_400)!
                }, timeZone: { ConformanceHarnessSupport.utcTimeZone })
                let historicalPlan = try await laterReceiver.prepareImport(from: originalClock)
                #expect(!historicalPlan.requiresImportOnlyConfirmation)
            }

            if let output = try ConformanceHarnessSupport.outputDirectory(subdirectory: "civil-date") {
                try recoveredBytes.write(to: output.appendingPathComponent("swift-coherent-clock.json"))
            }
        }
    }

    @Test(arguments: [
        ("2026-06-03", "2026-06-01", "2026-06-02T10:00:00Z"),
        ("2026-06-01", "2026-06-03", "2026-06-02T10:00:00Z"),
        ("2026-06-03", "2026-06-04", "2026-06-03T10:00:00Z")
    ])
    func exportCutoffUsesLatestWatchedDateAndActualTimestamp(
        movieDay: String, seriesDay: String, expectedCutoff: String
    ) async throws {
        let cutoff = try #require(PortableInstant(iso8601: expectedCutoff))
        let before = try #require(cutoff.adding(nanoseconds: -1))
        let after = try #require(cutoff.adding(nanoseconds: 1))
        let original = try String(
            contentsOf: Self.fixture("e-future-date-at-cutoff-clocks-coherent-clock"), encoding: .utf8
        )
        let source = original
            .replacingOccurrences(of: "2026-06-02T12:00:00Z", with: cutoff.iso8601)
            .replacingOccurrences(
                of: #""watchedAt":"2026-06-01T12:00:00.125001009Z","watchedDate":"2026-06-03""#,
                with: #""watchedAt":"2026-06-01T12:00:00.125001009Z","watchedDate":"\#(movieDay)""#
            )
            .replacingOccurrences(
                of: #""completedAt":"2026-06-01T12:00:00.125001Z","watchedDate":"2026-06-01""#,
                with: #""completedAt":"2026-06-01T12:00:00.125001Z","watchedDate":"\#(seriesDay)""#
            )
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let receiver = BackupRestoreService(database: db, clock: { cutoff }, timeZone: { ConformanceHarnessSupport.utcTimeZone })
        let plan = try await receiver.prepareImport(data: Data(source.utf8))
        #expect(!plan.requiresImportOnlyConfirmation)
        let rows = try BackupWireDecoder.decode(Data(source.utf8)).data
        #expect(rows.movieProgress.map { $0.watchedDate?.iso8601 } == [movieDay])
        #expect(rows.seriesProgress.map { $0.watchedDate?.iso8601 } == [seriesDay])
        _ = try await receiver.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))

        let clock = OSAllocatedUnfairLock(initialState: (instant: before, samples: 0))
        let exporter = BackupExportService(database: db, clock: {
            clock.withLock { state in
                state.samples += 1
                return state.instant
            }
        })
        let blocked = try await exporter.evaluateExportEligibility()
        #expect(blocked.blockingReasons == [.watchedDateCutoff(exportedAt: before, earliestSafeExportAt: cutoff)])
        await #expect(throws: BackupOperationalExportError.blocked(blocked)) {
            try await exporter.exportCanonicalV3()
        }
        #expect(clock.withLock { $0.samples } == 2)

        let graph = try await db.read { try PortableStore.extractPortableGraph($0) }
        let snapshot = try BackupCodec.validateForExport(graph, exportedAt: before)
        #expect(snapshot.exportEligibility.blockingReasons == blocked.blockingReasons)
        #expect(throws: BackupExportError.blocked(blocked)) {
            try CanonicalBackupV3Encoder.encode(plan.snapshot, exportedAt: before)
        }

        for instant in [cutoff, after] {
            clock.withLock { $0.instant = instant }
            let eligible = try await exporter.evaluateExportEligibility()
            let exported = try await exporter.exportCanonicalV3()
            let expected = Data(source.replacingOccurrences(of: cutoff.iso8601, with: instant.iso8601).utf8)
            #expect(eligible.isExportable && eligible.estimatedEncodedBytes == exported.data.count)
            #expect(exported.exportedAt == instant)
            #expect(exported.data == expected)
            #expect(try CanonicalBackupV3Encoder.encode(snapshot, exportedAt: instant) == expected)
        }
        #expect(clock.withLock { $0.samples } == 6)
    }

    @Test func absentWatchedDatesLeavePersonalInstantsUntouchedEvenAfterClockRollback() async throws {
        let original = try String(
            contentsOf: Self.fixture("e-future-date-at-cutoff-clocks-coherent-clock"), encoding: .utf8
        )
        let source = original
            .replacingOccurrences(of: #""watchedDate":"2026-06-03""#, with: #""watchedDate":null"#)
            .replacingOccurrences(of: #""watchedDate":"2026-06-01""#, with: #""watchedDate":null"#)
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let service = receiver(db)
        let plan = try await service.prepareImport(data: Data(source.utf8))
        _ = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))

        let rolledBack = try #require(PortableInstant(iso8601: "1969-12-31T23:59:59.999999999Z"))
        let exporter = BackupExportService(database: db, clock: { rolledBack })
        #expect(try await exporter.evaluateExportEligibility().isExportable)
        let exported = try await exporter.exportCanonicalV3()
        let expected = Data(source.replacingOccurrences(of: "2026-06-02T12:00:00Z", with: rolledBack.iso8601).utf8)
        #expect(exported.data == expected)
    }

    @Test func parserDiagnosticsAndLongIntegralControlExport() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let service = receiver(db)
        let source = Self.fixture("control-numeric-token-1024-exact")
        let plan = try await service.prepareImport(from: source)
        _ = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let rows = try await db.read(ConformanceHarnessSupport.inspectRawSQLite)
        #expect(rows.ratingRows.map(\.value) == [9])
        let exported = try await exporter(db).exportCanonicalV3()
        #expect(ConformanceHarnessSupport.sha256Hex(exported.data) ==
            "658142804962da39a7a5d1c27ccdea184f3f0b651540ce2a8ff2c6db933e8f77")
        let text = String(decoding: exported.data, as: UTF8.self)
        #expect(text.contains(#""rating":9,"#))
        #expect(!text.contains(#""rating":9."#))

        let control = try String(contentsOf: source, encoding: .utf8)
        for (contents, expectedCode) in [
            ("{!", BackupDiagnosticCode.jsonSyntaxError),
            (control.replacingOccurrences(of: #""rating":9."#, with: #""rating":9.0"#), .numericTokenTooLong)
        ] {
            do {
                _ = try await service.prepareImport(data: Data(contents.utf8))
                Issue.record("Expected \(expectedCode.rawValue)")
            } catch BackupRestoreFailure.inputRejected(let failure) {
                #expect(failure.category == .malformedJSON)
                #expect(failure.stage == .parse)
                #expect(failure.code == expectedCode)
            }
        }
        if let output = try ConformanceHarnessSupport.outputDirectory(subdirectory: "parser-differential") {
            try exported.data.write(to: output.appendingPathComponent("swift-canonical-long-integral-control.json"))
        }
    }

    private static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/M15/\(name).json")
    }

    private func receiver(_ db: AppDatabase) -> BackupRestoreService {
        BackupRestoreService(database: db, clock: { ConformanceHarnessSupport.restoreClock },
                             timeZone: { ConformanceHarnessSupport.utcTimeZone })
    }

    private func exporter(_ db: AppDatabase) -> BackupExportService {
        BackupExportService(database: db, clock: { ConformanceHarnessSupport.exportClock })
    }

    private func restore(from input: URL, database: AppDatabase) async throws {
        let service = receiver(database)
        let plan = try await service.prepareImport(from: input)
        #expect(!plan.requiresImportOnlyConfirmation && !plan.preview.normalizations.hasAnyNormalization)
        let outcome = try await service.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        #expect(outcome.didCommitDatabaseChanges)
    }

    private func assertReceivedFacts(_ rows: ConformanceHarnessSupport.RawSQLiteInspection, profile: String) throws {
        #expect(rows.foreignKeyCheckEmpty && rows.integrityCheckOK)
        #expect(rows.retainedMediaCount == 0 && rows.foundationShellCount == 0 && rows.seasonCacheStateCount == 0)
        #expect(!rows.aliasRows.contains { [9001, 9002].contains($0.externalID) })
        #expect(!rows.seasonRows.contains { $0.externalID == 9030 })
        #expect(!rows.episodeRows.contains { $0.externalID == 9040 })
        if profile == "minimal" {
            #expect(rows.mediaRows.isEmpty && rows.releaseEventRows.isEmpty)
        } else {
            let owners = rows.aliasRows.filter { $0.externalID == 5501 }
            #expect(Set(owners.map(\.kind)) == ["MOVIE", "SERIES"])
            #expect(Set(owners.map(\.mediaLocalID)).count == 2)
            let empty = try #require(rows.episodeRows.first { $0.externalID == 55_111 })
            #expect(empty.titleUTF8Hex.isEmpty)
        }
    }
}

private struct ReturnEvidence: Encodable {
    let inputSHA256: String
    let outputSHA256: String
    let keychainStatus: String
    let first: ConformanceHarnessSupport.RawSQLiteInspection
    let reopened: ConformanceHarnessSupport.RawSQLiteInspection
    let repeated: ConformanceHarnessSupport.RawSQLiteInspection
}
