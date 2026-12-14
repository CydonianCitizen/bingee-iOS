import Foundation
import GRDB
import Testing
@testable import Bingee
struct BarrierAudit {
 @Test func cancelAtCommit() async throws {
  try await withDatabaseLocation { url in
   let db = try AppDatabase.makeDatabase(at:url)
   let gate = SyncBarrier()
   let svc = BackupRestoreService(database:db,faultInjector:RestoreFaultInjector { stage,_ in
    if stage == .beforeCommit {try gate.signalAndWait()}
   })
   let plan = try await svc.prepareImport(data:Data(contentsOf:URL(fileURLWithPath:"/private/tmp/b16/min.json")))
   let t = Task {try await svc.applyRestore(plan:plan,confirmation:.confirmReplaceAllPortableData(for:plan))}
   await gate.waitUntilSignaled()
   let old = try await db.coordinationState()
   t.cancel()
   gate.release()
   let result = try await t.value
   let after = try await db.coordinationState()
   print("commit barrier",old,after,result)
   #expect(result.didCommitDatabaseChanges == (after.revision == old.revision+1))
  }
 }
 @Test func cap() async throws {
  let db = try AppDatabase.makeDatabase(inMemory:true)
  try await db.write { db in try db.execute(sql:"UPDATE restore_state SET generation=9223372036854775806") }
  let svc = BackupRestoreService(database:db)
  let plan = try await svc.prepareImport(data:Data(contentsOf:URL(fileURLWithPath:"/private/tmp/b16/min.json")))
  do { _ = try await svc.applyRestore(plan:plan,confirmation:.confirmReplaceAllPortableData(for:plan)); Issue.record("unexpected commit") } catch {print("overflow",error)}
  let after = try await db.coordinationState()
  #expect(after.generation == Int64.max-1)
 }
}
