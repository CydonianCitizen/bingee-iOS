import Foundation

/// Materialized strict JSON value used by standalone parser tests and diagnostic tools.
/// Preserves raw numeric tokens verbatim and exact Unicode scalar sequences in strings and keys.
enum StrictJSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(ExactText)
    case string(ExactText)
    case array([StrictJSONValue])
    case object([Member])

    struct Member: Equatable, Sendable {
        let key: ExactText
        let value: StrictJSONValue
    }
}

/// Decoded member key bytes valid for the duration of an `onMember` callback.
struct DecodedJSONKey {
    private let bytes: UnsafeBufferPointer<UInt8>

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    /// Exact UTF-8 byte comparison against an ASCII string literal (scalar-exact, zero allocation).
    func equalsASCII(_ ascii: StaticString) -> Bool {
        let len = ascii.utf8CodeUnitCount
        guard bytes.count == len, let base = bytes.baseAddress else { return false }
        return ascii.withUTF8Buffer { expected in
            guard let expectedBase = expected.baseAddress else { return len == 0 }
            for i in 0..<len {
                if base[i] != expectedBase[i] { return false }
            }
            return true
        }
    }

    func makeExactText() -> ExactText {
        guard let base = bytes.baseAddress, bytes.count > 0 else { return ExactText("") }
        return ExactText(String(decoding: UnsafeBufferPointer(start: base, count: bytes.count), as: UTF8.self))
    }
}

/// Tracks duplicate member keys on a JSON object with zero heap allocation for known-only objects.
struct JSONObjectKeyTracker {
    private var seenKnownBits: UInt64 = 0
    private var seenUnknown: Set<ExactText>?

    mutating func markKnown(bit: Int, keyName: String, objectPath: String) throws {
        precondition(bit >= 0 && bit < 64)
        let mask: UInt64 = 1 << UInt64(bit)
        if (seenKnownBits & mask) != 0 {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .duplicateObjectMember,
                path: Self.childPath(objectPath, keyName),
                detail: "Duplicate JSON object member '\(keyName)'."
            )
        }
        seenKnownBits |= mask
    }

    mutating func markUnknown(key: ExactText, objectPath: String) throws {
        if seenUnknown == nil {
            seenUnknown = []
        }
        if seenUnknown!.contains(key) {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .duplicateObjectMember,
                path: objectPath,
                detail: "Duplicate JSON object member detected."
            )
        }
        guard seenUnknown!.count < BackupLimits.maxUnknownKeysPerObject else {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .tooManyUnknownKeys,
                path: objectPath,
                detail: "Object exceeds defensive limit of \(BackupLimits.maxUnknownKeysPerObject) unknown keys."
            )
        }
        seenUnknown!.insert(key)
    }

    private static func childPath(_ base: String, _ key: String) -> String {
        base == "$" ? "$.\(key)" : "\(base).\(key)"
    }
}

/// Strict, iterative, RFC 8259 JSON streaming reader over validated UTF-8 bytes.
/// Enforces duplicate-key detection at every nesting level (including ignored unknown fields),
/// exact Unicode scalar decoding, surrogate-pair validation, bounded nesting depth, and bounded
/// token/numeric complexity without recursion or intermediate `Double`/`Foundation` conversions.
struct StrictJSONReader {
    enum TokenKind {
        case object
        case array
        case string
        case number
        case bool
        case null
    }

    private let bytes: UnsafeBufferPointer<UInt8>
    private let maxNestingDepth: Int
    private let maxTotalValues: Int
    private let maxSkippedUnknownValues: Int
    private let maxNumericTokenBytes: Int

    private(set) var offset: Int = 0
    private var depth: Int = 0
    private(set) var totalValues: Int = 0
    private var skippedUnknownValues: Int = 0
    private var scratchKeyBytes: [UInt8] = []
    private var scratchStringBytes: [UInt8] = []

    private init(
        bytes: UnsafeBufferPointer<UInt8>,
        maxNestingDepth: Int,
        maxTotalValues: Int,
        maxSkippedUnknownValues: Int,
        maxNumericTokenBytes: Int
    ) {
        self.bytes = bytes
        self.maxNestingDepth = maxNestingDepth
        self.maxTotalValues = maxTotalValues
        self.maxSkippedUnknownValues = maxSkippedUnknownValues
        self.maxNumericTokenBytes = maxNumericTokenBytes
    }

    /// Runs `body` over UTF-8 bytes with strict RFC 3629 UTF-8 validation and trailing-data rejection.
    static func withReader<T>(
        data: Data,
        alreadyValidatedUTF8: Bool = false,
        maxNestingDepth: Int = BackupLimits.maxNestingDepth,
        maxTotalValues: Int = BackupLimits.maxTotalJSONValues,
        maxSkippedUnknownValues: Int = BackupLimits.maxSkippedUnknownValues,
        maxNumericTokenBytes: Int = BackupLimits.maxNumericTokenBytes,
        _ body: (inout StrictJSONReader) throws -> T
    ) throws -> T {
        try data.withUnsafeBytes { rawBuffer in
            let utf8 = rawBuffer.bindMemory(to: UInt8.self)
            if !alreadyValidatedUTF8 {
                try BackupInputReader.validateUTF8(utf8)
            }
            var reader = StrictJSONReader(
                bytes: utf8,
                maxNestingDepth: maxNestingDepth,
                maxTotalValues: maxTotalValues,
                maxSkippedUnknownValues: maxSkippedUnknownValues,
                maxNumericTokenBytes: maxNumericTokenBytes
            )
            let result = try body(&reader)
            try reader.expectEndOfDocument()
            return result
        }
    }

