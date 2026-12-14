import Foundation
import Testing
@testable import Bingee

struct StrictJSONAndNumericTests {
    // MARK: - Bounded Input Acquisition (Section 3)

    @Test func boundedAcquisitionEnforcesExactByteCeilingAndDistinguishesUnreadable() throws {
        let validPayload = Data("{\"ok\":true}".utf8)
        let exactLimit = validPayload.count

        let exactInMemory = try BackupInputReader.acquire(data: validPayload, maxBytes: exactLimit)
        #expect(exactInMemory == validPayload)

        let overLimitData = validPayload + Data(" ".utf8)
        do {
            _ = try BackupInputReader.acquire(data: overLimitData, maxBytes: exactLimit)
            Issue.record("Expected TOO_LARGE for maxBytes + 1 in memory")
        } catch let failure as BackupFailure {
            #expect(failure.category == .tooLarge)
            #expect(failure.stage == .acquisition)
            #expect(failure.code == .byteLimitExceeded)
        }

        // Chunked source enforces actual bytes read, stopping immediately at maxBytes + 1.
        struct CountingChunkSource: BackupByteSource {
            let chunk: Data
            var reads = 0
            mutating func readChunk(maxBytes: Int) throws -> Data {
                reads += 1
                return Data(chunk.prefix(maxBytes))
            }
        }
        var infiniteSource = CountingChunkSource(chunk: Data(repeating: 0x20, count: 1024))
        do {
            _ = try BackupInputReader.acquire(from: &infiniteSource, maxBytes: 2048, chunkSize: 1024)
            Issue.record("Expected TOO_LARGE from unbounded chunk source")
        } catch let failure as BackupFailure {
            #expect(failure.category == .tooLarge)
            #expect(failure.code == .byteLimitExceeded)
        }
        // Only 3 chunks read (1024 + 1024 + 1 sentinel byte) — never unbounded allocation.
        #expect(infiniteSource.reads == 3)

        // File-based acquisition: exact limit passes, limit + 1 fails, missing/directory fails UNREADABLE.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-input-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let exactFile = tempDir.appendingPathComponent("exact.json")
        try validPayload.write(to: exactFile)
        #expect(try BackupInputReader.acquire(fileURL: exactFile, maxBytes: exactLimit, chunkSize: 4) == validPayload)

        let overFile = tempDir.appendingPathComponent("over.json")
        try overLimitData.write(to: overFile)
        do {
            _ = try BackupInputReader.acquire(fileURL: overFile, maxBytes: exactLimit, chunkSize: 4)
            Issue.record("Expected TOO_LARGE for file of maxBytes + 1")
        } catch let failure as BackupFailure {
            #expect(failure.category == .tooLarge)
            #expect(failure.code == .byteLimitExceeded)
        }

        // Missing file -> UNREADABLE (distinct from TOO_LARGE).
        let missingFile = tempDir.appendingPathComponent("does-not-exist.json")
        do {
            _ = try BackupInputReader.acquire(fileURL: missingFile)
            Issue.record("Expected UNREADABLE for missing file")
        } catch let failure as BackupFailure {
            #expect(failure.category == .unreadable)
            #expect(failure.code == .fileUnreadable)
        }

        // Directory URL -> UNREADABLE.
        do {
            _ = try BackupInputReader.acquire(fileURL: tempDir)
            Issue.record("Expected UNREADABLE for directory")
        } catch let failure as BackupFailure {
            #expect(failure.category == .unreadable)
            #expect(failure.code == .fileUnreadable)
        }

        // Non-file URL -> UNREADABLE.
        do {
            _ = try BackupInputReader.acquire(fileURL: URL(string: "https://example.invalid/backup.json")!)
            Issue.record("Expected UNREADABLE for non-file URL")
        } catch let failure as BackupFailure {
            #expect(failure.category == .unreadable)
            #expect(failure.code == .fileUnreadable)
        }

        // Failing stream source -> UNREADABLE.
        struct FailingSource: BackupByteSource {
            struct IOError: Error {}
            mutating func readChunk(maxBytes: Int) throws -> Data { throw IOError() }
        }
        var failingSource = FailingSource()
        do {
            _ = try BackupInputReader.acquire(from: &failingSource)
            Issue.record("Expected UNREADABLE for failing stream")
        } catch let failure as BackupFailure {
            #expect(failure.category == .unreadable)
            #expect(failure.code == .fileUnreadable)
        }
    }

