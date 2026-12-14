@testable import Bingee
func forge(_ g: BackupGraphValidator.PreparedExportGraph, _ v: BackupExportEligibility, _ d: BackupWireDocument) {
    _ = BackupValidationSeal()
    _ = BackupExportEligibility(blockingReasons: [], estimatedEncodedBytes: 1)
    _ = ValidatedBackupSnapshot(graph: g, exportEligibility: v)
    _ = BackupGraphValidator.PreparedExportGraph(assessmentInstant: g.exportedAt, sourceVersion: .v3, exportedAt: g.exportedAt, media: [], seasons: [], episodes: [], preferences: g.preferences, counts: g.counts, favoriteCount: 0, normalizations: g.normalizations, nonTMDBBlockers: [])
    _ = BackupExportEligibilityEvaluator.NonByteEvaluation(g, at: g.exportedAt)
    _ = BackupWireDocument(schemaVersion: .v3, exportedAt: g.exportedAt, data: d.data, normalizations: d.normalizations)
    _ = BackupExportResult(encodedData: .init(), exportedAt: g.exportedAt, counts: g.counts, favoriteCount: 0, preferences: g.preferences, snapshotGeneration: 0, snapshotRevision: 0)
    _ = BackupFileExportResult(destinationURL: .init(fileURLWithPath: "/tmp"), publishedByteCount: 0, exportedAt: g.exportedAt, counts: g.counts, favoriteCount: 0, snapshotGeneration: 0, snapshotRevision: 0)
}
