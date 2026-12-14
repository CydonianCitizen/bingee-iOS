import Darwin
import Foundation
import GRDB
import Testing
@testable import Bingee

struct LivePeer {
    @Test func survivingProcess() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let stale = try await db.captureFence()
            let child = Process()
            let ready = Pipe()
            let control = Pipe()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            child.arguments = [try #require(ProcessInfo.processInfo.environment["R2_HARNESS"]), "--hold", url.path]
            child.standardInput = control
            child.standardOutput = ready
            try child.run()
            defer { if child.isRunning { child.terminate() } }
            let signal = ready.fileHandleForReading.availableData
            try #require(String(decoding: signal, as: UTF8.self) == "transaction-open\n")
            await #expect(throws: PersistenceError.restoreActive) { _ = try await db.captureFence() }
            #expect(try await db.coordinationState().generation == 1)
            try #require(kill(child.processIdentifier, SIGKILL) == 0)
            child.waitUntilExit()
            #expect(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL)
            let fence = try await db.captureFence(checkRevision: true)
            #expect(fence.generation == 2 && fence.revision == 1)
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
            await #expect(throws: PersistenceError.staleGeneration) {
                try await db.write(expecting: stale) { _ in Issue.record("stale") }
            }
            print("SIGKILL", child.terminationStatus, "same handle", fence, "tables", before.count)
        }
    }
}
