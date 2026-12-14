import CryptoKit
import Darwin
import Foundation
import Testing
@testable import Bingee

struct BackupCorpusAndBoundaryTests {
    /// Approved D-02 / D-03 early-rejection divergences relative to pinned Android 1.3.1 (`f204d8ec`).
    private static let approvedSwiftDivergences: [String: BackupErrorCategory] = [
        "generated/duplicate-member.json": .malformedJSON,
        "generated/alias-resolved-rating-collision.json": .duplicateIdentity
    ]

    /// Accepted fixtures that are intentionally non-reexportable under D-02 Option A.
    private static let expectedImportOnlyFixtures: Set<String> = [
        "generated/series-runtime.json",
        "generated/legacy-over-v3.json"
    ]

    // MARK: - Complete Packaged & Boundary Corpus (Sections 14 & 15)

    @Test func executesComplete46CaseCorpusAgainstFixtureOutcomesAndAndroidReferences() throws {
        let repoRoot = try Self.repositoryRoot()
        let bootstrapRoot = repoRoot.appendingPathComponent("ios-bootstrap-v2", isDirectory: true)
        let outcomesURL = bootstrapRoot.appendingPathComponent("backup/expected/fixture-outcomes.json")
        let outcomesData = try Data(contentsOf: outcomesURL)
        let outcomes = try JSONDecoder().decode(FixtureOutcomesManifest.self, from: outcomesData)

        let restoreInstant = try #require(PortableInstant(iso8601: outcomes.restoreTime))
        let restoreLocalDate = try #require(CivilDate(iso8601: outcomes.restoreLocalDate))
        let context = RestoreValidationContext(restoreInstant: restoreInstant, restoreLocalDate: restoreLocalDate)

        // Use externally generated Python directory if provided via env var, else synthesize deterministically into temp.
        let env = ProcessInfo.processInfo.environment
        let externalGeneratedDir = env["BINGEE_GENERATED_FIXTURES_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let auditExportDir = env["BINGEE_EXPORT_AUDIT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let auditExportDir {
            try FileManager.default.createDirectory(at: auditExportDir, withIntermediateDirectories: true)
        }

        let tempGeneratedDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-corpus-gen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempGeneratedDir) }
        if externalGeneratedDir == nil {
            try FileManager.default.createDirectory(at: tempGeneratedDir, withIntermediateDirectories: true)
        }

        let generator = DeterministicBoundaryVectorBuilder(bootstrapRoot: bootstrapRoot)
        #expect(outcomes.cases.count == 46)

        for entry in outcomes.cases {
            let fileURL: URL
            if entry.fixture.hasPrefix("generated/") {
                let name = String(entry.fixture.dropFirst("generated/".count))
                if let externalGeneratedDir {
                    fileURL = externalGeneratedDir.appendingPathComponent(name)
                } else {
                    let target = tempGeneratedDir.appendingPathComponent(name)
                    let synthesized = try generator.buildVector(named: String(name.dropLast(".json".count)))
                    try synthesized.write(to: target)
                    fileURL = target
                }
            } else {
                fileURL = bootstrapRoot.appendingPathComponent(entry.fixture)
            }

            let rawBytes = try Data(contentsOf: fileURL)
            #expect(rawBytes.count == entry.byteCount, "Byte count mismatch for \(entry.fixture)")
            #expect(Self.sha256Hex(rawBytes) == entry.sha256, "SHA-256 mismatch for \(entry.fixture)")

            let expectedSwiftOutcome: String
            if let divergence = Self.approvedSwiftDivergences[entry.fixture] {
                expectedSwiftOutcome = divergence.rawValue
            } else {
                expectedSwiftOutcome = entry.expected
            }

            do {
                let snapshot = try BackupCodec.importBackup(fileURL: fileURL, context: context)
                #expect(expectedSwiftOutcome == "ACCEPTED", "Unexpected ACCEPTED for \(entry.fixture), expected \(expectedSwiftOutcome)")

                if Self.expectedImportOnlyFixtures.contains(entry.fixture) {
                    #expect(snapshot.exportEligibility.isImportOnly, "Expected import-only for \(entry.fixture)")
                    #expect(snapshot.preview.requiresImportOnlyConfirmation)
                    #expect(throws: BackupExportError.self) {
                        _ = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: snapshot.exportedAt)
                    }
                } else {
                    #expect(snapshot.exportEligibility.isExportable, "Expected exportable for \(entry.fixture), blockers: \(snapshot.exportEligibility.blockingReasons)")
                    let canonicalV3 = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: snapshot.exportedAt)
                    #expect(canonicalV3.count <= BackupLimits.maxEncodedBytes)

