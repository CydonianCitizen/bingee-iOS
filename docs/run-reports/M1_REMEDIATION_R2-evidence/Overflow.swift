import Foundation
import GRDB
import Testing
@testable import Bingee

struct Overflow {
    @Test func revisionExhaustionSurvivesRecovery() async throws {
        try await withDatabaseLocation { url in
            let db = try AppDatabase.makeDatabase(at: url)
            try await db.write(BackupOperationalRestoreTests.seedAllSentinelTables)
            let before = try await db.read(BackupOperationalRestoreTests.fullDatabaseDump)
            let peer = try DatabaseQueue(path: url.path)
            try await peer.write { try $0.execute(sql: "UPDATE restore_state SET generation=1, revision=9223372036854775807") }
            await #expect(throws: PersistenceError.generationExhausted) {
                try await db.write { _ in Issue.record("write ran despite revision exhaustion") }
            }
            await #expect(throws: PersistenceError.generationExhausted) {
                try await db.replace { _ in Issue.record("replacement ran despite revision exhaustion") }
            }
            let state = try await db.coordinationState()
            #expect(state.generation == 2 && state.revision == Int64.max)
            #expect(try await db.read(BackupOperationalRestoreTests.fullDatabaseDump) == before)
        }
    }
}
