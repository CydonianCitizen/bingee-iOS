import Foundation
import GRDB
import Testing
@testable import Bingee

struct RestoreRecoveryR2Tests {
    private static let input = Data(BackupOperationalRestoreTests.sampleV3BackupJSON(
        title: "Synthetic R2", language: "ITALIAN"
    ).utf8)
    private struct Failure: Error {}

    @Test func failedCleanupRecoversOnSameQueueWithoutReplay() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
        let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        let fence = try await db.captureFence()
        let service = BackupRestoreService(database: db)
        let stale = try await service.prepareImport(data: Self.input)
        let failing = BackupRestoreService(database: db, faultInjector: RestoreFaultInjector { stage, _ in
            if stage == .duringPortableCleanup || stage == .duringExitCleanup { throw Failure() }
        })
        let plan = try await failing.prepareImport(data: Self.input)
        do {
            _ = try await failing.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            Issue.record("Expected failed cleanup")
        } catch BackupRestoreFailure.transactionRolledBackExitCleanupFailed {}
        #expect(try await db.coordinationState().generation == 1)
        #expect(await failing.planStatus(for: plan.id) == .failed)
        #expect(try await db.captureFence(checkRevision: true) == WriteFence(generation: 2, language: nil, revision: 1))
        await #expect(throws: PersistenceError.staleGeneration) {
            try await db.write(expecting: fence) { _ in Issue.record("Stale write ran") }
        }
        do {
            _ = try await service.applyRestore(plan: stale, confirmation: .confirmReplaceAllPortableData(for: stale))
            Issue.record("Stale plan committed")
        } catch BackupRestoreFailure.stalePlan(.generationChanged(expected: 0)) {}
        #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
        #expect(try await db.coordinationState().revision == 1)
        let fresh = try await service.prepareImport(data: Self.input)
        let result = try await service.applyRestore(plan: fresh, confirmation: .confirmReplaceAllPortableData(for: fresh))
        #expect(result.didCommitDatabaseChanges)
    }

    @Test func replaceAndApplyRestoreRecoverAbandonedOddGenerationDirectly() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
        let service = BackupRestoreService(database: db)
        let stale = try await service.prepareImport(data: Self.input)
        let failing = BackupRestoreService(database: db, faultInjector: RestoreFaultInjector { stage, _ in
            if stage == .duringPortableCleanup || stage == .duringExitCleanup { throw Failure() }
        })
        let plan = try await failing.prepareImport(data: Self.input)
        do {
            _ = try await failing.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            Issue.record("Expected failed cleanup")
        } catch BackupRestoreFailure.transactionRolledBackExitCleanupFailed {}
        #expect(try await db.coordinationState().generation == 1)

        // Calling applyRestore directly (without prior captureFence/write) recovers odd generation and rejects stale plan.
        do {
            _ = try await service.applyRestore(plan: stale, confirmation: .confirmReplaceAllPortableData(for: stale))
            Issue.record("Stale plan committed")
        } catch BackupRestoreFailure.stalePlan(.generationChanged(expected: 0)) {}
        #expect(try await db.coordinationState().generation == 4)
        #expect(await service.planStatus(for: stale.id) == .failed)

        // Direct db.replace also recovers an abandoned odd generation without a prior captureFence/write.
        let plan2 = try await failing.prepareImport(data: Self.input)
        do {
            _ = try await failing.applyRestore(plan: plan2, confirmation: .confirmReplaceAllPortableData(for: plan2))
            Issue.record("Expected failed cleanup")
        } catch BackupRestoreFailure.transactionRolledBackExitCleanupFailed {}
        #expect(try await db.coordinationState().generation == 5)
        try await db.replace { _ in }
        #expect(try await db.coordinationState().generation == 8)
    }

    @Test func survivingHandlesRecoverOnlyOnce() async throws {
        try await withDatabaseLocation { url in
            let a = try AppDatabase.makeDatabase(at: url)
            defer { try? a.close() }
            let b = try AppDatabase.makeDatabase(at: url)
            defer { try? b.close() }
            try await a.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let before = try await a.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let peer = try DatabaseQueue(path: url.path)
            defer { try? peer.close() }
            try await peer.write { try $0.execute(sql: "UPDATE restore_state SET generation=1") }
            async let first = a.recoverAbandonedRestoreIfNeeded()
            async let second = b.recoverAbandonedRestoreIfNeeded()
            let attempts = try await [first, second]
            #expect(attempts.filter { $0 == .recoveredAbandonedGeneration(to: 2) }.count == 1)
            #expect(try await a.captureFence().generation == 2)
            try await peer.write { try $0.execute(sql: "UPDATE restore_state SET generation=3") }
            let plan = try await BackupRestoreService(database: b).prepareImport(data: Self.input)
            #expect(plan.capturedFence.generation == 4)
            #expect(try await a.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            try await peer.write { try $0.execute(sql: "UPDATE restore_state SET generation=5") }
            try await a.write { try $0.execute(sql: "UPDATE portable_preferences SET lead_days=7") }
            #expect(try await b.captureFence(checkRevision: true) == WriteFence(generation: 6, language: nil, revision: 2))
            try await peer.write { try $0.execute(sql: "UPDATE restore_state SET generation=9223372036854775807") }
            await #expect(throws: PersistenceError.generationExhausted) { _ = try await a.captureFence() }
            #expect(try await b.coordinationState().generation == Int64.max)
        }
    }

    @Test(arguments: [RestoreFaultStage.afterAdmission, .beforeCommit])
    func cancellationThroughCommitHandoff(_ point: RestoreFaultStage) async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            defer { try? db.close() }
            let reader = try DatabaseQueue(path: url.path)
            defer { try? reader.close() }
            let before = try await reader.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let gate = SyncBarrier()
            let svc = BackupRestoreService(database: db, faultInjector: RestoreFaultInjector { stage, _ in
                if stage == point { try gate.signalAndWait() }
            })
            let plan = try await svc.prepareImport(data: Self.input)
            let task = Task {
                try await svc.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            }
            await gate.waitUntilSignaled()
            defer { gate.release() }
            let state = try await db.coordinationState()
            #expect(state.generation == 1 && state.revision == 0 && state.language == .english)
            #expect(try await reader.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            task.cancel()
            gate.release()
            #expect(try await task.value == .cancelledAfterAdmissionRolledBack(invalidatedGeneration: 2))
            #expect(try await reader.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            #expect(try await db.captureFence(checkRevision: true) == WriteFence(generation: 2, language: nil, revision: 0))
            #expect(await !db.isRestoreActive())
        }
    }
}