                    // Verify stable second decode/encode cycle without drift.
                    let reimported = try BackupCodec.importBackup(data: canonicalV3, context: context)
                    let reencoded = try BackupCodec.exportCanonicalV3(reimported, exportedAt: reimported.exportedAt)
                    #expect(reencoded == canonicalV3, "Second canonical cycle drifted for \(entry.fixture)")

                    // Optionally emit Swift canonical v3 export for host-side compare.py verification.
                    if let auditExportDir {
                        let safeName = entry.fixture.replacingOccurrences(of: "/", with: "__")
                        try canonicalV3.write(to: auditExportDir.appendingPathComponent(safeName))
                    }
                }
            } catch let failure as BackupFailure {
                #expect(
                    failure.category.rawValue == expectedSwiftOutcome,
                    "Outcome mismatch for \(entry.fixture): got \(failure.category.rawValue) (\(failure.code.rawValue) at \(failure.path)), expected \(expectedSwiftOutcome)"
                )
            }
        }
    }

    @Test func genuineAndroidReferenceExportsRoundTripCleanlyAndPreserveAllPortableFacts() throws {
        let repoRoot = try Self.repositoryRoot()
        let refDir = repoRoot.appendingPathComponent("ios-bootstrap-v2/backup/reference", isDirectory: true)
        let context = BackupTestJSON.defaultRestoreContext()

        let minimalURL = refDir.appendingPathComponent("android-reference-minimal-v3.json")
        let fullURL = refDir.appendingPathComponent("android-reference-full-v3.json")

        let minimalBytes = try Data(contentsOf: minimalURL)
        let fullBytes = try Data(contentsOf: fullURL)

        let minimalSnap = try BackupCodec.importBackup(data: minimalBytes, context: context)
        let fullSnap = try BackupCodec.importBackup(data: fullBytes, context: context)

        #expect(minimalSnap.exportEligibility.isExportable)
        #expect(fullSnap.exportEligibility.isExportable)
        #expect(!minimalSnap.normalizations.hasAnyNormalization)
        #expect(!fullSnap.normalizations.hasAnyNormalization)

        // Verify key full-profile facts.
        #expect(fullSnap.counts == PortableStore.PortableRecordCounts(
            media: 4, seasons: 5, episodes: 6, library: 2, movieProgress: 1,
            seriesProgress: 1, abandonedSeries: 1, episodeProgress: 4, ratings: 2
        ))
        #expect(fullSnap.favoriteCount == 1)
        #expect(fullSnap.preferences.theme == .dark)
        #expect(fullSnap.preferences.language == .italian)
        #expect(fullSnap.preferences.hideEpisodeSpoilers)

        // Explicitly re-encode at the original historical exportedAt timestamp for byte-for-byte comparison.
        let minimalReencoded = try BackupCodec.exportCanonicalV3(minimalSnap, exportedAt: minimalSnap.exportedAt)
        let fullReencoded = try BackupCodec.exportCanonicalV3(fullSnap, exportedAt: fullSnap.exportedAt)

        #expect(minimalReencoded == minimalBytes)
        #expect(fullReencoded == fullBytes)
    }

    // MARK: - Large Valid Legacy V2 & Timing/Memory Measurements (Section 15)

    @Test func largeValidLegacyV2InputAndLargeV3PerformanceMeasurements() throws {
        let context = BackupTestJSON.defaultRestoreContext()
        let repoRoot = try Self.repositoryRoot()
        let bootstrapRoot = repoRoot.appendingPathComponent("ios-bootstrap-v2", isDirectory: true)
        let generator = DeterministicBoundaryVectorBuilder(bootstrapRoot: bootstrapRoot)

        // 1. Measure 100k episodes + 100k progress (v3 boundary, ~23.4 MiB) decode, validate, and encode.
        let progressAtLimitBytes = try generator.buildVector(named: "progress-at-limit")
        let rssBefore = Self.currentResidentBytes()

        let t0 = ContinuousClock.now
        let acquired = try BackupInputReader.acquire(data: progressAtLimitBytes)
        let tAcquire = ContinuousClock.now
        let wire = try BackupWireDecoder.decode(acquired, alreadyValidatedUTF8: true)
        let tDecode = ContinuousClock.now
        let snap = try BackupGraphValidator.validateImport(wire, context: context)
        let tValidate = ContinuousClock.now
        let encoded = try BackupCodec.exportCanonicalV3(snap, exportedAt: snap.exportedAt)
        let tEncode = ContinuousClock.now

        #expect(snap.counts.episodes == 100_000)
        #expect(snap.counts.episodeProgress == 100_000)
        #expect(snap.exportEligibility.isExportable)
        #expect(encoded.count <= BackupLimits.maxEncodedBytes)

        // 2. Measure large valid legacy v2 backup: 150,000 episodes + 150,000 episodeProgress (~34 MiB, well under 50 MiB).
        let legacy150kBytes = try Self.buildLargeLegacyV2(episodeCount: 150_000, progressCount: 150_000)
        #expect(legacy150kBytes.count <= BackupLimits.maxEncodedBytes)

        let l0 = ContinuousClock.now
        let legacySnap = try BackupCodec.importBackup(data: legacy150kBytes, context: context)
        let lEnd = ContinuousClock.now

        #expect(legacySnap.sourceVersion == .v2)
        #expect(legacySnap.counts.episodes == 150_000)
        #expect(legacySnap.counts.episodeProgress == 150_000)
        #expect(legacySnap.exportEligibility.isImportOnly)
        #expect(legacySnap.exportEligibility.blockingReasons.contains(.episodesExceedV3Limit(actual: 150_000, limit: 100_000)))
        #expect(legacySnap.exportEligibility.blockingReasons.contains(.episodeProgressExceedV3Limit(actual: 150_000, limit: 100_000)))
        #expect(throws: BackupExportError.self) {
            _ = try BackupCodec.exportCanonicalV3(legacySnap, exportedAt: legacySnap.exportedAt)
        }

        let rssAfter = Self.currentResidentBytes()
        let peakRSS = Self.peakResidentBytes()

        let metricsReport = """
        [M1.3-METRICS] progress-at-limit (100k ep + 100k prog, \(progressAtLimitBytes.count) B): \
        acquire=\(Self.ms(tAcquire - t0))ms, decode=\(Self.ms(tDecode - tAcquire))ms, \
        validate=\(Self.ms(tValidate - tDecode))ms, encode=\(Self.ms(tEncode - tValidate))ms, \
        encodedBytes=\(encoded.count) | \
        legacy-v2-150k (150k ep + 150k prog, \(legacy150kBytes.count) B): \
        totalImport=\(Self.ms(lEnd - l0))ms | \
        rssBefore=\(rssBefore / 1_048_576)MiB, rssAfter=\(rssAfter / 1_048_576)MiB, peakRSS=\(peakRSS / 1_048_576)MiB
        """
        print(metricsReport)

        if let metricsPath = ProcessInfo.processInfo.environment["BINGEE_METRICS_OUTPUT_PATH"] {
            try Data((metricsReport + "\n").utf8).write(to: URL(fileURLWithPath: metricsPath))
        }
    }

    // MARK: - Helpers

    private static func buildLargeLegacyV2(episodeCount: Int, progressCount: Int) throws -> Data {
        var out = Data()
        out.reserveCapacity(36_000_000)
        out.append(contentsOf: """
        {"formatId":"bingee-backup","schemaVersion":2,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"SERIES","title":"Legacy Big","genres":[]}],"seasons":[{"mediaRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"11"},"seasonNumber":1,"episodeCount":\(episodeCount)}],"episodes":[
        """.utf8)
        for i in 1...episodeCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"seasonRef\":{\"source\":\"TMDB\",\"externalId\":\"11\"},\"externalRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"episodeNumber\":\(i),\"title\":\"E\"}".utf8)
        }
        out.append(contentsOf: "],\"library\":[],\"movieProgress\":[],\"episodeProgress\":[".utf8)
        for i in 1...progressCount {
            if i > 1 { out.append(0x2C) }
            out.append(contentsOf: "{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"watchedAt\":\"2026-06-01T12:00:00Z\"}".utf8)
        }
        out.append(contentsOf: "],\"ratings\":[],\"preferences\":{\"notificationLeadDays\":1,\"notifyMovieReleases\":true,\"notifySeasonPremieres\":true,\"notifyEpisodeAirings\":true}}}".utf8)
        return out
    }

    private static func repositoryRoot(filePath: String = #filePath) throws -> URL {
        let url = URL(fileURLWithPath: filePath)
            .deletingLastPathComponent() // Backup
            .deletingLastPathComponent() // BingeeTests
            .deletingLastPathComponent() // repo root
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("ios-bootstrap-v2").path) else {
            throw NSError(domain: "BackupCorpusTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not locate ios-bootstrap-v2 from \(filePath)"])
        }
        return url
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func ms(_ duration: Duration) -> String {
        let comps = duration.components
        let millis = Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1e15
        return String(format: "%.1f", millis)
    }

    private static func currentResidentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kerr == KERN_SUCCESS ? info.resident_size : 0
    }

    private static func peakResidentBytes() -> UInt64 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return UInt64(max(0, usage.ru_maxrss))
    }
}

