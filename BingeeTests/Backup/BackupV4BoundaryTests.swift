import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupV4BoundaryTests {
    private static let empty = #"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-01-01T00:00:00Z","movies":[],"series":[]}"#

    @Test(arguments: [0, 1, 2, 3, 5])
    func unsupportedVersionIsNotRetried(_ version: Int64) async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let service = BackupRestoreService(database: db)
        let bytes = Data(Self.empty.replacingOccurrences(of: ":4,", with: ":\(version),").utf8)
        await #expect(throws: BackupRestoreFailure.inputRejected(.unsupportedVersion(version))) {
            _ = try await service.prepareImport(data: bytes)
        }
        #expect(try await db.coordinationState().revision == 0)
    }

    /// The skipped values hold the same keys, quotes and brackets, which never count as root properties.
    @Test func formatAndVersionPrecedeTitlesInAnyOrder() throws {
        func decode(_ properties: [String]) throws -> BackupV4Document {
            try BackupV4Decoder.decode(data: Data("{\(properties.joined(separator: ","))}".utf8))
        }
        let format = #""formatId":"bingee-backup""#, other = #""formatId":"other""#
        let version = #""schemaVersion":4"#, future = #""schemaVersion" : 5 "#
        let invalid = #""movies":[{"schemaVersion":4,"title":"\"]}, \\"}],"series" : [{"formatId":"other","a":[[{}],-1.5e3]}],"extra":null"#
        for properties in [[format, future, invalid], [format, invalid, future], [future, invalid, format], [invalid, future, format]] {
            #expect(throws: BackupV4Error.unsupportedVersion(5)) { try decode(properties) }
        }
        for properties in [[other, future, invalid], [future, invalid, other], [invalid, other]] {
            #expect(throws: BackupV4Error.invalidFormatID("other")) { try decode(properties) }
        }
        #expect(throws: BackupV4Error.invalidStructure("missing schemaVersion")) { try decode([invalid, format]) }
        #expect(throws: BackupV4Error.invalidStructure("missing formatId")) { try decode([version, invalid]) }
        #expect(throws: BackupV4Error.duplicateProperty("schemaVersion")) { try decode([format, version, future]) }
        #expect(throws: BackupV4Error.malformedJSON("expected ',' or '}' in root object")) {
            try BackupV4Decoder.decode(data: Data(#"{"movies":[{"title":"A"},"schemaVersion":5}"#.utf8))
        }

        let titles = [#""exportedAt":"2026-01-01T00:00:00Z""#, #""movies":[{"tmdbId":1,"title":"\"]}, \\","favorite":true}]"#, #""series":[]"#]
        let document = try decode([format, version] + titles)
        #expect(document.movies.map(\.title) == [#""]}, \"#])
        #expect(try decode(titles + [version, format]) == document)
    }

    @Test func duplicateKeysAndUnknownSubtrees() throws {
        func parse(_ value: String) throws {
            let input = Self.empty.dropLast() + #","extra":"# + value + "}"
            _ = try BackupV4Decoder.decode(data: Data(input.utf8))
        }
        #expect(throws: BackupV4Error.duplicateProperty("id")) {
            try parse(#"[{"id":0,"\u0069d":1}]"#)
        }
        for depth in [16, 17] {
            let tree = String(repeating: "[", count: depth) + "0" + String(repeating: "]", count: depth)
            if depth == 16 { try parse(tree) }
            else { #expect(throws: BackupV4Error.self) { try parse(tree) } }
        }
        try parse("[" + String(repeating: "0,", count: 1022) + "0]")
        #expect(throws: BackupV4Error.self) { try parse("[" + String(repeating: "0,", count: 1023) + "0]") }
        for bytes: [UInt8] in [[0xc0, 0x80], [0xed, 0xa0, 0x80], [0xf4, 0x90, 0x80, 0x80], [0xe2]] {
            #expect(throws: BackupV4Error.invalidUTF8) { try BackupV4Decoder.decode(data: Data(bytes)) }
        }
    }

    @Test func inclusiveByteBoundsAndChunkedInput() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let data = Data(Self.empty.utf8)
        let service = BackupRestoreService(database: db, maxEncodedBytes: data.count)
        var source = MemoryBackupByteSource(data)
        let plan = try await service.prepareImport(from: &source, chunkSize: 1)
        var oversized = MemoryBackupByteSource(data + Data([32]))
        do {
            _ = try await service.prepareImport(from: &oversized, chunkSize: data.count)
            Issue.record("Accepted a trailing byte above the input ceiling")
        } catch BackupRestoreFailure.inputRejected(.sizeLimitExceeded(let actual, let limit)) {
            #expect(actual == limit + 1)
        }
        let writer = BackupExportService(database: db, clock: { plan.preview.exportedAt }, maxBytes: data.count)
        let canonical = Data(Self.empty.dropLast().appending(#","lists":[]}"#).utf8)
        do {
            _ = try await writer.testExport()
            Issue.record("Expected export to reject output exceeding maxBytes")
        } catch BackupV4OperationalError.limitExceeded {}
        let canonicalWriter = BackupExportService(database: db, clock: { plan.preview.exportedAt }, maxBytes: canonical.count)
        #expect(try await canonicalWriter.testExport().data == canonical)
    }

    @Test(arguments: ["MOVIE", "SERIES"])
    func nonRepresentableReleaseYearPreservesDestination(_ kind: String) async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let day = try #require(CivilDate(year: 10000, month: 1, day: 1))
        try await db.write { db in
            try db.execute(sql: """
                INSERT INTO media(id,kind,title,release_day) VALUES(1,?,X'41',?);
                INSERT INTO media_aliases VALUES('TMDB',?,1,1,0);
                INSERT INTO favorites VALUES(1,NULL,NULL);
                """, arguments: [kind, day.epochDay, kind])
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("sentinel".utf8)
        try original.write(to: url)
        await #expect(throws: BackupV4OperationalError.invalidYear) {
            _ = try await BackupExportService(database: db).exportV4(to: url)
        }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func memoryEncoderRejectsLossyAndConflictingRecords() throws {
        var doc = try BackupV4Decoder.decode(data: Data(Self.empty.utf8))
        doc.movies = [.init(tmdbId: 1, title: "Movie", year: 10000, favorite: true)]
        #expect(throws: BackupV4OperationalError.invalidYear) { try BackupV4Encoder.encodeToData(doc) }
        doc.movies[0].year = 2026
        doc.movies[0].watchedDate = CivilDate(iso8601: "2026-01-01")
        #expect(throws: BackupV4OperationalError.self) { try BackupV4Encoder.encodeToData(doc) }
        doc.movies[0].watchedDate = nil
        doc.movies[0].tmdbAliases = [2]
        doc.movies.append(.init(tmdbId: 2, title: "Other", favorite: true))
        #expect(throws: BackupV4Error.self) { try BackupV4Encoder.encodeToData(doc) }
        doc.movies = []
        let ep = BackupV4WatchedEpisode(tmdbId: 1, season: 1, episode: 2, watchedAt: doc.exportedAt)
        var other = ep
        other.tmdbId = 2
        doc.series = [.init(tmdbId: 1, title: "Series", watchedEpisodes: [ep, other])]
        #expect(throws: BackupV4Error.self) { try BackupV4Encoder.encodeToData(doc) }
        doc.series[0].watchedEpisodes = [ep]
        doc.series.append(.init(tmdbId: 2, title: "Other", watchedEpisodes: [ep]))
        #expect(throws: BackupV4Error.self) { try BackupV4Encoder.encodeToData(doc) }
    }

    @Test func localizedDiagnostics() {
        for failure: BackupV4Error in [.unreadable, .invalidUTF8, .malformedJSON(""), .duplicateProperty(""),
             .unsupportedVersion(3), .invalidFormatID(""), .invalidStructure(""), .invalidTimestamp(""),
             .invalidCivilDate(""), .duplicateIdentity(""), .conflictingReference(""), .limitExceeded(""),
             .sizeLimitExceeded(actual: 2, limit: 1)] {
            let en = BackupPreviewPresenter.describeFailure(failure, language: .english)
            let it = BackupPreviewPresenter.describeFailure(failure, language: .italian)
            #expect(en != it && !en.isEmpty && !it.isEmpty)
        }
        for error: BackupV4OperationalError in [.invalidYear, .invalidData(""), .limitExceeded("")] {
            #expect(BackupPreviewPresenter.exportError(error, language: .english) !=
                    BackupPreviewPresenter.exportError(error, language: .italian))
        }
    }
}