    @Test func acquisitionSupportsCancellationAndSnapshotDoesNotRereadMutableFile() throws {
        var source = MemoryBackupByteSource(Data(repeating: 0x20, count: 4096))
        var chunksSeen = 0
        #expect(throws: CancellationError.self) {
            _ = try BackupInputReader.acquire(
                from: &source,
                maxBytes: 4096,
                chunkSize: 512,
                isCancelled: {
                    chunksSeen += 1
                    return chunksSeen >= 2
                }
            )
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-immutable-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("backup.json")
        let validJSON = BackupTestJSON.minimalV3()
        try validJSON.write(to: fileURL)

        let context = BackupTestJSON.defaultRestoreContext()
        let snapshot = try BackupCodec.importBackup(fileURL: fileURL, context: context)

        // Corrupt and then delete the external file; validated snapshot must remain completely independent.
        try Data("CORRUPTED NOT JSON".utf8).write(to: fileURL)
        try FileManager.default.removeItem(at: fileURL)

        let reencoded = try BackupCodec.exportCanonicalV3(snapshot, exportedAt: snapshot.exportedAt)
        let reparsed = try BackupCodec.importBackup(data: reencoded, context: context)
        #expect(reparsed == snapshot)
    }

    @Test(arguments: [
        [UInt8]([0xFF]),                         // invalid byte 0xFF
        [UInt8]([0x80]),                         // stray continuation byte
        [UInt8]([0xC0, 0xAF]),                   // overlong 2-byte '/'
        [UInt8]([0xC1, 0xBF]),                   // overlong 2-byte
        [UInt8]([0xE0, 0x80, 0xAF]),             // overlong 3-byte
        [UInt8]([0xED, 0xA0, 0x80]),             // UTF-8 encoded high surrogate U+D800
        [UInt8]([0xED, 0xBF, 0xBF]),             // UTF-8 encoded low surrogate U+DFFF
        [UInt8]([0xF0, 0x80, 0x80, 0xAF]),       // overlong 4-byte
        [UInt8]([0xF4, 0x90, 0x80, 0x80]),       // code point U+110000 (> U+10FFFF)
        [UInt8]([0xF5, 0x80, 0x80, 0x80]),       // invalid 4-byte lead
        [UInt8]([0xC2]),                         // truncated 2-byte
        [UInt8]([0xE2, 0x82]),                   // truncated 3-byte
        [UInt8]([0xF0, 0x9F, 0x8E])              // truncated 4-byte
    ])
    func rejectsMalformedUTF8Sequences(_ badBytes: [UInt8]) {
        let payload = Data("{\"a\":\"".utf8) + Data(badBytes) + Data("\"}".utf8)
        do {
            _ = try BackupInputReader.acquire(data: payload)
            Issue.record("Expected INVALID_UTF8 for bytes \(badBytes)")
        } catch let failure as BackupFailure {
            #expect(failure.category == .invalidUTF8)
            #expect(failure.code == .invalidUTF8Sequence)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - Strict JSON Parser (Section 4)

    @Test func duplicateKeyDetectionEscapedKeysAndScalarDistinctUnicodeKeys() throws {
        // Direct duplicate at root.
        try expectParseFailure("{\"a\":1,\"a\":2}", code: .duplicateObjectMember)
        // Nested duplicate inside object inside array.
        try expectParseFailure("{\"a\":[{\"x\":1,\"x\":2}]}", code: .duplicateObjectMember)
        // Escaped key decoding to same member name.
        try expectParseFailure("{\"title\":\"A\",\"\\u0074itle\":\"B\"}", code: .duplicateObjectMember)
        try expectParseFailure("{\"é\":1,\"\\u00e9\":2}", code: .duplicateObjectMember)
        try expectParseFailure("{\"🎬\":1,\"\\uD83C\\uDFAC\":2}", code: .duplicateObjectMember)

        // Canonically equivalent but scalar-distinct Unicode keys MUST remain distinct (NFC vs NFD).
        let distinctJSON = Data("{\"é\":1,\"e\\u0301\":2}".utf8)
        var keys: [ExactText] = []
        try StrictJSONReader.withReader(data: distinctJSON) { reader in
            try reader.readObject(path: "$") { reader, key, tracker in
                let text = key.makeExactText()
                try tracker.markUnknown(key: text, objectPath: "$")
                _ = try reader.readInt32(path: "$")
                keys.append(text)
            }
        }
        #expect(keys.count == 2)
        #expect(keys[0] == ExactText("\u{00E9}"))
        #expect(keys[1] == ExactText("e\u{0301}"))
        #expect(keys[0] != keys[1])

        // Duplicate key inside an IGNORED unknown nested object in a real backup MUST still be rejected!
        let backupWithUnknownDup = BackupTestJSON.minimalV3(
            extraRootJSON: ",\"unknownExtra\":{\"nested\":{\"dup\":1,\"\\u0064up\":2}}"
        )
        do {
            _ = try BackupCodec.importBackup(data: backupWithUnknownDup, context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected duplicate key rejection inside ignored unknown object")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.code == .duplicateObjectMember)
        }

        // Scalar-distinct NFC/NFD unknown keys in a real backup MUST both be accepted and ignored.
        let backupWithDistinctUnicodeUnknown = BackupTestJSON.minimalV3(
            extraRootJSON: ",\"é\":1,\"e\\u0301\":2"
        )
        let snapshot = try BackupCodec.importBackup(
            data: backupWithDistinctUnicodeUnknown,
            context: BackupTestJSON.defaultRestoreContext()
        )
        #expect(snapshot.normalizations.unknownFieldsIgnoredCount == 2)
    }

    @Test func strictJSONSurrogatesEscapesTrailingDataAndHostileComplexity() throws {
        // Valid surrogate pair decodes to U+1F3AC (🎬); escaped control chars including \u0000 decode faithfully.
        let validEscapes = Data("{\"s\":\"\\uD83C\\uDFAC\\u0000\\u001f\\b\\f\\n\\r\\t\\/\\\\\\\"\"}".utf8)
        var decodedEscapeValue: ExactText?
        try StrictJSONReader.withReader(data: validEscapes) { reader in
            try reader.readObject(path: "$") { reader, key, tracker in
                try tracker.markKnown(bit: 0, keyName: "s", objectPath: "$")
                #expect(key.equalsASCII("s"))
                decodedEscapeValue = try reader.readString(maxUTF16Units: nil, path: "$.s")
            }
        }
        #expect(decodedEscapeValue == ExactText("🎬\u{0000}\u{001F}\u{0008}\u{000C}\n\r\t/\\\""))

        // Unpaired / invalid surrogates rejected.
        try expectParseFailure("{\"s\":\"\\uD800\"}", code: .unpairedSurrogate)
        try expectParseFailure("{\"s\":\"\\uD83Cabc\"}", code: .unpairedSurrogate)
        try expectParseFailure("{\"s\":\"\\uD83C\\u0041\"}", code: .unpairedSurrogate)
        try expectParseFailure("{\"s\":\"\\uDC00\"}", code: .unpairedSurrogate)
        try expectParseFailure("{\"s\":\"\\uDC00\\uD800\"}", code: .unpairedSurrogate)

        // Malformed escapes & unescaped control chars.
        try expectParseFailure("{\"s\":\"\\x41\"}", code: .invalidStringEscape)
        try expectParseFailure("{\"s\":\"\\'\"}", code: .invalidStringEscape)
        try expectParseFailure("{\"s\":\"\\u123\"}", code: .invalidStringEscape)
        try expectParseFailure("{\"s\":\"\\u123G\"}", code: .invalidStringEscape)
        try expectParseFailure("{\"s\":\"line1\nline2\"}", code: .unescapedControlCharacter)
        try expectParseFailure(Data([0x7B, 0x22, 0x73, 0x22, 0x3A, 0x22, 0x00, 0x22, 0x7D]), code: .unescapedControlCharacter)

        // Trailing data / second document / non-RFC syntax.
        try expectParseFailure("{}{}", code: .trailingData)
        try expectParseFailure("{} 1", code: .trailingData)
        try expectParseFailure("{} ,", code: .trailingData)
        try expectParseFailure("{\"a\":1,}", code: .jsonSyntaxError)
        try expectParseFailure("[1,]", code: .jsonSyntaxError)
        try expectParseFailure("{a:1}", code: .jsonSyntaxError)
        try expectParseFailure("{'a':1}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":01}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":+1}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":1.}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":.5}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":1e}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":NaN}", code: .jsonSyntaxError)
        try expectParseFailure("{\"a\":Infinity}", code: .jsonSyntaxError)
        try expectParseFailure("/* comment */ {}", code: .jsonSyntaxError)
        // UTF-8 BOM rejected.
        try expectParseFailure(Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8), code: .jsonSyntaxError)