private struct FixtureOutcomesManifest: Decodable {
    let formatVersion: Int
    let restoreTime: String
    let restoreLocalDate: String
    let cases: [CaseEntry]

    struct CaseEntry: Decodable {
        let fixture: String
        let expected: String
        let observed: String
        let byteCount: Int
        let sha256: String
    }
}

/// Self-contained Swift mirror of `ios-bootstrap-v2/backup/fixtures/generate.py` producing
/// byte-for-byte identical deterministic vectors (verified against `fixture-outcomes.json` SHA-256).
struct DeterministicBoundaryVectorBuilder {
    let bootstrapRoot: URL

    func buildVector(named name: String) throws -> Data {
        let fixturesDir = bootstrapRoot.appendingPathComponent("backup/fixtures", isDirectory: true)
        let minimalCompact = try compactifyJSON(try Data(contentsOf: fixturesDir.appendingPathComponent("valid-v3-empty.json")))
        let fullCompact = try compactifyJSON(try Data(contentsOf: fixturesDir.appendingPathComponent("valid-v3-parity.json")))

        if name == "bytes-at-limit" || name == "bytes-over-limit" {
            let padLen = BackupLimits.maxEncodedBytes - minimalCompact.count + (name == "bytes-over-limit" ? 1 : 0)
            var out = minimalCompact
            out.append(Data(repeating: 0x20, count: padLen))
            return out
        }
        if name == "invalid-utf8" {
            return minimalCompact + Data([0xFF])
        }
        if name == "duplicate-member" {
            return replaceFirst(in: minimalCompact, target: "\"schemaVersion\":3", replacement: "\"schemaVersion\":4,\"schemaVersion\":3")
        }
        if name == "numeric-exact" || name == "numeric-fraction" {
            let rep = name == "numeric-exact" ? "\"rating\":9e0" : "\"rating\":9.5"
            return replaceFirst(in: fullCompact, target: "\"rating\":9", replacement: rep)
        }
        if name == "numeric-id-max" || name == "numeric-id-overflow" {
            let ident = name == "numeric-id-max" ? "\"9223372036854775807\"" : "\"9223372036854775808\""
            return replaceAll(in: fullCompact, target: "\"1399\"", replacement: ident)
        }
        if name == "int32-max" || name == "int32-overflow" {
            let val = name == "int32-max" ? "2147483647" : "2147483648"
            return replaceFirst(in: fullCompact, target: "\"runtimeMinutes\":97", replacement: "\"runtimeMinutes\":\(val)")
        }
        if name == "genre-id-max" || name == "genre-id-schema-overflow" {
            let val = name == "genre-id-max" ? "9223372036854775807" : "9223372036854776000"
            return replaceFirst(in: fullCompact, target: "\"genreId\":18", replacement: "\"genreId\":\(val)")
        }
        if name == "genre-omitted-null-pair" {
            return replaceFirst(
                in: fullCompact,
                target: "{\"name\":\"Etichetta legacy\",\"source\":null,\"genreId\":null}",
                replacement: "{\"name\":\"Etichetta legacy\"}"
            )
        }
        if name == "leading-zero" {
            return replaceFirst(
                in: fullCompact,
                target: "\"movieProgress\":[{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"1399\"}",
                replacement: "\"movieProgress\":[{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"001399\"}"
            )
        }
        if name == "leading-zero-collision" {
            return replaceFirst(
                in: fullCompact,
                target: "\"externalRefs\":[{\"source\":\"TMDB\",\"externalId\":\"1399\"}]",
                replacement: "\"externalRefs\":[{\"source\":\"TMDB\",\"externalId\":\"1399\"},{\"source\":\"TMDB\",\"externalId\":\"001399\"}]"
            )
        }
        if name == "alias-resolved-rating-collision" {
            var out = replaceFirst(
                in: fullCompact,
                target: "\"externalRefs\":[{\"source\":\"TMDB\",\"externalId\":\"1399\"}]",
                replacement: "\"externalRefs\":[{\"source\":\"TMDB\",\"externalId\":\"1399\"},{\"source\":\"TMDB\",\"externalId\":\"9991399\"}]"
            )
            let dupRating = ",{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"9991399\"},\"mediaType\":\"MOVIE\",\"rating\":9,\"ratedAt\":\"2026-06-01T12:00:00Z\",\"updatedAt\":\"2026-06-01T12:00:00.125001009Z\"}"
            out = replaceFirst(
                in: out,
                target: "\"updatedAt\":\"2026-06-01T12:00:00.125001Z\"}]",
                replacement: "\"updatedAt\":\"2026-06-01T12:00:00.125001Z\"}\(dupRating)]"
            )
            return out
        }
        if name == "unsupported-artwork" {
            return replaceFirst(
                in: fullCompact,
                target: "\"posterUrl\":null",
                replacement: "\"posterUrl\":\"https://artwork.invalid/poster.jpg\""
            )
        }
        if name == "series-runtime" {
            return replaceFirst(
                in: fullCompact,
                target: "\"title\":\"Orbite\",\"originalTitle\":null,\"overview\":null,\"posterUrl\":null,\"releaseDate\":null,\"isFavorite\":false,\"favoriteAddedAt\":null,\"runtimeMinutes\":null",
                replacement: "\"title\":\"Orbite\",\"originalTitle\":null,\"overview\":null,\"posterUrl\":null,\"releaseDate\":null,\"isFavorite\":false,\"favoriteAddedAt\":null,\"runtimeMinutes\":43"
            )
        }
        if name == "future-date-at-cutoff" || name == "future-date-before-cutoff" {
            let exportedAt = name == "future-date-at-cutoff"
                ? "2026-06-02T10:00:00Z"
                : "2026-06-02T09:59:59.999999999Z"
            var out = replaceFirst(in: fullCompact, target: "\"exportedAt\":\"2026-06-02T00:00:00Z\"", replacement: "\"exportedAt\":\"\(exportedAt)\"")
            out = replaceFirst(in: out, target: "\"watchedDate\":\"2026-05-31\"", replacement: "\"watchedDate\":\"2026-06-03\"")
            return out
        }
        if name == "unicode-precision" {
            var out = replaceFirst(in: fullCompact, target: "\"title\":\"Luce 東京 🎬\"", replacement: "\"title\":\"e\u{0301} é 東京 🎬\"")
            out = replaceFirst(
                in: out,
                target: "\"episodeProgress\":[{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"100\"},\"watchedAt\":\"2026-06-01T12:00:00.125001009Z\"}",
                replacement: "\"episodeProgress\":[{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"100\"},\"watchedAt\":\"1969-12-31T23:59:59.999999999Z\"}"
            )
            return out
        }
        if name.hasPrefix("episodes-") || name.hasPrefix("progress-") || name == "legacy-over-v3" {
            let total = (name.hasSuffix("over-limit") || name == "legacy-over-v3") ? 100_001 : 100_000
            let episodeCount = name.hasPrefix("progress-") ? 100_000 : total
            let progressCount = name.hasPrefix("progress-") ? total : 0

            var episodesJSON = Data()
            episodesJSON.reserveCapacity(episodeCount * 146)
            for i in 1...episodeCount {
                if i > 1 { episodesJSON.append(0x2C) }
                episodesJSON.append(contentsOf: "{\"seasonRef\":{\"source\":\"TMDB\",\"externalId\":\"11\"},\"episodeNumber\":\(i),\"title\":\"Synthetic\",\"externalRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"}}".utf8)
            }

            var progressJSON = Data()
            if progressCount > 0 {
                progressJSON.reserveCapacity(progressCount * 90)
                for i in 1...progressCount {
                    if i > 1 { progressJSON.append(0x2C) }
                    progressJSON.append(contentsOf: "{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"\(i)\"},\"watchedAt\":\"2026-06-01T12:00:00Z\"}".utf8)
                }
            }

            var text = String(decoding: fullCompact, as: UTF8.self)
            if name == "legacy-over-v3" {
                text = text.replacingOccurrences(of: "\"schemaVersion\":3", with: "\"schemaVersion\":2")
            }
            let epStart = text.range(of: "\"episodes\":[")!.upperBound
            let epEnd = text.range(of: "],\"library\":[")!.lowerBound
            let progStart = text.range(of: "\"episodeProgress\":[")!.upperBound
            let progEnd = text.range(of: "],\"ratings\":[")!.lowerBound

            var result = Data()
            result.reserveCapacity(episodesJSON.count + progressJSON.count + 4096)
            result.append(contentsOf: text[..<epStart].utf8)
            result.append(episodesJSON)
            result.append(contentsOf: text[epEnd..<progStart].utf8)
            result.append(progressJSON)
            result.append(contentsOf: text[progEnd...].utf8)
            return result
        }