extension RestoreRecoveryR2Tests {
    enum ExportPoint: Sendable { case encoding, staged, published }

    @Test(arguments: [ExportPoint.encoding, .staged, .published])
    func exportCancellation(_ point: ExportPoint) async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(inMemory: true)
            let restore = BackupRestoreService(database: db)
            let plan = try await restore.prepareImport(data: Self.input)
            _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
            let old = Data("existing".utf8)
            try old.write(to: url)
            let gate = SyncBarrier()
            let clock: @Sendable () -> PortableInstant = { PortableInstant(iso8601: "2026-06-02T12:00:00Z")! }
            let service = BackupExportService(database: db, clock: clock, fileFaultInjector: ExportFileFaultInjector(
                onEncoding: { if point == .encoding { try? gate.signalAndWait() } },
                onPublished: { if point == .published { try? gate.signalAndWait() } }
            ) { _, _ in
                if point == .staged { try gate.signalAndWait() }
            })
            let task = Task { try await service.exportCanonicalV3(to: url) }
            await gate.waitUntilSignaled()
            task.cancel()
            gate.release()
            if point == .published {
                let result = try await task.value
                #expect(result.byteCount == (try Data(contentsOf: url)).count)
                #expect(try Data(contentsOf: url) != old)
            } else {
                await #expect(throws: BackupOperationalExportError.cancelled) { _ = try await task.value }
                #expect(try Data(contentsOf: url) == old)
            }
            let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            #expect(names == [url.lastPathComponent])
            let published = try Data(contentsOf: url)
            _ = try await BackupExportService(database: db, clock: clock).exportCanonicalV3(to: url)
            let fresh = try Data(contentsOf: url)
            if point == .published { #expect(fresh == published) }
            #expect(String(decoding: fresh, as: UTF8.self).contains("Synthetic R2"))
        }
    }

    private struct GatedSource: BackupByteSource {
        let gate: SyncBarrier
        mutating func readChunk(maxBytes: Int) throws -> Data {
            try gate.signalAndWait()
            return Data([123])
        }
    }

    @Test func preparationCancellation() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
        let gate = SyncBarrier()
        let task = Task {
            var source = GatedSource(gate: gate)
            return try await BackupRestoreService(database: db).prepareImport(from: &source)
        }
        await gate.waitUntilSignaled()
        task.cancel()
        gate.release()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
        #expect(try await db.captureFence(checkRevision: true) == WriteFence(generation: 0, language: nil, revision: 0))
    }
}