        // Truncated input.
        try expectParseFailure("", code: .truncatedInput)
        try expectParseFailure("{", code: .truncatedInput)
        try expectParseFailure("{\"a\":", code: .truncatedInput)
        try expectParseFailure("{\"a\":\"unterminated", code: .truncatedInput)
        try expectParseFailure("[1, 2", code: .truncatedInput)

        // Hostile nesting depth: depth 64 succeeds, depth 65 fails, depth 10,000 fails fast iteratively without crashing.
        let depth64 = Data((String(repeating: "[", count: 64) + String(repeating: "]", count: 64)).utf8)
        try StrictJSONReader.withReader(data: depth64) { reader in
            try reader.skipValue(path: "$", trackAsUnknown: false)
        }

        let depth65 = Data((String(repeating: "[", count: 65) + String(repeating: "]", count: 65)).utf8)
        try expectParseFailure(depth65, code: .nestingDepthExceeded)

        let depth10000 = Data((String(repeating: "{\"a\":", count: 10_000) + "1" + String(repeating: "}", count: 10_000)).utf8)
        try expectParseFailure(depth10000, code: .nestingDepthExceeded)

        // Hostile depth inside an ignored unknown field in a real backup is also bounded iteratively.
        let hostileUnknown = BackupTestJSON.minimalV3(
            extraRootJSON: ",\"evil\":" + String(repeating: "[", count: 500) + String(repeating: "]", count: 500)
        )
        do {
            _ = try BackupCodec.importBackup(data: hostileUnknown, context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected nestingDepthExceeded on hostile unknown field")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.code == .nestingDepthExceeded)
        }

        // Huge numeric token (> 1,024 bytes) rejected fast; exact 1,024-byte token accepted.
        let exactNumeric1024 = Data(("{\"n\":9." + String(repeating: "0", count: 1_022) + "}").utf8)
        try StrictJSONReader.withReader(data: exactNumeric1024) { reader in
            try reader.skipValue(path: "$", trackAsUnknown: false)
        }
        let overNumeric1025 = Data(("{\"n\":9." + String(repeating: "0", count: 1_023) + "}").utf8)
        try expectParseFailure(overNumeric1025, code: .numericTokenTooLong)
        let hugeNumber = Data(("{\"n\":" + String(repeating: "9", count: 2048) + "}").utf8)
        try expectParseFailure(hugeNumber, code: .numericTokenTooLong)

        // Exact maxTotalJSONValues boundary: N values accepted, N + 1 values rejected with tokenComplexityExceeded.
        #expect(BackupLimits.maxTotalJSONValues == 12_000_000)
        let exactTenValues = Data("[1,2,3,4,5,6,7,8,9]".utf8) // 1 array + 9 elements = 10 values
        try StrictJSONReader.withReader(data: exactTenValues, maxTotalValues: 10) { reader in
            try reader.skipValue(path: "$", trackAsUnknown: false)
            #expect(reader.totalValues == 10)
        }
        let elevenValues = Data("[1,2,3,4,5,6,7,8,9,10]".utf8) // 1 array + 10 elements = 11 values
        do {
            try StrictJSONReader.withReader(data: elevenValues, maxTotalValues: 10) { reader in
                try reader.skipValue(path: "$", trackAsUnknown: false)
            }
            Issue.record("Expected tokenComplexityExceeded at maxTotalValues + 1")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.stage == .parse)
            #expect(failure.code == .tokenComplexityExceeded)
            #expect(failure.code.isDefensiveParserLimit)
        }