    /// Parses an entire JSON document into a `StrictJSONValue` tree iteratively (zero recursion).
    static func parseDocument(
        _ data: Data,
        alreadyValidatedUTF8: Bool = false,
        maxNestingDepth: Int = BackupLimits.maxNestingDepth,
        maxTotalValues: Int = BackupLimits.maxTotalJSONValues,
        maxNumericTokenBytes: Int = BackupLimits.maxNumericTokenBytes
    ) throws -> StrictJSONValue {
        try withReader(
            data: data,
            alreadyValidatedUTF8: alreadyValidatedUTF8,
            maxNestingDepth: maxNestingDepth,
            maxTotalValues: maxTotalValues,
            maxSkippedUnknownValues: maxTotalValues,
            maxNumericTokenBytes: maxNumericTokenBytes
        ) { reader in
            try reader.readValueIteratively(path: "$")
        }
    }

    // MARK: - Cursor & Whitespace

    mutating func seek(to savedOffset: Int, restoreTotalValues: Int? = nil) {
        offset = savedOffset
        if let restoreTotalValues {
            totalValues = restoreTotalValues
        }
    }

    @inline(__always)
    mutating func skipWhitespace() {
        let count = bytes.count
        guard let base = bytes.baseAddress else { return }
        while offset < count {
            switch base[offset] {
            case 0x20, 0x09, 0x0A, 0x0D:
                offset += 1
            default:
                return
            }
        }
    }

