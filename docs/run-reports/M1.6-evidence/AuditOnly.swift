import Foundation
import Testing
@testable import Bingee
struct AuditOnly {
 @Test func bytePreview() async throws {
  let db = try AppDatabase.makeDatabase(inMemory:true)
  let svc = BackupRestoreService(database:db)
  let base = try String(contentsOfFile:"/private/tmp/b16/min.json",encoding:.utf8)
  let title = String(repeating:"x",count:8192)
  let rows = (1...6250).map { i in
    let ref = #"{"source":"TMDB","externalId":"\#(i)"}"#
    return #"{"primaryRef":\#(ref),"externalRefs":[\#(ref)],"title":"\#(title)","mediaType":"MOVIE","isFavorite":true,"genres":[]}"#
  }
  let bytes = Data(base.replacingOccurrences(of:"\"media\":[]",with:"\"media\":["+rows.joined(separator:",")+"]").utf8)
  print("audit input",bytes.count)
  let safe = try await svc.prepareImport(data:bytes)
  let unsafe = try await svc.prepareImport(data:bytes,checkEncodedByteLimit:false)
  print("audit preview",safe.requiresImportOnlyConfirmation,unsafe.requiresImportOnlyConfirmation)
  #expect(safe.requiresImportOnlyConfirmation)
  #expect(!unsafe.requiresImportOnlyConfirmation)
  let result = try await svc.applyRestore(plan:unsafe,confirmation:.confirmReplaceAllPortableData(for:unsafe))
  print("audit result",result)
  let live = try await BackupExportService(database:db).evaluateExportEligibility()
  print("audit live",live.blockingReasons)
  #expect(!live.isExportable)
 }
 @Test func cleanup() async throws {
  struct Failure:Error {}
  let db = try AppDatabase.makeDatabase(inMemory:true)
  let svc = BackupRestoreService(database:db,faultInjector:RestoreFaultInjector { stage,_ in
   if stage == .duringPortableCleanup || stage == .duringExitCleanup {throw Failure()}
  })
  let bytes = try Data(contentsOf:URL(fileURLWithPath:"/private/tmp/b16/min.json"))
  let plan = try await svc.prepareImport(data:bytes)
  do { _ = try await svc.applyRestore(plan:plan,confirmation:.confirmReplaceAllPortableData(for:plan)); Issue.record("unexpected commit") } catch {print("audit cleanup",error)}
  do { _ = try await db.captureFence(); Issue.record("unexpected fence") } catch {print("audit fence",error)}
  print("audit export",try await BackupExportService(database:db).exportCanonicalV3().data.count)
  print("audit recovery",try await db.recoverAbandonedRestoreIfNeeded())
 }
}
