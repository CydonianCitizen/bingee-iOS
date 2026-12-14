import Foundation
import Testing
@testable import Bingee
struct SealProbe {
 @Test func unmeasured() throws {
  let t = PortableInstant(iso8601:"2026-06-02T00:00:00Z")!
  let p = PortablePreferences(notificationLeadDays:.one, notifyMovieReleases:true, notifySeasonPremieres:true, notifyEpisodeAirings:true)
  let g = PortableBackupGraph(media:[], preferences:p)
  let prepared = try BackupGraphValidator.prepareExportGraph(g, exportedAt:t)
  let v = prepared.seal(exportEligibility:.init(blockingReasons:[])).exportEligibility
  let measured = try BackupGraphValidator.validateForExport(g, exportedAt:t)
  let bytes = try CanonicalBackupV3Encoder.encodeWithSnapshot(g, exportedAt:t).data
  let tight = try BackupGraphValidator.validateForExport(g, exportedAt:t,maxEncodedBytes:bytes.count-1)
  print("manual seal",v.isExportable,v.estimatedEncodedBytes as Any,"real",measured.exportEligibility,"bytes",bytes.count,"tight",tight.exportEligibility)
  #expect(measured.exportEligibility.estimatedEncodedBytes == bytes.count)
  #expect(!tight.exportEligibility.isExportable)
 }
}
extension SealProbe {
 @Test func retained() throws {
  let t = PortableInstant(iso8601:"2026-06-02T00:00:00Z")!
  let p = PortablePreferences(notificationLeadDays:.one, notifyMovieReleases:true, notifySeasonPremieres:true, notifyEpisodeAirings:true)
  let m = try testMetadata([testMediaRef(.movie, 42)], title:ExactText("Synthetic"))
  let g = PortableBackupGraph(media:[.init(metadata:m,retention:.init(sourceVersion:.v2,reasons:[.metadataOnly]))],preferences:p)
  let prepared = try BackupGraphValidator.prepareExportGraph(g,exportedAt:t)
  let manual = prepared.seal(exportEligibility:.init(blockingReasons:[]))
  let real = try BackupGraphValidator.validateForExport(g,exportedAt:t)
  print("retained manual",manual.exportEligibility.isExportable,manual.exportEligibility.estimatedEncodedBytes as Any,"real",real.exportEligibility)
  do { let bytes = try BackupCodec.exportCanonicalV3(manual,exportedAt:t); print("manual writer",bytes.count) } catch {print("manual writer",error)}
 }
}
extension SealProbe {
 @Test func unsupported() throws {
  let t = PortableInstant(iso8601:"2026-06-02T00:00:00Z")!
  let p = PortablePreferences(notificationLeadDays:.one, notifyMovieReleases:true, notifySeasonPremieres:true, notifyEpisodeAirings:true)
  let r = MediaReference(kind:.movie, identifier:ExternalIdentifier(provider:.imdb,literal:"tt0133093")!)
  let m = MediaItem.PortableMetadata(aliases:MediaAliases([r])!,title:ExactText("Synthetic"))!
  let g = PortableBackupGraph(media:[.init(metadata:m,facts:.init(favorite:Favorite(addedAt:t)))],preferences:p)
  let prepared = try BackupGraphValidator.prepareExportGraph(g,exportedAt:t)
  print("provider blockers",prepared.nonTMDBBlockers)
  let manual = prepared.seal(exportEligibility:.init(blockingReasons:[]))
  do { _ = try BackupCodec.exportCanonicalV3(g,exportedAt:t); print("graph accepted") } catch {print("graph",error)}
  do { let bytes = try BackupCodec.exportCanonicalV3(manual,exportedAt:t); print("manual provider writer",bytes.count,String(decoding:bytes,as:UTF8.self)) } catch {print("manual provider writer",error)}
 }
}
