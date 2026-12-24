import CryptoKit
import Foundation
import Testing
@testable import Bingee

struct BackupV4BaselineTests {
    // Handwritten compact v4 records. Keep the expected bytes independent of both writers.
    private static let header = #"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-08-04T10:00:00.123456789Z","movies":["#
    private static let movie = #"{"tmdbId":1,"title":"A\"\\\n東京","tmdbAliases":[2,3],"year":2024,"addedAt":"2026-01-01T00:00:00Z","favorite":true,"favoriteAddedAt":"2026-01-01T00:00:01Z","watchedAt":"2026-01-02T00:00:00Z","watchedDate":"2026-01-02","rating":{"value":8,"ratedAt":"2026-01-02T01:00:00Z","updatedAt":"2026-01-02T02:00:00Z"}}"#
    private static let show = #"{"tmdbId":1,"title":"B","tmdbAliases":[2,3],"year":2025,"addedAt":"2026-01-01T00:00:00Z","favorite":true,"completedAt":"2026-01-02T00:00:00Z","watchedDate":"2026-01-02","abandoned":true,"rating":{"value":7,"ratedAt":"2026-01-02T01:00:00Z"},"watchedEpisodes":["#
    private static let first = #"{"tmdbId":41,"season":0,"episode":1,"watchedAt":"2026-01-01T00:00:00.000000001Z"}"#
    private static let second = #"{"tmdbId":42,"season":1,"episode":2,"watchedAt":"2026-01-01T00:00:00.123Z"}"#

    private static func writers(_ input: Data) async throws -> (memory: Data, file: Data) {
        let doc = try BackupV4Decoder.decode(data: input)
        let memory = try BackupV4Encoder.encodeToData(doc)
        let database = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? database.close() }
        let restore = BackupRestoreService(database: database)
        let plan = try await restore.prepareImport(data: input)
        let outcome = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        try #require(outcome.didCommitDatabaseChanges)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let exporter = BackupExportService(database: database, clock: { doc.exportedAt })
        _ = try await exporter.exportV4(to: url)
        return (memory, try Data(contentsOf: url))
    }

    @Test func fixedTimestampBytes() async throws {
        let prefix = Self.header + Self.movie + #"],"series":["# + Self.show
        let expected = Data((prefix + Self.first + "," + Self.second + #"]}],"lists":[]}"#).utf8)
        let bytes = try await Self.writers(expected)
        #expect(bytes.memory == expected)
        #expect(bytes.file == expected)
    }

    @Test func reversedAliasesAndEpisodes() async throws {
        let prefix = (Self.header + Self.movie + #"],"series":["# + Self.show)
            .replacingOccurrences(of: "[2,3]", with: "[3,2]")
        let input = Data((prefix + Self.second + "," + Self.first + #"]}],"lists":[]}"#).utf8)
        let bytes = try await Self.writers(input)
        let sorted = (Self.header + Self.movie + #"],"series":["# + Self.show) + Self.first + "," + Self.second + #"]}],"lists":[]}"#
        #expect(bytes.file == Data(sorted.utf8))
        #expect(bytes.memory == bytes.file)
    }

    @Test func androidFullWriterBytes() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/BackupV4/valid-full.json")
        let bytes = try await Self.writers(Data(contentsOf: fixture))
        let hash = SHA256.hash(data: bytes.file).map { String(format: "%02x", $0) }.joined()
        #expect(hash == "f392a06ac97014cf8b80af76f8ec80b7a270bb488b9a88603e1d33cb61e48624")
        let memory = try BackupV4Decoder.decode(data: bytes.memory)
        let file = try BackupV4Decoder.decode(data: bytes.file)
        #expect(memory.movies.map(\.tmdbId) == [600, 1399])
        #expect(memory.series.map(\.tmdbId) == [202, 1399])
        #expect(file.movies.map(\.tmdbId) == [600, 1399])
        #expect(file.series.map(\.tmdbId) == [202, 1399])
        var reordered = memory
        reordered.movies.reverse()
        reordered.series.reverse()
        #expect(try BackupV4Encoder.encodeToData(reordered) == bytes.file)
        #expect(bytes.memory == bytes.file)
    }

    @Test func strictV4Parsing() throws {
        let valid = Self.header + #"{"tmdbId":1,"title":"A","favorite":true}],"series":[]}"#
        _ = try BackupV4Decoder.decode(data: Data(valid.utf8))
        for token in ["1.5", "1.0", "1e0", "-1", "01", "9007199254740992", "9223372036854775808"] {
            let input = valid.replacingOccurrences(of: #""tmdbId":1"#, with: #""tmdbId":"# + token)
            #expect(throws: BackupV4Error.self) { try BackupV4Decoder.decode(data: Data(input.utf8)) }
        }
        for input in [
            valid.replacingOccurrences(of: #""title":"#, with: #""tit\u006ce":"B","title":"#),
            valid.replacingOccurrences(of: #""series":[]}"#, with: #""series":[],"series":[]}"#),
            String(valid.dropLast()), valid + "{}", valid.replacingOccurrences(of: "]}", with: "],}")
        ] {
            #expect(throws: BackupV4Error.self) { try BackupV4Decoder.decode(data: Data(input.utf8)) }
        }
    }
}
