import Foundation
import GRDB
import Testing
@testable import Bingee

struct BackupV4Tests {
    private static let validFixtureNames = [
        "valid-aliases.json",
        "valid-full.json",
        "valid-minimal.json"
    ]

    private static let invalidFixtureExpectations: [(name: String, matches: @Sendable (BackupV4Error) -> Bool)] = [
        ("invalid-abandoned-outside-library.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-alias-conflict.json", { if case .duplicateIdentity = $0 { true } else { false } }),
        ("invalid-alias-duplicate.json", { if case .duplicateIdentity = $0 { true } else { false } }),
        ("invalid-alias-null.json", { if case .malformedJSON = $0 { true } else { false } }),
        ("invalid-alias-primary.json", { if case .duplicateIdentity = $0 { true } else { false } }),
        ("invalid-conflicting-episode-coordinates.json", { if case .conflictingReference = $0 { true } else { false } }),
        ("invalid-conflicting-episode-id-cross-series.json", { if case .conflictingReference = $0 { true } else { false } }),
        ("invalid-duplicate-movie-id.json", { if case .duplicateIdentity = $0 { true } else { false } }),
        ("invalid-duplicate-property.json", { if case .duplicateProperty = $0 { true } else { false } }),
        ("invalid-duplicate-series-id.json", { if case .duplicateIdentity = $0 { true } else { false } }),
        ("invalid-favorite-timestamp-without-flag.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-malformed.json", { if case .malformedJSON = $0 { true } else { false } }),
        ("invalid-no-personal-data.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-rating-range.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-rating-timestamp-order.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-timestamp.json", { if case .invalidTimestamp = $0 { true } else { false } }),
        ("invalid-tmdb-id-overflow.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-unsupported-version.json", { $0 == .unsupportedVersion(99) }),
        ("invalid-watched-date-without-watched-at.json", { if case .invalidStructure = $0 { true } else { false } }),
        ("invalid-wrong-format.json", { if case .invalidFormatID = $0 { true } else { false } })
    ]

    @Test("All 23 Android v4 fixtures match expected valid/invalid outcomes")
    func androidV4Fixtures() throws {
        #if targetEnvironment(simulator)
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/BackupV4", isDirectory: true)
        let onDisk = Set(
            try FileManager.default
                .contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
                .map(\.lastPathComponent)
        )
        let expectedNames = Set(Self.validFixtureNames + Self.invalidFixtureExpectations.map(\.name))
        #expect(onDisk == expectedNames)
        #endif

        for name in Self.validFixtureNames {
            let data = try Data(contentsOf: ConformanceHarnessSupport.fixture(name))
            let doc = try BackupV4Decoder.decode(data: data)
            let encoded = try BackupV4Encoder.encodeToData(doc)
            let roundTripped = try BackupV4Decoder.decode(data: encoded)
            var canonical = doc
            canonical.movies.sort { $0.tmdbId < $1.tmdbId }
            canonical.series.sort { $0.tmdbId < $1.tmdbId }
            #expect(roundTripped == canonical, "Round-trip mismatch for \(name)")
        }

        for (name, matches) in Self.invalidFixtureExpectations {
            let data = try Data(contentsOf: ConformanceHarnessSupport.fixture(name))
            do {
                _ = try BackupV4Decoder.decode(data: data)
                Issue.record("Expected invalid fixture \(name) to be rejected")
            } catch let error as BackupV4Error {
                #expect(matches(error), "Unexpected BackupV4Error \(error) for \(name)")
            } catch {
                Issue.record("Expected BackupV4Error for \(name), got \(error)")
            }
        }
    }

