import GRDB
import Foundation
import Testing
@testable import Bingee
struct ExtraAudit {
 @Test func peer() async throws {
  try await withDatabaseLocation { url in
   let db = try AppDatabase.makeDatabase(at:url)
   let peer = try DatabaseQueue(path:url.path)
   try await peer.write { try $0.execute(sql:"UPDATE restore_state SET generation=1") }
   do { _ = try await BackupRestoreService(database:db).prepareImport(data:Data(contentsOf:URL(fileURLWithPath:"/private/tmp/r2/min.json"))) } catch { print("peer prepare",error) }
   do { try await db.write { _ in } } catch { print("peer write",error) }
   do { _ = try await db.captureFence() } catch { print("peer fence",error) }
   print("peer state",try await db.coordinationState())
  }
 }
 @Test func runtime() async throws {
  let db = try AppDatabase.makeDatabase(inMemory:true)
  try await db.write { _ = try PortableStore.insertMedia($0,metadata:testMetadata([testMediaRef(.tvSeries,1)],runtime:RuntimeMinutes(45))) }
  print("runtime blockers",try await BackupExportService(database:db).evaluateExportEligibility().blockingReasons)
  try await db.write { try $0.execute(sql:"INSERT INTO media(kind,title) VALUES('SERIES',x'41'); UPDATE media_aliases SET media_id=2") }
  print("owner moved",try await db.read {try Int.fetchAll($0,sql:"SELECT media_id FROM media_aliases")})
 }
}
