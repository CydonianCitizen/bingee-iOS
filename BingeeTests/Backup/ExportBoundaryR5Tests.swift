import Foundation
import Testing
@testable import Bingee

struct ExportBoundaryR5Tests {
    private let t = PortableInstant(iso8601: "2026-06-02T00:00:00Z")!
    private let preferences = PortablePreferences(
        notificationLeadDays: .one, notifyMovieReleases: true,
        notifySeasonPremieres: true, notifyEpisodeAirings: true
    )

    @Test func sealProbeRequiresActualBytesAndBindsTimestamp() throws {
        let graph = PortableBackupGraph(media: [], preferences: preferences)
        let prepared = try BackupGraphValidator.prepareExportGraph(graph, exportedAt: t)
        let snapshot = try prepared.measuredSnapshot(maxEncodedBytes: 613)
        #expect(snapshot.assessedAt == t)
        #expect(snapshot.exportEligibility.isExportable)
        #expect(snapshot.exportEligibility.estimatedEncodedBytes == 613)
        let encoded = try CanonicalBackupV3Encoder.encodeWithSnapshot(graph, exportedAt: t, maxEncodedBytes: 613)
        #expect(encoded.data.count == 613)
        #expect(encoded.snapshot == snapshot)
        #expect(try BackupCodec.exportCanonicalV3(snapshot, exportedAt: t) == encoded.data)
        let tight = try prepared.measuredSnapshot(maxEncodedBytes: 612)
        #expect(!tight.exportEligibility.isExportable)
        #expect(throws: BackupExportError.blocked(tight.exportEligibility)) {
            try CanonicalBackupV3Encoder.encode(snapshot, exportedAt: t, maxEncodedBytes: 612)
        }
        let later = t.adding(nanoseconds: 1)!
        let bytes = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: later)
        #expect(bytes.count == 623)
        #expect(try snapshot.reassess(at: later, maxEncodedBytes: bytes.count).estimatedEncodedBytes == bytes.count)
        #expect(throws: BackupExportError.self) {
            try BackupCodec.exportCanonicalV3(snapshot, exportedAt: later, maxEncodedBytes: 613)
        }

        let metadata = try testMetadata([testMediaRef(.movie, 42)], title: ExactText("Synthetic"))
        let retained = PortableBackupGraph(media: [
            .init(metadata: metadata, retention: .init(sourceVersion: .v2, reasons: [.metadataOnly]))
        ], preferences: preferences)
        let protected = try BackupCodec.validateForExport(retained, exportedAt: t)
        #expect(protected.exportEligibility.estimatedEncodedBytes == 905)
        #expect(protected.preview.requiresImportOnlyConfirmation)
        #expect(throws: BackupExportError.blocked(protected.exportEligibility)) {
            try BackupCodec.exportCanonicalV3(protected, exportedAt: t)
        }
    }

    @Test func unsupportedSourcesCannotEscapeThroughAnyWriter() throws {
        for source in [ExternalProvider.imdb, .tvdb, .tvTime] {
            let ref = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: source, literal: "tt0133093")!)
            let metadata = MediaItem.PortableMetadata(aliases: MediaAliases([ref])!, title: ExactText("Synthetic"))!
            let graph = PortableBackupGraph(media: [
                .init(metadata: metadata, facts: .init(favorite: Favorite(addedAt: t)))
            ], preferences: preferences)
            let snapshot = try BackupCodec.validateForExport(graph, exportedAt: t)
            let verdict = snapshot.exportEligibility
            #expect(verdict.blockingReasons == [
                .unsupportedExternalProvider(path: "$.data.media[0].externalRefs[0]", provider: source)
            ])
            if source == .imdb { #expect(verdict.estimatedEncodedBytes == 936) }
            let error = BackupExportError.blocked(verdict)
            #expect(throws: error) { try BackupCodec.exportCanonicalV3(graph, exportedAt: t) }
            #expect(throws: error) { try BackupCodec.exportCanonicalV3(snapshot, exportedAt: t) }
            #expect(throws: error) { try CanonicalBackupV3Encoder.encode(graph, exportedAt: t) }
            #expect(throws: error) { try CanonicalBackupV3Encoder.encode(snapshot, exportedAt: t) }
            #expect(throws: error) { try CanonicalBackupV3Encoder.encodeWithSnapshot(graph, exportedAt: t) }
            let combined = try snapshot.reassess(at: t, maxEncodedBytes: 1)
            #expect(combined.blockingReasons.count == 2)
            #expect(throws: BackupExportError.blocked(combined)) {
                try BackupCodec.exportCanonicalV3(snapshot, exportedAt: t, maxEncodedBytes: 1)
            }
        }
    }

    @Test func duplicateDomainDeclarationCannotBecomeASnapshot() throws {
        let metadata = try testMetadata([testMediaRef(.movie, 42)], title: ExactText("Synthetic"))
        let row = PortableBackupGraph.MediaInput(metadata: metadata, facts: .init(favorite: Favorite(addedAt: t)))
        let graph = PortableBackupGraph(media: [row, row], preferences: preferences)
        do {
            _ = try BackupCodec.validateForExport(graph, exportedAt: t)
            Issue.record("Duplicate alias accepted")
        } catch let failure as BackupFailure {
            #expect(failure.code == .duplicateMediaDeclaration)
            #expect(throws: BackupExportError.invalidGraph(failure)) {
                try BackupCodec.exportCanonicalV3(graph, exportedAt: t)
            }
            #expect(throws: BackupExportError.invalidGraph(failure)) {
                try CanonicalBackupV3Encoder.encodeWithSnapshot(graph, exportedAt: t)
            }
        }
    }
}