    @Test("PortableInstant nanosecond precision and clock-independent CivilDate round-trip")
    func timestampAndCivilDatePrecision() throws {
        let exported = try BackupV4DateCodec.parseUTCInstant("2026-12-22T00:15:30.123456789Z")
        let rated = try BackupV4DateCodec.parseUTCInstant("1999-12-31T23:59:59.000000001Z")
        let farFutureDate = try BackupV4DateCodec.parseCivilDate("9999-12-31")
        let farPastDate = try BackupV4DateCodec.parseCivilDate("0001-01-01")

        let doc = BackupV4Document(
            exportedAt: exported,
            movies: [
                BackupV4Movie(
                    tmdbId: 550,
                    title: "Fight Club",
                    tmdbAliases: [551, 552],
                    year: 1999,
                    addedAt: rated,
                    favorite: true,
                    favoriteAddedAt: rated,
                    watchedAt: exported,
                    watchedDate: farFutureDate,
                    rating: BackupV4Rating(value: 10, ratedAt: rated, updatedAt: rated)
                )
            ],
            series: [
                BackupV4Series(
                    tmdbId: 550, // Cross-type reuse allowed
                    title: "Example Series",
                    tmdbAliases: [9007199254740991], // 2^53 - 1
                    addedAt: rated,
                    completedAt: exported,
                    watchedDate: farPastDate,
                    abandoned: true,
                    watchedEpisodes: [
                        BackupV4WatchedEpisode(tmdbId: 1001, season: 0, episode: 1, watchedAt: exported)
                    ]
                )
            ]
        )

        var chunks = 0
        var output = Data()
        try BackupV4Encoder.encode(doc) { chunk in
            chunks += 1
            output.append(chunk)
        }
        #expect(chunks >= 1)

        let jsonString = try #require(String(data: output, encoding: .utf8))
        #expect(jsonString.contains("2026-12-22T00:15:30.123456789Z"))
        #expect(jsonString.contains("1999-12-31T23:59:59.000000001Z"))
        #expect(jsonString.contains("\"watchedDate\":\"9999-12-31\""))
        #expect(jsonString.contains("\"watchedDate\":\"0001-01-01\""))
        #expect(!jsonString.contains("updatedAt")) // omitted when equal to ratedAt

        let decoded = try BackupV4Decoder.decode(data: output)
        #expect(decoded == doc)
    }

    @Test("Consolidated GRDB v1 baseline enforces is_alias single primary and preserves tables")
    func baselineV1SchemaAndAliases() async throws {
        let db = try AppDatabase.makeDatabase(inMemory: true)
        try await db.read { db in
            let migrations = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
            #expect(migrations == ["v1_baseline", "v2_custom_lists_release_precision", "v3_local_list_recency", "v4_local_episode_withdrawal"])
            #expect(try db.tableExists("media"))
            #expect(try db.tableExists("media_aliases"))
            #expect(try db.tableExists("media_details"))
            #expect(try db.tableExists("calendar_refresh"))
            #expect(try db.tableExists("background_refresh_titles"))
            #expect(try db.tableExists("background_refresh_schedule"))
            #expect(try db.tableExists("release_notification_ledger"))
            #expect(try db.tableExists("release_notification_aliases"))
        }

        // Verify is_alias column and unique single primary (is_alias = 0) per media_id.
        try await db.write { db in
            try db.execute(sql: "INSERT INTO media (id, kind, title) VALUES (1, 'MOVIE', X'41')")
            try db.execute(sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 100, 1, 0)")
            try db.execute(sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 101, 1, 1)")
            do {
                try db.execute(sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 102, 1, 0)")
                Issue.record("Expected unique single-primary constraint violation")
            } catch let error as DatabaseError {
                #expect(error.resultCode == .SQLITE_CONSTRAINT)
            }
        }
    }

    @Test("Opening an incompatible pre-v4 database throws without deleting the file")
    func incompatibleDatabaseIsNotDeleted() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-v4-incompat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("legacy.sqlite")
        do {
            let pool = try DatabasePool(path: dbURL.path)
            try pool.write { db in
                try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT PRIMARY KEY)")
                try db.execute(sql: "INSERT INTO grdb_migrations VALUES ('v0_foundation_bootstrap')")
                try db.execute(sql: "CREATE TABLE sentinel (val TEXT)")
                try db.execute(sql: "INSERT INTO sentinel VALUES ('preserve-me')")
            }
            try pool.close()
        }

        #expect(throws: PersistenceError.incompatibleDatabaseSchema(existingMigrations: ["v0_foundation_bootstrap"])) {
            _ = try AppDatabase.makeDatabase(at: dbURL)
        }

        // File and sentinel row MUST still exist untouched.
        #expect(FileManager.default.fileExists(atPath: dbURL.path))
        let verifyPool = try DatabasePool(path: dbURL.path)
        defer { try? verifyPool.close() }
        let sentinel = try verifyPool.read { db in
            try String.fetchOne(db, sql: "SELECT val FROM sentinel")
        }
        #expect(sentinel == "preserve-me")
    }
}