        // Exact maxSkippedUnknownValues boundary: N unknown values accepted, N + 1 rejected with tokenComplexityExceeded.
        #expect(BackupLimits.maxSkippedUnknownValues == 1_000_000)
        try StrictJSONReader.withReader(data: exactTenValues, maxSkippedUnknownValues: 10) { reader in
            try reader.skipValue(path: "$.unknown", trackAsUnknown: true)
            #expect(reader.totalValues == 10)
        }
        do {
            try StrictJSONReader.withReader(data: elevenValues, maxSkippedUnknownValues: 10) { reader in
                try reader.skipValue(path: "$.unknown", trackAsUnknown: true)
            }
            Issue.record("Expected tokenComplexityExceeded at maxSkippedUnknownValues + 1")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.stage == .parse)
            #expect(failure.code == .tokenComplexityExceeded)
        }

        // Exact maxObjectKeyUTF16Units boundary: 8,192 accepted, 8,193 rejected.
        let exactKey8192 = Data(("{\"" + String(repeating: "a", count: BackupLimits.maxObjectKeyUTF16Units) + "\":1}").utf8)
        try StrictJSONReader.withReader(data: exactKey8192) { reader in
            try reader.skipValue(path: "$", trackAsUnknown: false)
        }
        let overKey8193 = Data(("{\"" + String(repeating: "a", count: BackupLimits.maxObjectKeyUTF16Units + 1) + "\":1}").utf8)
        try expectParseFailure(overKey8193, code: .objectKeyTooLong)

        // Oversized object key with trailing escape rejected via readObject without copying over-limit prefix.
        let oversizedEscapedKey = BackupTestJSON.minimalV3(
            extraRootJSON: ",\"" + String(repeating: "a", count: BackupLimits.maxObjectKeyUTF16Units + 1) + "\\n\":1"
        )
        do {
            _ = try BackupCodec.importBackup(data: oversizedEscapedKey, context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected objectKeyTooLong for oversized escaped key")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.code == .objectKeyTooLong)
        }

        // Deferred $.data containing a media object with 12 known keys + 4,090 unknown keys (<= 4,096) stays accepted regardless of root key order.
        let unknownMediaProps = (0..<4_090).map { "\"u\($0)\":0" }.joined(separator: ",")
        let deferredDataWithWideMedia = Data("""
        {"data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"Wide","originalTitle":null,"overview":null,"posterUrl":null,"releaseDate":null,"isFavorite":true,"favoriteAddedAt":null,"runtimeMinutes":null,"genres":[],\(unknownMediaProps)}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}},"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z"}
        """.utf8)
        let wideSnapshot = try BackupCodec.importBackup(
            data: deferredDataWithWideMedia,
            context: BackupTestJSON.defaultRestoreContext()
        )
        #expect(wideSnapshot.counts.media == 1)
        #expect(wideSnapshot.normalizations.unknownFieldsIgnoredCount == 4_090)

        // Indexed episode and episodeProgress decode errors keep field-qualified paths.
        let badEpisode = Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[],"seasons":[],"episodes":[{"seasonRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"2"},"episodeNumber":"bad","title":"Ep"}],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
        do {
            _ = try BackupCodec.importBackup(data: badEpisode, context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected invalid episodeNumber failure")
        } catch let failure as BackupFailure {
            #expect(failure.path == "$.data.episodes[0].episodeNumber")
        }

        let badEpisodeProgress = Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[{"episodeRef":{"source":"TMDB","externalId":"2"},"watchedAt":"not-an-instant"}],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """.utf8)
        do {
            _ = try BackupCodec.importBackup(data: badEpisodeProgress, context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected invalid watchedAt failure")
        } catch let failure as BackupFailure {
            #expect(failure.code == .invalidTimestamp)
            #expect(failure.path == "$.data.episodeProgress[0].watchedAt")
        }
    }

    // MARK: - Exact Numeric Decoding (Section 5)

    @Test func exactIntegerConversionRegressionVectors() {
        // Exact valid Int64 vectors (no Double intermediary!).
        let validInt64: [(String, Int64, Bool)] = [
            ("0", 0, true),
            ("-0", 0, false),
            ("0.0", 0, false),
            ("-0.0", 0, false),
            ("0.00000", 0, false),
            ("0e0", 0, false),
            ("-0e0", 0, false),
            ("0e100", 0, false),
            ("-0.0e-100", 0, false),
            ("0e1000000", 0, false),
            ("1", 1, true),
            ("1.0", 1, false),
            ("1e0", 1, false),
            ("1E+0", 1, false),
            ("100e-2", 1, false),
            ("0.5e1", 5, false),
            ("0.00000000000000000001e20", 1, false),
            ("100000000000000000000e-20", 1, false),
            ("9007199254740993", 9_007_199_254_740_993, true), // 2^53 + 1 (exact!)
            ("-2147483648", Int64(Int32.min), true),
            ("2147483647", Int64(Int32.max), true),
            ("-9223372036854775808", Int64.min, true),
            ("9223372036854775807", Int64.max, true),
            ("9223372036854775807.0", Int64.max, false),
            ("9.223372036854775807e18", Int64.max, false),
            ("-9.223372036854775808e18", Int64.min, false),
            ("1e18", 1_000_000_000_000_000_000, false)
        ]
        for (raw, expected, canonical) in validInt64 {
            let result = ExactJSONInteger.parseInt64(raw)
            #expect(result == .success(.init(value: expected, isCanonicalIntegerSpelling: canonical)), "Vector: \(raw)")
        }

        // Exact Int32 boundary checks.
        #expect(ExactJSONInteger.parseInt32("-2147483648") == .success(.init(value: Int32.min, isCanonicalIntegerSpelling: true)))
        #expect(ExactJSONInteger.parseInt32("2147483647") == .success(.init(value: Int32.max, isCanonicalIntegerSpelling: true)))
        #expect(ExactJSONInteger.parseInt32("2.147483647e9") == .success(.init(value: Int32.max, isCanonicalIntegerSpelling: false)))
        #expect(ExactJSONInteger.parseInt32("-2.147483648e9") == .success(.init(value: Int32.min, isCanonicalIntegerSpelling: false)))
        #expect(ExactJSONInteger.parseInt32("2147483648") == .failure(.overflow))
        #expect(ExactJSONInteger.parseInt32("-2147483649") == .failure(.overflow))
        #expect(ExactJSONInteger.parseInt32("9007199254740993") == .failure(.overflow))

        // Fractional rejections (including adversarial negative exponents with zero expansion).
        for raw in ["1.5", "0.1", "-0.1", "100e-3", "1e-1", "1e-999999", "9223372036854775807.5"] {
            #expect(ExactJSONInteger.parseInt64(raw) == .failure(.nonIntegral), "Expected nonIntegral for \(raw)")
        }

        // Overflow rejections (including R-15 schema ceiling 9223372036854776000 and adversarial exponents).
        for raw in [
            "9223372036854775808",
            "9223372036854776000",
            "-9223372036854775809",
            "9.223372036854775808e18",
            "-9.223372036854775809e18",
            "1e19",
            "1e999999",
            "18446744073709551615",
            "99999999999999999999"
        ] {
            #expect(ExactJSONInteger.parseInt64(raw) == .failure(.overflow), "Expected overflow for \(raw)")
        }

        // Excessive exponent beyond Int32 scale limit (instant O(len) rejection, zero expansion).
        for raw in ["1e9999999999", "0e9999999999", "1e-9999999999"] {
            #expect(ExactJSONInteger.parseInt64(raw) == .failure(.excessiveExponent), "Expected excessiveExponent for \(raw)")
        }
    }

    @Test func exactNumericFormsAcrossEveryPortableIntegerFieldAndSemanticVsStructureDistinction() throws {
        // Every portable integer field written in integral decimal/exponent form MUST decode accurately.
        let json = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3.0,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [{
              "primaryRef": {"source": "TMDB", "externalId": "1"},
              "externalRefs": [{"source": "TMDB", "externalId": "1"}],
              "mediaType": "MOVIE",
              "title": "Movie",
              "runtimeMinutes": 1.2e2,
              "genres": [{"name": "Sci-Fi", "source": "TMDB", "genreId": 9223372036854775807.0}]
            }, {
              "primaryRef": {"source": "TMDB", "externalId": "2"},
              "externalRefs": [{"source": "TMDB", "externalId": "2"}],
              "mediaType": "SERIES",
              "title": "Series",
              "genres": [{"name": "Precision", "source": "TMDB", "genreId": 9007199254740993}]
            }],
            "seasons": [{
              "mediaRef": {"source": "TMDB", "externalId": "2"},
              "externalRef": {"source": "TMDB", "externalId": "10"},
              "seasonNumber": -0.0e5,
              "episodeCount": 1e0,
              "isKnownEmpty": false
            }],
            "episodes": [{
              "seasonRef": {"source": "TMDB", "externalId": "10"},
              "externalRef": {"source": "TMDB", "externalId": "100"},
              "episodeNumber": 1.0,
              "title": "Ep",
              "runtimeMinutes": 4.5e1
            }],
            "library": [],
            "movieProgress": [],
            "seriesProgress": [],
            "abandonedSeries": [],
            "episodeProgress": [{"episodeRef": {"source": "TMDB", "externalId": "100"}, "watchedAt": "2026-06-01T00:00:00Z"}],
            "ratings": [{
              "mediaRef": {"source": "TMDB", "externalId": "1"},
              "mediaType": "MOVIE",
              "rating": 9e0,
              "ratedAt": "2026-06-01T00:00:00Z",
              "updatedAt": "2026-06-01T00:00:00Z"
            }],
            "preferences": {
              "notificationLeadDays": 7.0,
              "notifyMovieReleases": true,
              "notifySeasonPremieres": true,
              "notifyEpisodeAirings": true,
              "theme": "SYSTEM_DEFAULT",
              "language": "ENGLISH",
              "hideEpisodeSpoilers": false,
              "profileDisplayModes": {
                "watchedMovies": "LIST",
                "watchedTvSeries": "LIST",
                "watchLaterMovies": "LIST",
                "watchLaterTvSeries": "LIST",
                "favoritesMovies": "LIST",
                "favoritesTvSeries": "LIST"
              }
            }
          }
        }
        """
        let snapshot = try BackupCodec.importBackup(
            data: Data(json.utf8),
            context: BackupTestJSON.defaultRestoreContext()
        )
        #expect(snapshot.sourceVersion == .v3)
        #expect(snapshot.media[0].metadata.runtime?.value == 120)
        #expect(snapshot.media[0].metadata.genres[0].identity?.id == Int64.max)
        #expect(snapshot.media[1].metadata.genres[0].identity?.id == 9_007_199_254_740_993)
        #expect(snapshot.seasons[0].identity.number.value == 0)
        #expect(snapshot.seasons[0].coverage.declaredEpisodeCount == 1)
        #expect(snapshot.episodes[0].identity.number.value == 1)
        #expect(snapshot.episodes[0].metadata.runtime?.value == 45)
        #expect(snapshot.media[0].facts.rating?.value == 9)
        #expect(snapshot.preferences.notificationLeadDays == .seven)
        #expect(snapshot.normalizations.nonCanonicalNumericCount >= 7)

        // Distinguish exact numeric failure (INVALID_STRUCTURE) vs semantic failure (VALIDATION).
        let quotedRating = json.replacingOccurrences(of: "\"rating\": 9e0", with: "\"rating\": \"9\"")
        try expectImportFailure(quotedRating, category: .invalidStructure, code: .wrongValueType)

        let boolLeadDays = json.replacingOccurrences(of: "\"notificationLeadDays\": 7.0", with: "\"notificationLeadDays\": true")
        try expectImportFailure(boolLeadDays, category: .invalidStructure, code: .wrongValueType)

        let schemaOverflowGenre = json.replacingOccurrences(of: "9223372036854775807.0", with: "9223372036854776000")
        try expectImportFailure(schemaOverflowGenre, category: .invalidStructure, code: .integerOverflow)

        let int64PlusOneGenre = json.replacingOccurrences(of: "9223372036854775807.0", with: "9223372036854775808")
        try expectImportFailure(int64PlusOneGenre, category: .invalidStructure, code: .integerOverflow)

        let zeroGenre = json.replacingOccurrences(of: "9223372036854775807.0", with: "0")
        try expectImportFailure(zeroGenre, category: .validation, code: .nonPositiveGenreID)

        let negativeGenre = json.replacingOccurrences(of: "9223372036854775807.0", with: "-1")
        try expectImportFailure(negativeGenre, category: .validation, code: .nonPositiveGenreID)

        let outOfRangeRating = json.replacingOccurrences(of: "\"rating\": 9e0", with: "\"rating\": 11")
        try expectImportFailure(outOfRangeRating, category: .validation, code: .invalidRatingRange)

        let zeroRuntime = json.replacingOccurrences(of: "\"runtimeMinutes\": 1.2e2", with: "\"runtimeMinutes\": 0")
        try expectImportFailure(zeroRuntime, category: .validation, code: .nonPositiveRuntime)

        let negativeSeason = json.replacingOccurrences(of: "\"seasonNumber\": -0.0e5", with: "\"seasonNumber\": -1")
        try expectImportFailure(negativeSeason, category: .validation, code: .negativeSeasonNumber)

        let negativeEpisodeCount = json.replacingOccurrences(of: "\"episodeCount\": 1e0", with: "\"episodeCount\": -1")
        try expectImportFailure(negativeEpisodeCount, category: .validation, code: .negativeEpisodeCount)

        let zeroEpisodeNum = json.replacingOccurrences(of: "\"episodeNumber\": 1.0", with: "\"episodeNumber\": 0")
        try expectImportFailure(zeroEpisodeNum, category: .validation, code: .nonPositiveEpisodeNumber)

        let invalidLeadDays = json.replacingOccurrences(of: "\"notificationLeadDays\": 7.0", with: "\"notificationLeadDays\": 2")
        try expectImportFailure(invalidLeadDays, category: .validation, code: .invalidNotificationLeadDays)
    }

    // MARK: - Helpers

    private func expectParseFailure(_ text: String, code: BackupDiagnosticCode) throws {
        try expectParseFailure(Data(text.utf8), code: code)
    }

    private func expectParseFailure(_ data: Data, code: BackupDiagnosticCode) throws {
        do {
            try StrictJSONReader.withReader(data: data) { reader in
                try reader.skipValue(path: "$", trackAsUnknown: false)
            }
            Issue.record("Expected parse failure \(code.rawValue)")
        } catch let failure as BackupFailure {
            #expect(failure.category == .malformedJSON)
            #expect(failure.code == code)
        }
    }

    private func expectImportFailure(
        _ json: String,
        category: BackupErrorCategory,
        code: BackupDiagnosticCode
    ) throws {
        do {
            _ = try BackupCodec.importBackup(data: Data(json.utf8), context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected \(category.rawValue)/\(code.rawValue)")
        } catch let failure as BackupFailure {
            #expect(failure.category == category)
            #expect(failure.code == code)
        }
    }
}

enum BackupTestJSON {
    static func defaultRestoreContext() -> RestoreValidationContext {
        RestoreValidationContext(
            restoreInstant: PortableInstant(iso8601: "2026-06-02T12:00:00Z")!,
            restoreLocalDate: CivilDate(iso8601: "2026-06-02")!
        )
    }

    static func minimalV3(extraRootJSON: String = "") -> Data {
        Data("""
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z"\(extraRootJSON),"data":{"media":[],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":3,"notifyMovieReleases":false,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"DARK","language":"ITALIAN","hideEpisodeSpoilers":true,"profileDisplayModes":{"watchedMovies":"GRID","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"GRID","favoritesMovies":"GRID","favoritesTvSeries":"LIST"}}}}
        """.utf8)
    }
}

extension StrictJSONAndNumericTests {
    @Test func wideSkippedObjectsRetainIndependentDecodedKeys() throws {
        for width in [256, 512, 1024, 2048, 4096] {
            let members = (0..<width).map { "\"key\($0)\":0" }.joined(separator: ",")
            let count = 65536 / width
            let array = Array(repeating: "{\(members)}", count: count).joined(separator: ",")
            try StrictJSONReader.withReader(data: Data("[\(array)]".utf8)) { reader in
                try reader.skipValue(path: "$.unknown")
                #expect(reader.totalValues == 1 + count + 65536)
            }
        }

        let prefix = (0..<4096).map { "\"key\($0)\":0" }.joined(separator: ",")
        for (last, expected) in [(#""k\u0065y0""#, BackupDiagnosticCode.duplicateObjectMember),
                                 (#""key4096""#, .tooManyUnknownKeys)] {
            do {
                try StrictJSONReader.withReader(data: Data("{\(prefix),\(last):0}".utf8)) {
                    try $0.skipValue(path: "$.unknown")
                }
                Issue.record("Expected a rejected final member")
            } catch let failure as BackupFailure {
                #expect(failure.code == expected)
                #expect(failure.path == "$.unknown")
            }
        }

        var polls = 0
        #expect(throws: CancellationError.self) {
            try StrictJSONReader.withReader(data: Data("{\(prefix)}".utf8)) { reader in
                try reader.skipValue(path: "$.unknown") {
                    polls += 1
                    if polls == 2 {
                        throw CancellationError()
                    }
                }
            }
        }
        #expect(polls == 2)
    }

    @Test func slicedMemorySourceRespectsIndicesAndRemainingLength() throws {
        let slice = Data([0, 49, 50]).dropFirst()
        #expect(slice.startIndex == 1)
        var source = MemoryBackupByteSource(slice)
        #expect(try source.readChunk(maxBytes: .min).isEmpty)
        #expect(try source.readChunk(maxBytes: 0).isEmpty)
        #expect(try source.readChunk(maxBytes: 1) == Data([49]))
        #expect(try source.readChunk(maxBytes: .max) == Data([50]))
        #expect(try source.readChunk(maxBytes: .max).isEmpty)
        var empty = MemoryBackupByteSource(slice.dropFirst(2))
        #expect(try empty.readChunk(maxBytes: 1).isEmpty)
    }

    @Test func slicedAndFileInputBoundaries() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        func check(_ input: Data, limit: Int, expected: BackupDiagnosticCode?) throws {
            try input.write(to: url)
            for file in [false, true] {
                var source = MemoryBackupByteSource((Data([0]) + input).dropFirst())
                do {
                    let bytes = try file
                        ? BackupInputReader.acquire(fileURL: url, maxBytes: limit, chunkSize: 1)
                        : BackupInputReader.acquire(from: &source, maxBytes: limit, chunkSize: 1)
                    #expect(bytes == input)
                    try StrictJSONReader.withReader(data: bytes) { try $0.skipValue(path: "$") }
                    #expect(expected == nil)
                } catch let failure as BackupFailure {
                    #expect(failure.code == expected)
                }
            }
        }
        try check(Data(), limit: 0, expected: .truncatedInput)
        try check(Data([49]), limit: .max, expected: nil)
        try check(Data([49]), limit: .min, expected: .byteLimitExceeded)
        try check(Data("[1".utf8), limit: 2, expected: .truncatedInput)
        try check(Data([0xF0, 0x9F, 0x98]), limit: 3, expected: .invalidUTF8Sequence)
        try check(Data("\"😀\"".utf8), limit: 6, expected: nil)
        try check(Data("\"😀\"".utf8), limit: 5, expected: .byteLimitExceeded)
        var polls = 0
        #expect(throws: CancellationError.self) {
            _ = try BackupInputReader.acquire(fileURL: url, chunkSize: 1) {
                polls += 1
                return polls == 2
            }
        }
    }

    @Test func actualByteCeilingOnSlicedAndFileSources() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data(repeating: 32, count: 52_428_802).dropFirst()
        let exact = bytes.dropLast()
        try exact.write(to: url)
        var source = MemoryBackupByteSource(exact)
        #expect(try BackupInputReader.acquire(from: &source).count == 52_428_800)
        #expect(try BackupInputReader.acquire(fileURL: url).count == 52_428_800)
        try bytes.write(to: url)
        for file in [false, true] {
            var oversized = MemoryBackupByteSource(bytes)
            do {
                _ = try file ? BackupInputReader.acquire(fileURL: url) : BackupInputReader.acquire(from: &oversized)
                Issue.record("Expected the sentinel byte to exceed the limit")
            } catch let failure as BackupFailure {
                #expect(failure.code == .byteLimitExceeded)
                #expect(failure.stage == .acquisition)
            }
        }
    }
}