        throw NSError(domain: "BoundaryGenerator", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown generated case: \(name)"])
    }

    private final class CompactJSONBuffer {
        var data = Data()
    }

    /// Re-emits a parsed JSON document in Python `json.dumps(..., ensure_ascii=False, separators=(",", ":"))` style,
    /// preserving exact member order and raw UTF-8 characters.
    private func compactifyJSON(_ data: Data) throws -> Data {
        let out = CompactJSONBuffer()
        out.data.reserveCapacity(data.count)
        try StrictJSONReader.withReader(data: data) { reader in
            try appendCompactValue(&reader, to: out)
        }
        return out.data
    }

    private func appendCompactValue(_ reader: inout StrictJSONReader, to out: CompactJSONBuffer) throws {
        switch try reader.peekTokenKind(path: "$") {
        case .null:
            _ = try reader.consumeNullIfPresent(path: "$")
            out.data.append(contentsOf: "null".utf8)
        case .bool:
            let b = try reader.readBool(path: "$")
            out.data.append(contentsOf: (b ? "true" : "false").utf8)
        case .number:
            let raw = try reader.readRawNumber(path: "$")
            out.data.append(contentsOf: raw.string.utf8)
        case .string:
            let s = try reader.readString(maxUTF16Units: nil, path: "$")
            appendCompactString(s, to: out)
        case .array:
            out.data.append(0x5B)
            try reader.readArray(maxItems: nil, path: "$") { reader, i in
                if i > 0 { out.data.append(0x2C) }
                try appendCompactValue(&reader, to: out)
            }
            out.data.append(0x5D)
        case .object:
            out.data.append(0x7B)
            var first = true
            try reader.readObject(path: "$") { reader, key, tracker in
                let text = key.makeExactText()
                try tracker.markUnknown(key: text, objectPath: "$")
                if !first { out.data.append(0x2C) }
                first = false
                appendCompactString(text, to: out)
                out.data.append(0x3A)
                try appendCompactValue(&reader, to: out)
            }
            out.data.append(0x7D)
        }
    }