    mutating func expectEndOfDocument() throws {
        skipWhitespace()
        guard offset == bytes.count else {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .trailingData,
                path: "$",
                detail: "Unexpected trailing data after JSON document at byte offset \(offset)."
            )
        }
    }

    mutating func peekTokenKind(path: String) throws -> TokenKind {
        skipWhitespace()
        guard offset < bytes.count, let base = bytes.baseAddress else {
            throw truncatedError(path: path)
        }
        switch base[offset] {
        case 0x7B: return .object // '{'
        case 0x5B: return .array  // '['
        case 0x22: return .string // '"'
        case 0x74, 0x66: return .bool // 't', 'f'
        case 0x6E: return .null   // 'n'
        case 0x2D, 0x30...0x39: return .number // '-', '0'...'9'
        default:
            throw syntaxError(path: path, detail: "Unexpected token byte at offset \(offset).")
        }
    }

    // MARK: - Typed Scalar Readers

    mutating func consumeNullIfPresent(path: String) throws -> Bool {
        let kind = try peekTokenKind(path: path)
        guard kind == .null else { return false }
        try countValue(path: path)
        try consumeLiteralNull(path: path)
        return true
    }

    mutating func readBool(path: String) throws -> Bool {
        let kind = try peekTokenKind(path: path)
        switch kind {
        case .bool:
            try countValue(path: path)
            return try consumeLiteralBool(path: path)
        case .null:
            try countValue(path: path)
            try consumeLiteralNull(path: path)
            throw unexpectedNullError(path: path)
        default:
            try skipValue(path: path)
            throw wrongTypeError(path: path, expected: "boolean")
        }
    }

    mutating func readString(maxUTF16Units: Int?, path: String) throws -> ExactText {
        let kind = try peekTokenKind(path: path)
        switch kind {
        case .string:
            try countValue(path: path)
            return try consumeString(maxUTF16Units: maxUTF16Units, path: path)
        case .null:
            try countValue(path: path)
            try consumeLiteralNull(path: path)
            throw unexpectedNullError(path: path)
        default:
            try skipValue(path: path)
            throw wrongTypeError(path: path, expected: "string")
        }
    }

    mutating func readOptionalString(maxUTF16Units: Int?, path: String) throws -> ExactText? {
        if try consumeNullIfPresent(path: path) { return nil }
        return try readString(maxUTF16Units: maxUTF16Units, path: path)
    }

    mutating func readInt32(path: String) throws -> ExactJSONInteger.Result<Int32> {
        let range = try consumeRequiredNumberRange(path: path)
        let result = ExactJSONInteger.parseInt32(sliceBuffer(range))
        return try unwrapIntegerResult(result, path: path, bits: 32)
    }

    mutating func readOptionalInt32(path: String) throws -> ExactJSONInteger.Result<Int32>? {
        if try consumeNullIfPresent(path: path) { return nil }
        return try readInt32(path: path)
    }

    mutating func readInt64(path: String) throws -> ExactJSONInteger.Result<Int64> {
        let range = try consumeRequiredNumberRange(path: path)
        let result = ExactJSONInteger.parseInt64(sliceBuffer(range))
        return try unwrapIntegerResult(result, path: path, bits: 64)
    }

    mutating func readOptionalInt64(path: String) throws -> ExactJSONInteger.Result<Int64>? {
        if try consumeNullIfPresent(path: path) { return nil }
        return try readInt64(path: path)
    }

    // MARK: - Streaming Container Readers

    mutating func readObject(
        path: String,
        _ onMember: (inout StrictJSONReader, DecodedJSONKey, inout JSONObjectKeyTracker) throws -> Void
    ) throws {
        let kind = try peekTokenKind(path: path)
        switch kind {
        case .object:
            break
        case .null:
            try countValue(path: path)
            try consumeLiteralNull(path: path)
            throw unexpectedNullError(path: path)
        default:
            try skipValue(path: path)
            throw wrongTypeError(path: path, expected: "object")
        }

        try countValue(path: path)
        try enterContainer(path: path)
        defer { depth -= 1 }

        offset += 1 // consume '{'
        skipWhitespace()
        guard offset < bytes.count, let base = bytes.baseAddress else {
            throw truncatedError(path: path)
        }
        if base[offset] == 0x7D { // '}'
            offset += 1
            return
        }

        var tracker = JSONObjectKeyTracker()
        while true {
            skipWhitespace()
            guard offset < bytes.count else { throw truncatedError(path: path) }
            guard base[offset] == 0x22 else { // '"'
                throw syntaxError(path: path, detail: "Expected JSON object member name at offset \(offset).")
            }

            let keyRangeOrNil = try scanKeyIntoScratchIfEscaped(path: path)

            skipWhitespace()
            guard offset < bytes.count else { throw truncatedError(path: path) }
            guard base[offset] == 0x3A else { // ':'
                throw syntaxError(path: path, detail: "Expected ':' after object member name at offset \(offset).")
            }
            offset += 1

            if let rawRange = keyRangeOrNil {
                let decoded = DecodedJSONKey(sliceBuffer(rawRange))
                try onMember(&self, decoded, &tracker)
            } else {
                // Copy escaped key bytes out so nested calls can freely reuse scratchKeyBytes.
                let escapedKeyCopy = scratchKeyBytes
                try escapedKeyCopy.withUnsafeBufferPointer { keyBuf in
                    let decoded = DecodedJSONKey(keyBuf)
                    try onMember(&self, decoded, &tracker)
                }
            }

            skipWhitespace()
            guard offset < bytes.count else { throw truncatedError(path: path) }
            let delimiter = base[offset]
            if delimiter == 0x2C { // ','
                offset += 1
                continue
            } else if delimiter == 0x7D { // '}'
                offset += 1
                return
            } else {
                throw syntaxError(path: path, detail: "Expected ',' or '}' in JSON object at offset \(offset).")
            }
        }
    }

    mutating func readArray(
        maxItems: Int?,
        limitCode: BackupDiagnosticCode = .recordLimitExceeded,
        path: String,
        _ onElement: (inout StrictJSONReader, Int) throws -> Void
    ) throws {
        let kind = try peekTokenKind(path: path)
        switch kind {
        case .array:
            break
        case .null:
            try countValue(path: path)
            try consumeLiteralNull(path: path)
            throw unexpectedNullError(path: path)
        default:
            try skipValue(path: path)
            throw wrongTypeError(path: path, expected: "array")
        }

        try countValue(path: path)
        try enterContainer(path: path)
        defer { depth -= 1 }

        offset += 1 // consume '['
        skipWhitespace()
        guard offset < bytes.count, let base = bytes.baseAddress else {
            throw truncatedError(path: path)
        }
        if base[offset] == 0x5D { // ']'
            offset += 1
            return
        }

        var index = 0
        while true {
            if let maxItems, index >= maxItems {
                throw BackupFailure(
                    category: .tooLarge,
                    stage: .decode,
                    code: limitCode,
                    path: path,
                    detail: "Array exceeds maximum allowed item count of \(maxItems)."
                )
            }

            try onElement(&self, index)
            index += 1

            skipWhitespace()
            guard offset < bytes.count else { throw truncatedError(path: path) }
            let delimiter = base[offset]
            if delimiter == 0x2C { // ','
                offset += 1
                continue
            } else if delimiter == 0x5D { // ']'
                offset += 1
                return
            } else {
                throw syntaxError(path: path, detail: "Expected ',' or ']' in JSON array at offset \(offset).")
            }
        }
    }

    // MARK: - Iterative Unknown Value Skipper (Full Grammar + Duplicate-Key Validation)

    // A switch copies its payload. Keep one mutable set per open object so
    // inserting a key never copies the prefix still held by the stack.
    private final class SkippedObject {
        var seenKeys: Set<ExactText> = []
    }

    private enum SkipFrame {
        case array(expectingFirst: Bool)
        case object(SkippedObject)
    }

    mutating func skipValue(
        path: String,
        trackAsUnknown: Bool = true,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws {
        var stack: [SkipFrame] = []
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }

        func parseOneValueOrPush() throws {
            if totalValues.isMultiple(of: 256) {
                try checkCancellation()
            }
            let kind = try peekTokenKind(path: path)
            try countValue(path: path, isSkippedUnknown: trackAsUnknown)
            switch kind {
            case .null:
                try consumeLiteralNull(path: path)
            case .bool:
                _ = try consumeLiteralBool(path: path)
            case .number:
                _ = try scanStrictNumberRange(path: path)
            case .string:
                try validateAndSkipString(path: path)
            case .array:
                guard depth + stack.count + 1 <= maxNestingDepth else {
                    throw nestingDepthError(path: path)
                }
                offset += 1
                stack.append(.array(expectingFirst: true))
            case .object:
                guard depth + stack.count + 1 <= maxNestingDepth else {
                    throw nestingDepthError(path: path)
                }
                offset += 1
                stack.append(.object(SkippedObject()))
            }
        }

        try parseOneValueOrPush()

        while !stack.isEmpty {
            skipWhitespace()
            guard offset < bytes.count else { throw truncatedError(path: path) }
            let lastIdx = stack.count - 1
            switch stack[lastIdx] {
            case .array(let expectingFirst):
                if expectingFirst {
                    if base[offset] == 0x5D { // ']'
                        offset += 1
                        stack.removeLast()
                        continue
                    }
                    stack[lastIdx] = .array(expectingFirst: false)
                    try parseOneValueOrPush()
                } else {
                    let b = base[offset]
                    if b == 0x5D { // ']'
                        offset += 1
                        stack.removeLast()
                    } else if b == 0x2C { // ','
                        offset += 1
                        try parseOneValueOrPush()
                    } else {
                        throw syntaxError(path: path, detail: "Expected ',' or ']' in skipped array at offset \(offset).")
                    }
                }

            case .object(let object):
                if object.seenKeys.isEmpty {
                    if base[offset] == 0x7D { // '}'
                        offset += 1
                        stack.removeLast()
                        continue
                    }
                } else {
                    let b = base[offset]
                    if b == 0x7D { // '}'
                        offset += 1
                        stack.removeLast()
                        continue
                    } else if b == 0x2C { // ','
                        offset += 1
                        skipWhitespace()
                        guard offset < bytes.count else { throw truncatedError(path: path) }
                    } else {
                        throw syntaxError(path: path, detail: "Expected ',' or '}' in skipped object at offset \(offset).")
                    }
                }

                guard base[offset] == 0x22 else {
                    throw syntaxError(path: path, detail: "Expected member name in skipped object at offset \(offset).")
                }
                let key = try consumeString(
                    maxUTF16Units: BackupLimits.maxObjectKeyUTF16Units,
                    path: path,
                    isKey: true
                )
                if object.seenKeys.contains(key) {
                    throw BackupFailure(
                        category: .malformedJSON,
                        stage: .parse,
                        code: .duplicateObjectMember,
                        path: path,
                        detail: "Duplicate JSON object member inside nested object."
                    )
                }
                guard object.seenKeys.count < BackupLimits.maxUnknownKeysPerObject else {
                    throw BackupFailure(
                        category: .malformedJSON,
                        stage: .parse,
                        code: .tooManyUnknownKeys,
                        path: path,
                        detail: "Nested object exceeds defensive limit of \(BackupLimits.maxUnknownKeysPerObject) keys."
                    )
                }
                object.seenKeys.insert(key)

                skipWhitespace()
                guard offset < bytes.count else { throw truncatedError(path: path) }
                guard base[offset] == 0x3A else { // ':'
                    throw syntaxError(path: path, detail: "Expected ':' in skipped object at offset \(offset).")
                }
                offset += 1
                try parseOneValueOrPush()
            }
        }
    }

    // MARK: - Iterative StrictJSONValue Materializer (Standalone Strict Parser API)

    private enum ValueBuildFrame {
        case array([StrictJSONValue])
        case object(members: [StrictJSONValue.Member], seenKeys: Set<ExactText>, pendingKey: ExactText?)
    }

    private mutating func readValueIteratively(path: String) throws -> StrictJSONValue {
        var stack: [ValueBuildFrame] = []
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }

        func readLeafOrPush() throws -> StrictJSONValue? {
            let kind = try peekTokenKind(path: path)
            try countValue(path: path)
            switch kind {
            case .null:
                try consumeLiteralNull(path: path)
                return .null
            case .bool:
                return .bool(try consumeLiteralBool(path: path))
            case .number:
                let range = try scanStrictNumberRange(path: path)
                let slice = sliceBuffer(range)
                return .number(ExactText(String(decoding: slice, as: UTF8.self)))
            case .string:
                return .string(try consumeString(maxUTF16Units: nil, path: path))
            case .array:
                guard stack.count + 1 <= maxNestingDepth else { throw nestingDepthError(path: path) }
                offset += 1
                skipWhitespace()
                guard offset < bytes.count else { throw truncatedError(path: path) }
                if base[offset] == 0x5D {
                    offset += 1
                    return .array([])
                }
                stack.append(.array([]))
                return nil
            case .object:
                guard stack.count + 1 <= maxNestingDepth else { throw nestingDepthError(path: path) }
                offset += 1
                skipWhitespace()
                guard offset < bytes.count else { throw truncatedError(path: path) }
                if base[offset] == 0x7D {
                    offset += 1
                    return .object([])
                }
                stack.append(.object(members: [], seenKeys: [], pendingKey: nil))
                return nil
            }
        }

        var completedValue: StrictJSONValue? = try readLeafOrPush()

        while true {
            if let value = completedValue {
                if stack.isEmpty {
                    return value
                }
                let lastIdx = stack.count - 1
                switch stack[lastIdx] {
                case .array(var items):
                    items.append(value)
                    skipWhitespace()
                    guard offset < bytes.count else { throw truncatedError(path: path) }
                    let b = base[offset]
                    if b == 0x2C {
                        offset += 1
                        stack[lastIdx] = .array(items)
                        completedValue = try readLeafOrPush()
                    } else if b == 0x5D {
                        offset += 1
                        stack.removeLast()
                        completedValue = .array(items)
                    } else {
                        throw syntaxError(path: path, detail: "Expected ',' or ']' at offset \(offset).")
                    }

                case .object(var members, let seenKeys, let pendingKey):
                    guard let key = pendingKey else {
                        throw syntaxError(path: path, detail: "Internal object parser state error.")
                    }
                    members.append(.init(key: key, value: value))
                    skipWhitespace()
                    guard offset < bytes.count else { throw truncatedError(path: path) }
                    let b = base[offset]
                    if b == 0x2C {
                        offset += 1
                        stack[lastIdx] = .object(members: members, seenKeys: seenKeys, pendingKey: nil)
                        completedValue = nil
                    } else if b == 0x7D {
                        offset += 1
                        stack.removeLast()
                        completedValue = .object(members)
                    } else {
                        throw syntaxError(path: path, detail: "Expected ',' or '}' at offset \(offset).")
                    }
                }
            } else {
                // Need to read the next element (for array) or next key:value (for object).
                let lastIdx = stack.count - 1
                switch stack[lastIdx] {
                case .array:
                    completedValue = try readLeafOrPush()
                case .object(let members, var seenKeys, _):
                    skipWhitespace()
                    guard offset < bytes.count else { throw truncatedError(path: path) }
                    guard base[offset] == 0x22 else {
                        throw syntaxError(path: path, detail: "Expected member name at offset \(offset).")
                    }
                    let key = try consumeString(
                        maxUTF16Units: BackupLimits.maxObjectKeyUTF16Units,
                        path: path,
                        isKey: true
                    )
                    if !seenKeys.insert(key).inserted {
                        throw BackupFailure(
                            category: .malformedJSON,
                            stage: .parse,
                            code: .duplicateObjectMember,
                            path: path,
                            detail: "Duplicate JSON object member detected."
                        )
                    }
                    skipWhitespace()
                    guard offset < bytes.count else { throw truncatedError(path: path) }
                    guard base[offset] == 0x3A else {
                        throw syntaxError(path: path, detail: "Expected ':' after member name at offset \(offset).")
                    }
                    offset += 1
                    stack[lastIdx] = .object(members: members, seenKeys: seenKeys, pendingKey: key)
                    completedValue = try readLeafOrPush()
                }
            }
        }
    }

    // MARK: - Low-Level Primitive Scanners

    private mutating func enterContainer(path: String) throws {
        guard depth + 1 <= maxNestingDepth else {
            throw nestingDepthError(path: path)
        }
        depth += 1
    }

    private mutating func countValue(path: String, isSkippedUnknown: Bool = false) throws {
        if totalValues.isMultiple(of: 256) { try Task.checkCancellation() }
        totalValues += 1
        if totalValues > maxTotalValues {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .tokenComplexityExceeded,
                path: path,
                detail: "JSON document exceeds defensive limit of \(maxTotalValues) values."
            )
        }
        if isSkippedUnknown {
            skippedUnknownValues += 1
            if skippedUnknownValues > maxSkippedUnknownValues {
                throw BackupFailure(
                    category: .malformedJSON,
                    stage: .parse,
                    code: .tokenComplexityExceeded,
                    path: path,
                    detail: "Ignored unknown fields exceed defensive limit of \(maxSkippedUnknownValues) values."
                )
            }
        }
    }

    private mutating func consumeLiteralNull(path: String) throws {
        guard let base = bytes.baseAddress,
              offset + 4 <= bytes.count,
              base[offset] == 0x6E,     // 'n'
              base[offset + 1] == 0x75, // 'u'
              base[offset + 2] == 0x6C, // 'l'
              base[offset + 3] == 0x6C  // 'l'
        else {
            throw syntaxError(path: path, detail: "Invalid literal at offset \(offset).")
        }
        offset += 4
    }

    private mutating func consumeLiteralBool(path: String) throws -> Bool {
        guard let base = bytes.baseAddress, offset < bytes.count else {
            throw truncatedError(path: path)
        }
        if base[offset] == 0x74 { // 't'
            guard offset + 4 <= bytes.count,
                  base[offset + 1] == 0x72, // 'r'
                  base[offset + 2] == 0x75, // 'u'
                  base[offset + 3] == 0x65  // 'e'
            else {
                throw syntaxError(path: path, detail: "Invalid boolean literal at offset \(offset).")
            }
            offset += 4
            return true
        } else {
            guard offset + 5 <= bytes.count,
                  base[offset] == 0x66,     // 'f'
                  base[offset + 1] == 0x61, // 'a'
                  base[offset + 2] == 0x6C, // 'l'
                  base[offset + 3] == 0x73, // 's'
                  base[offset + 4] == 0x65  // 'e'
            else {
                throw syntaxError(path: path, detail: "Invalid boolean literal at offset \(offset).")
            }
            offset += 5
            return false
        }
    }

    private mutating func consumeRequiredNumberRange(path: String) throws -> Range<Int> {
        let kind = try peekTokenKind(path: path)
        switch kind {
        case .number:
            try countValue(path: path)
            return try scanStrictNumberRange(path: path)
        case .null:
            try countValue(path: path)
            try consumeLiteralNull(path: path)
            throw unexpectedNullError(path: path)
        default:
            try skipValue(path: path)
            throw wrongTypeError(path: path, expected: "integer")
        }
    }

    /// Scans a strict RFC 8259 number token and enforces `maxNumericTokenBytes`.
    private mutating func scanStrictNumberRange(path: String) throws -> Range<Int> {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count
        let start = offset

        if offset < count && base[offset] == 0x2D { // '-'
            offset += 1
        }
        guard offset < count else { throw truncatedError(path: path) }

        if base[offset] == 0x30 { // '0'
            offset += 1
            if offset < count && base[offset] >= 0x30 && base[offset] <= 0x39 {
                throw syntaxError(path: path, detail: "Leading zeros are forbidden in JSON numbers.")
            }
        } else if base[offset] >= 0x31 && base[offset] <= 0x39 {
            offset += 1
            while offset < count && base[offset] >= 0x30 && base[offset] <= 0x39 {
                offset += 1
                if offset - start > maxNumericTokenBytes {
                    throw numericTokenTooLongError(path: path)
                }
            }
        } else {
            throw syntaxError(path: path, detail: "Invalid JSON number syntax at offset \(offset).")
        }

        if offset < count && base[offset] == 0x2E { // '.'
            offset += 1
            let fracStart = offset
            while offset < count && base[offset] >= 0x30 && base[offset] <= 0x39 {
                offset += 1
                if offset - start > maxNumericTokenBytes {
                    throw numericTokenTooLongError(path: path)
                }
            }
            guard offset > fracStart else {
                throw syntaxError(path: path, detail: "Decimal point must be followed by digits.")
            }
        }

        if offset < count && (base[offset] == 0x65 || base[offset] == 0x45) { // 'e' | 'E'
            offset += 1
            if offset < count && (base[offset] == 0x2B || base[offset] == 0x2D) { // '+' | '-'
                offset += 1
            }
            let expStart = offset
            while offset < count && base[offset] >= 0x30 && base[offset] <= 0x39 {
                offset += 1
                if offset - start > maxNumericTokenBytes {
                    throw numericTokenTooLongError(path: path)
                }
            }
            guard offset > expStart else {
                throw syntaxError(path: path, detail: "Exponent must contain digits.")
            }
        }

        if offset - start > maxNumericTokenBytes {
            throw numericTokenTooLongError(path: path)
        }
        return start..<offset
    }

    /// Scans an object member key. Returns the raw unescaped slice range when unescaped,
    /// or `nil` when decoded into `scratchKeyBytes`.
    private mutating func scanKeyIntoScratchIfEscaped(path: String) throws -> Range<Int>? {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count
        precondition(base[offset] == 0x22)
        offset += 1
        let start = offset
        var utf16Units = 0
        var exceededLimit = false

        while offset < count {
            let b = base[offset]
            if b == 0x22 { // '"'
                let end = offset
                offset += 1
                if exceededLimit {
                    throw BackupFailure(
                        category: .malformedJSON,
                        stage: .parse,
                        code: .objectKeyTooLong,
                        path: path,
                        detail: "JSON object key exceeds defensive limit of \(BackupLimits.maxObjectKeyUTF16Units) UTF-16 code units."
                    )
                }
                return start..<end
            } else if b == 0x5C { // '\\'
                // Fall back to escaped decoding into scratchKeyBytes without overlapping access on self.
                var buffer: [UInt8] = []
                swap(&buffer, &scratchKeyBytes)
                defer { swap(&buffer, &scratchKeyBytes) }
                buffer.removeAll(keepingCapacity: true)
                if !exceededLimit && offset > start {
                    buffer.append(contentsOf: UnsafeBufferPointer(start: base + start, count: offset - start))
                }
                try decodeEscapedStringRemainder(
                    into: &buffer,
                    utf16Units: &utf16Units,
                    exceededLimit: &exceededLimit,
                    maxUTF16Units: BackupLimits.maxObjectKeyUTF16Units,
                    path: path
                )
                if exceededLimit {
                    throw BackupFailure(
                        category: .malformedJSON,
                        stage: .parse,
                        code: .objectKeyTooLong,
                        path: path,
                        detail: "JSON object key exceeds defensive limit of \(BackupLimits.maxObjectKeyUTF16Units) UTF-16 code units."
                    )
                }
                return nil
            } else if b < 0x20 {
                throw unescapedControlError(path: path)
            } else {
                utf16Units += utf16IncrementForUTF8Byte(b)
                if utf16Units > BackupLimits.maxObjectKeyUTF16Units {
                    exceededLimit = true
                }
                offset += 1
            }
        }
        throw truncatedError(path: path)
    }

    private mutating func consumeString(
        maxUTF16Units: Int?,
        path: String,
        isKey: Bool = false
    ) throws -> ExactText {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count
        precondition(base[offset] == 0x22)
        offset += 1
        let start = offset
        var utf16Units = 0
        var exceededLimit = false

        while offset < count {
            let b = base[offset]
            if b == 0x22 { // '"'
                let end = offset
                offset += 1
                if exceededLimit, let limit = maxUTF16Units {
                    throw stringTooLongError(path: path, limit: limit, isKey: isKey)
                }
                if end == start { return ExactText("") }
                return ExactText(String(decoding: UnsafeBufferPointer(start: base + start, count: end - start), as: UTF8.self))
            } else if b == 0x5C { // '\\'
                var buffer: [UInt8] = []
                swap(&buffer, &scratchStringBytes)
                defer { swap(&buffer, &scratchStringBytes) }
                buffer.removeAll(keepingCapacity: true)
                if !exceededLimit && offset > start {
                    buffer.append(contentsOf: UnsafeBufferPointer(start: base + start, count: offset - start))
                }
                try decodeEscapedStringRemainder(
                    into: &buffer,
                    utf16Units: &utf16Units,
                    exceededLimit: &exceededLimit,
                    maxUTF16Units: maxUTF16Units,
                    path: path
                )
                if exceededLimit, let limit = maxUTF16Units {
                    throw stringTooLongError(path: path, limit: limit, isKey: isKey)
                }
                return ExactText(String(decoding: buffer, as: UTF8.self))
            } else if b < 0x20 {
                throw unescapedControlError(path: path)
            } else {
                utf16Units += utf16IncrementForUTF8Byte(b)
                if let limit = maxUTF16Units, utf16Units > limit {
                    exceededLimit = true
                }
                offset += 1
            }
        }
        throw truncatedError(path: path)
    }

    /// Validates a skipped JSON string (including escapes and surrogate pairs) with zero String allocation.
    private mutating func validateAndSkipString(path: String) throws {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count
        precondition(base[offset] == 0x22)
        offset += 1

        while offset < count {
            let b = base[offset]
            if b == 0x22 {
                offset += 1
                return
            } else if b == 0x5C {
                _ = try decodeEscapeScalar(path: path)
            } else if b < 0x20 {
                throw unescapedControlError(path: path)
            } else {
                offset += 1
            }
        }
        throw truncatedError(path: path)
    }

    private mutating func decodeEscapedStringRemainder(
        into output: inout [UInt8],
        utf16Units: inout Int,
        exceededLimit: inout Bool,
        maxUTF16Units: Int?,
        path: String
    ) throws {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count

        while offset < count {
            let b = base[offset]
            if b == 0x22 { // '"'
                offset += 1
                return
            } else if b == 0x5C { // '\\'
                let scalar = try decodeEscapeScalar(path: path)
                let delta = scalar.value > 0xFFFF ? 2 : 1
                utf16Units += delta
                if let limit = maxUTF16Units, utf16Units > limit {
                    exceededLimit = true
                }
                if !exceededLimit {
                    appendUTF8(scalar, to: &output)
                }
            } else if b < 0x20 {
                throw unescapedControlError(path: path)
            } else {
                utf16Units += utf16IncrementForUTF8Byte(b)
                if let limit = maxUTF16Units, utf16Units > limit {
                    exceededLimit = true
                }
                if !exceededLimit {
                    output.append(b)
                }
                offset += 1
            }
        }
        throw truncatedError(path: path)
    }

    /// Decodes a single JSON escape sequence starting at `\` (`base[offset] == 0x5C`),
    /// enforcing strict surrogate-pair rules.
    private mutating func decodeEscapeScalar(path: String) throws -> Unicode.Scalar {
        guard let base = bytes.baseAddress else { throw truncatedError(path: path) }
        let count = bytes.count
        offset += 1 // consume '\\'
        guard offset < count else { throw truncatedError(path: path) }

        let esc = base[offset]
        offset += 1
        switch esc {
        case 0x22: return Unicode.Scalar(0x22)! // \"
        case 0x5C: return Unicode.Scalar(0x5C)! // \\
        case 0x2F: return Unicode.Scalar(0x2F)! // \/
        case 0x62: return Unicode.Scalar(0x08)! // \b
        case 0x66: return Unicode.Scalar(0x0C)! // \f
        case 0x6E: return Unicode.Scalar(0x0A)! // \n
        case 0x72: return Unicode.Scalar(0x0D)! // \r
        case 0x74: return Unicode.Scalar(0x09)! // \t
        case 0x75: // \uXXXX
            let u1 = try readFourHexDigits(path: path)
            if u1 >= 0xD800 && u1 <= 0xDBFF {
                // High surrogate MUST be immediately followed by \uYYYY low surrogate.
                guard offset + 2 <= count,
                      base[offset] == 0x5C,
                      base[offset + 1] == 0x75
                else {
                    throw unpairedSurrogateError(path: path)
                }
                offset += 2
                let u2 = try readFourHexDigits(path: path)
                guard u2 >= 0xDC00 && u2 <= 0xDFFF else {
                    throw unpairedSurrogateError(path: path)
                }
                let combined = 0x10000 + ((UInt32(u1) - 0xD800) << 10) + (UInt32(u2) - 0xDC00)
                guard let scalar = Unicode.Scalar(combined) else {
                    throw unpairedSurrogateError(path: path)
                }
                return scalar
            } else if u1 >= 0xDC00 && u1 <= 0xDFFF {
                // Lone low surrogate is strictly forbidden.
                throw unpairedSurrogateError(path: path)
            } else {
                guard let scalar = Unicode.Scalar(u1) else {
                    throw unpairedSurrogateError(path: path)
                }
                return scalar
            }
        default:
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .invalidStringEscape,
                path: path,
                detail: "Invalid JSON string escape sequence."
            )
        }
    }

    private mutating func readFourHexDigits(path: String) throws -> UInt16 {
        guard let base = bytes.baseAddress, offset + 4 <= bytes.count else {
            throw BackupFailure(
                category: .malformedJSON,
                stage: .parse,
                code: .invalidStringEscape,
                path: path,
                detail: "Truncated \\uXXXX escape sequence."
            )
        }
        var value: UInt16 = 0
        for i in 0..<4 {
            let b = base[offset + i]
            let digit: UInt16
            if b >= 0x30 && b <= 0x39 {
                digit = UInt16(b - 0x30)
            } else if b >= 0x41 && b <= 0x46 {
                digit = UInt16(b - 0x41 + 10)
            } else if b >= 0x61 && b <= 0x66 {
                digit = UInt16(b - 0x61 + 10)
            } else {
                throw BackupFailure(
                    category: .malformedJSON,
                    stage: .parse,
                    code: .invalidStringEscape,
                    path: path,
                    detail: "Non-hex digit in \\uXXXX escape sequence."
                )
            }
            value = (value << 4) | digit
        }
        offset += 4
        return value
    }

    @inline(__always)
    private func utf16IncrementForUTF8Byte(_ b: UInt8) -> Int {
        if b < 0x80 { return 1 }
        if b >= 0xF0 { return 2 }
        if b >= 0xC0 { return 1 }
        return 0 // continuation byte 0x80...0xBF
    }

    @inline(__always)
    private func appendUTF8(_ scalar: Unicode.Scalar, to output: inout [UInt8]) {
        let v = scalar.value
        if v < 0x80 {
            output.append(UInt8(v))
        } else if v < 0x800 {
            output.append(UInt8(0xC0 | (v >> 6)))
            output.append(UInt8(0x80 | (v & 0x3F)))
        } else if v < 0x10000 {
            output.append(UInt8(0xE0 | (v >> 12)))
            output.append(UInt8(0x80 | ((v >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (v & 0x3F)))
        } else {
            output.append(UInt8(0xF0 | (v >> 18)))
            output.append(UInt8(0x80 | ((v >> 12) & 0x3F)))
            output.append(UInt8(0x80 | ((v >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (v & 0x3F)))
        }
    }

    @inline(__always)
    private func sliceBuffer(_ range: Range<Int>) -> UnsafeBufferPointer<UInt8> {
        guard let base = bytes.baseAddress, !range.isEmpty else {
            return UnsafeBufferPointer(start: nil, count: 0)
        }
        return UnsafeBufferPointer(start: base + range.lowerBound, count: range.count)
    }

    // MARK: - Error Helpers

    private func unwrapIntegerResult<V: SignedInteger>(
        _ result: Swift.Result<ExactJSONInteger.Result<V>, ExactJSONInteger.ConversionError>,
        path: String,
        bits: Int
    ) throws -> ExactJSONInteger.Result<V> {
        switch result {
        case .success(let value):
            return value
        case .failure(.nonIntegral):
            throw BackupFailure(
                category: .invalidStructure,
                stage: .decode,
                code: .nonIntegralNumber,
                path: path,
                detail: "Expected an exact integer value, got a fractional number."
            )
        case .failure(.overflow):
            throw BackupFailure(
                category: .invalidStructure,
                stage: .decode,
                code: .integerOverflow,
                path: path,
                detail: "Integer value overflows signed \(bits)-bit integer bounds."
            )
        case .failure(.excessiveExponent):
            throw BackupFailure(
                category: .invalidStructure,
                stage: .decode,
                code: .excessiveExponent,
                path: path,
                detail: "Numeric exponent exceeds exact conversion limits."
            )
        case .failure(.invalidSyntax):
            throw syntaxError(path: path, detail: "Invalid JSON number syntax.")
        }
    }

    private func truncatedError(path: String) -> BackupFailure {
        BackupFailure(
            category: .malformedJSON,
            stage: .parse,
            code: .truncatedInput,
            path: path,
            detail: "Unexpected end of JSON input."
        )
    }

    private func syntaxError(path: String, detail: String) -> BackupFailure {
        BackupFailure(category: .malformedJSON, stage: .parse, code: .jsonSyntaxError, path: path, detail: detail)
    }

    private func nestingDepthError(path: String) -> BackupFailure {
        BackupFailure(
            category: .malformedJSON,
            stage: .parse,
            code: .nestingDepthExceeded,
            path: path,
            detail: "JSON nesting depth exceeds defensive limit of \(maxNestingDepth)."
        )
    }

    private func numericTokenTooLongError(path: String) -> BackupFailure {
        BackupFailure(
            category: .malformedJSON,
            stage: .parse,
            code: .numericTokenTooLong,
            path: path,
            detail: "JSON number token exceeds defensive limit of \(maxNumericTokenBytes) bytes."
        )
    }

    private func unescapedControlError(path: String) -> BackupFailure {
        BackupFailure(
            category: .malformedJSON,
            stage: .parse,
            code: .unescapedControlCharacter,
            path: path,
            detail: "Unescaped control character in JSON string."
        )
    }

    private func unpairedSurrogateError(path: String) -> BackupFailure {
        BackupFailure(
            category: .malformedJSON,
            stage: .parse,
            code: .unpairedSurrogate,
            path: path,
            detail: "Unpaired Unicode surrogate escape in JSON string."
        )
    }

    private func unexpectedNullError(path: String) -> BackupFailure {
        BackupFailure(
            category: .invalidStructure,
            stage: .decode,
            code: .unexpectedNull,
            path: path,
            detail: "Explicit null is not permitted for this field."
        )
    }

    private func wrongTypeError(path: String, expected: String) -> BackupFailure {
        BackupFailure(
            category: .invalidStructure,
            stage: .decode,
            code: .wrongValueType,
            path: path,
            detail: "Expected \(expected) value."
        )
    }

    private func stringTooLongError(path: String, limit: Int, isKey: Bool) -> BackupFailure {
        BackupFailure(
            category: isKey ? .malformedJSON : .invalidStructure,
            stage: isKey ? .parse : .decode,
            code: isKey ? .objectKeyTooLong : .stringTooLong,
            path: path,
            detail: "String exceeds maximum length of \(limit) UTF-16 code units."
        )
    }
}