    private func appendCompactString(_ s: ExactText, to out: CompactJSONBuffer) {
        out.data.append(0x22)
        for byte in s.string.utf8 {
            switch byte {
            case 0x22: out.data.append(contentsOf: "\\\"".utf8)
            case 0x5C: out.data.append(contentsOf: "\\\\".utf8)
            case 0x08: out.data.append(contentsOf: "\\b".utf8)
            case 0x0C: out.data.append(contentsOf: "\\f".utf8)
            case 0x0A: out.data.append(contentsOf: "\\n".utf8)
            case 0x0D: out.data.append(contentsOf: "\\r".utf8)
            case 0x09: out.data.append(contentsOf: "\\t".utf8)
            case 0x00...0x1F: out.data.append(contentsOf: String(format: "\\u%04x", byte).utf8)
            default: out.data.append(byte)
            }
        }
        out.data.append(0x22)
    }

    private func replaceFirst(in data: Data, target: String, replacement: String) -> Data {
        let s = String(decoding: data, as: UTF8.self)
        guard let range = s.range(of: target) else { return data }
        var copy = s
        copy.replaceSubrange(range, with: replacement)
        return Data(copy.utf8)
    }

    private func replaceAll(in data: Data, target: String, replacement: String) -> Data {
        let s = String(decoding: data, as: UTF8.self)
        return Data(s.replacingOccurrences(of: target, with: replacement).utf8)
    }
}
