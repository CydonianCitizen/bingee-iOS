import Foundation

// MARK: - Symmetric Operational Limits (docs/backup-format-v4.md §7)

enum BackupV4Limits {
    static let maxTMDBID: Int64 = 9_007_199_254_740_991 // 2^53 - 1
    static let maxTitles = 250_000
    static let maxAliases = 250_000
    static let maxWatchedEpisodes = 5_000_000
    static let maxBackupBytes = 536_870_912 // 512 MiB
    static let maxTitleLength = 8_192
    static let maxObjectProperties = 256
    static let maxKeyLength = 256
    static let maxUnknownDepth = 16
    static let maxUnknownNodes = 1_024
    static let maxYear: Int = 9_999
    static let maxInt32: Int64 = Int64(Int32.max)
}

// MARK: - Typed Errors

enum BackupV4Error: Error, Equatable, Sendable {
    case invalidUTF8
    case sizeLimitExceeded(actual: Int, limit: Int)
    case malformedJSON(String)
    case duplicateProperty(String)
    case unsupportedVersion(Int64)
    case invalidFormatID(String)
    case invalidStructure(String)
    case invalidTimestamp(String)
    case invalidCivilDate(String)
    case duplicateIdentity(String)
    case conflictingReference(String)
    case limitExceeded(String)
}

// MARK: - Portable v4 Domain Models

struct BackupV4Rating: Equatable, Sendable {
    var value: Int
    var ratedAt: PortableInstant
    var updatedAt: PortableInstant

    init(value: Int, ratedAt: PortableInstant, updatedAt: PortableInstant? = nil) {
        self.value = value
        self.ratedAt = ratedAt
        self.updatedAt = updatedAt ?? ratedAt
    }
}

struct BackupV4WatchedEpisode: Equatable, Sendable {
    var tmdbId: Int64
    var season: Int32
    var episode: Int32
    var watchedAt: PortableInstant
}

struct BackupV4Movie: Equatable, Sendable {
    var tmdbId: Int64
    var title: String
    var tmdbAliases: [Int64] = []
    var year: Int? = nil
    var addedAt: PortableInstant? = nil
    var favorite: Bool = false
    var favoriteAddedAt: PortableInstant? = nil
    var watchedAt: PortableInstant? = nil
    var watchedDate: CivilDate? = nil
    var rating: BackupV4Rating? = nil
}

struct BackupV4Series: Equatable, Sendable {
    var tmdbId: Int64
    var title: String
    var tmdbAliases: [Int64] = []
    var year: Int? = nil
    var addedAt: PortableInstant? = nil
    var favorite: Bool = false
    var favoriteAddedAt: PortableInstant? = nil
    var completedAt: PortableInstant? = nil
    var watchedDate: CivilDate? = nil
    var abandoned: Bool = false
    var rating: BackupV4Rating? = nil
    var watchedEpisodes: [BackupV4WatchedEpisode] = []
}

struct BackupV4Document: Equatable, Sendable {
    static let formatId = "bingee-backup"
    static let schemaVersion: Int64 = 4

    var exportedAt: PortableInstant
    var movies: [BackupV4Movie]
    var series: [BackupV4Series]
}

// MARK: - RFC 3339 UTC Instant & ISO Civil Date Helpers (Clock-Independent)

enum BackupV4DateCodec {
    /// Strict RFC 3339 UTC `YYYY-MM-DDTHH:MM:SS[.f{1,9}]Z`, year `0001..9999`.
    static func parseUTCInstant(_ raw: String) throws -> PortableInstant {
        let bytes = Array(raw.utf8)
        guard bytes.count >= 20, bytes.count <= 64, bytes.last == UInt8(ascii: "Z") else {
            throw BackupV4Error.invalidTimestamp(raw)
        }
        guard bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              bytes[10] == UInt8(ascii: "T"),
              bytes[13] == UInt8(ascii: ":"),
              bytes[16] == UInt8(ascii: ":") else {
            throw BackupV4Error.invalidTimestamp(raw)
        }
        let year = try parseFixedDigits(bytes, start: 0, count: 4, raw: raw)
        let month = try parseFixedDigits(bytes, start: 5, count: 2, raw: raw)
        let day = try parseFixedDigits(bytes, start: 8, count: 2, raw: raw)
        let hour = try parseFixedDigits(bytes, start: 11, count: 2, raw: raw)
        let minute = try parseFixedDigits(bytes, start: 14, count: 2, raw: raw)
        let second = try parseFixedDigits(bytes, start: 17, count: 2, raw: raw)

        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...daysInMonth(year: year, month: month)).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second) else {
            throw BackupV4Error.invalidTimestamp(raw)
        }

        var nanos: Int32 = 0
        if bytes.count > 20 {
            guard bytes[19] == UInt8(ascii: ".") else {
                throw BackupV4Error.invalidTimestamp(raw)
            }
            let fracStart = 20
            let fracEnd = bytes.count - 1
            let fracLen = fracEnd - fracStart
            guard (1...9).contains(fracLen) else {
                throw BackupV4Error.invalidTimestamp(raw)
            }
            var value: Int32 = 0
            for i in fracStart..<fracEnd {
                let b = bytes[i]
                guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else {
                    throw BackupV4Error.invalidTimestamp(raw)
                }
                value = value * 10 + Int32(b - UInt8(ascii: "0"))
            }
            var scale: Int32 = 1
            for _ in 0..<(9 - fracLen) { scale *= 10 }
            nanos = value * scale
        } else if bytes[19] != UInt8(ascii: "Z") {
            throw BackupV4Error.invalidTimestamp(raw)
        }

        let epochDay = daysFromCivil(year: Int64(year), month: Int64(month), day: Int64(day))
        let epochSeconds = epochDay * 86_400 + Int64(hour) * 3_600 + Int64(minute) * 60 + Int64(second)
        guard let instant = PortableInstant(epochSeconds: epochSeconds, nanoseconds: nanos) else {
            throw BackupV4Error.invalidTimestamp(raw)
        }
        return instant
    }

    /// Formats `PortableInstant` canonically as `YYYY-MM-DDTHH:MM:SS[.f{3,6,9}]Z` (like `java.time.Instant.toString()`).
    static func formatUTCInstant(_ instant: PortableInstant) -> String {
        let daySeconds = floorDiv(instant.epochSeconds, 86_400)
        var secOfDay = instant.epochSeconds - daySeconds * 86_400
        let hour = secOfDay / 3_600
        secOfDay %= 3_600
        let minute = secOfDay / 60
        let second = secOfDay % 60
        let (y, m, d) = civilFromDays(daySeconds)

        var out = String(format: "%04lld-%02lld-%02lldT%02lld:%02lld:%02lld", y, m, d, hour, minute, second)
        let ns = instant.nanoseconds
        if ns != 0 {
            if ns % 1_000_000 == 0 {
                out += String(format: ".%03d", ns / 1_000_000)
            } else if ns % 1_000 == 0 {
                out += String(format: ".%06d", ns / 1_000)
            } else {
                out += String(format: ".%09d", ns)
            }
        }
        out.append("Z")
        return out
    }

    /// Strict ISO `YYYY-MM-DD` (years `0001..9999`), completely independent of device clock or timezone.
    static func parseCivilDate(_ raw: String) throws -> CivilDate {
        let bytes = Array(raw.utf8)
        guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-") else {
            throw BackupV4Error.invalidCivilDate(raw)
        }
        let year = try parseFixedDigits(bytes, start: 0, count: 4, raw: raw, isDate: true)
        let month = try parseFixedDigits(bytes, start: 5, count: 2, raw: raw, isDate: true)
        let day = try parseFixedDigits(bytes, start: 8, count: 2, raw: raw, isDate: true)
        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...daysInMonth(year: year, month: month)).contains(day) else {
            throw BackupV4Error.invalidCivilDate(raw)
        }
        let epochDay = daysFromCivil(year: Int64(year), month: Int64(month), day: Int64(day))
        guard let date = CivilDate(epochDay: epochDay) else {
            throw BackupV4Error.invalidCivilDate(raw)
        }
        return date
    }

    static func formatCivilDate(_ date: CivilDate) -> String {
        let (y, m, d) = civilFromDays(date.epochDay)
        return String(format: "%04lld-%02lld-%02lld", y, m, d)
    }

    private static func parseFixedDigits(_ bytes: [UInt8], start: Int, count: Int, raw: String, isDate: Bool = false) throws -> Int {
        var value = 0
        for i in start..<(start + count) {
            let b = bytes[i]
            guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else {
                throw isDate ? BackupV4Error.invalidCivilDate(raw) : BackupV4Error.invalidTimestamp(raw)
            }
            value = value * 10 + Int(b - UInt8(ascii: "0"))
        }
        return value
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }

    // Howard Hinnant's proleptic Gregorian calendar algorithms.
    private static func daysFromCivil(year: Int64, month: Int64, day: Int64) -> Int64 {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civilFromDays(_ z: Int64) -> (Int64, Int64, Int64) {
        let adj = z + 719_468
        let era = (adj >= 0 ? adj : adj - 146_096) / 146_097
        let doe = adj - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        var y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        if m <= 2 { y += 1 }
        return (y, m, d)
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && (r < 0) != (b < 0)) ? q - 1 : q
    }
}

// MARK: - Canonical Streaming JSON v4 Encoder (Uncompressed UTF-8)

enum BackupV4Encoder {
    /// Streams canonical compact UTF-8 JSON directly to `write` without buffering the whole payload.
    static func encode(_ document: BackupV4Document, write: (Data) throws -> Void) throws {
        let totalTitles = document.movies.count + document.series.count
        guard totalTitles <= BackupV4Limits.maxTitles else {
            throw BackupV4Error.limitExceeded("titles > \(BackupV4Limits.maxTitles)")
        }

        var totalBytes = 0
        var buffer = [UInt8]()
        buffer.reserveCapacity(65_536)

        func flush() throws {
            guard !buffer.isEmpty else { return }
            totalBytes += buffer.count
            guard totalBytes <= BackupV4Limits.maxBackupBytes else {
                throw BackupV4Error.sizeLimitExceeded(actual: totalBytes, limit: BackupV4Limits.maxBackupBytes)
            }
            try write(Data(buffer))
            buffer.removeAll(keepingCapacity: true)
        }

        func emit(_ s: String) throws {
            buffer.append(contentsOf: s.utf8)
            if buffer.count >= 65_536 {
                try flush()
            }
        }

        func emitByte(_ b: UInt8) throws {
            buffer.append(b)
            if buffer.count >= 65_536 {
                try flush()
            }
        }

        func emitJSONString(_ s: String) throws {
            try emitByte(UInt8(ascii: "\""))
            for scalar in s.unicodeScalars {
                switch scalar.value {
                case 0x22: try emit("\\\"")
                case 0x5C: try emit("\\\\")
                case 0x08: try emit("\\b")
                case 0x0C: try emit("\\f")
                case 0x0A: try emit("\\n")
                case 0x0D: try emit("\\r")
                case 0x09: try emit("\\t")
                case 0x00...0x1F:
                    try emit(String(format: "\\u%04x", scalar.value))
                default:
                    for b in String(scalar).utf8 { try emitByte(b) }
                }
            }
            try emitByte(UInt8(ascii: "\""))
        }

        var movieIDs = Set<Int64>()
        var seriesIDs = Set<Int64>()
        var episodeIDs = Set<Int64>()
        var totalAliases = 0
        var totalEpisodes = 0

        try emit("{\"formatId\":")
        try emitJSONString(BackupV4Document.formatId)
        try emit(",\"schemaVersion\":4,\"exportedAt\":")
        try emitJSONString(BackupV4DateCodec.formatUTCInstant(document.exportedAt))
        try emit(",\"movies\":[")

        for (index, movie) in document.movies.enumerated() {
            try validateMovieForEncode(movie, movieIDs: &movieIDs, totalAliases: &totalAliases)
            if index > 0 { try emitByte(UInt8(ascii: ",")) }
            try emit("{\"tmdbId\":\(movie.tmdbId),\"title\":")
            try emitJSONString(movie.title)
            if !movie.tmdbAliases.isEmpty {
                try emit(",\"tmdbAliases\":[")
                for (ai, alias) in movie.tmdbAliases.enumerated() {
                    if ai > 0 { try emitByte(UInt8(ascii: ",")) }
                    try emit("\(alias)")
                }
                try emitByte(UInt8(ascii: "]"))
            }
            if let year = movie.year { try emit(",\"year\":\(year)") }
            if let addedAt = movie.addedAt {
                try emit(",\"addedAt\":")
                try emitJSONString(BackupV4DateCodec.formatUTCInstant(addedAt))
            }
            if movie.favorite {
                try emit(",\"favorite\":true")
                if let favAt = movie.favoriteAddedAt {
                    try emit(",\"favoriteAddedAt\":")
                    try emitJSONString(BackupV4DateCodec.formatUTCInstant(favAt))
                }
            }
            if let watchedAt = movie.watchedAt {
                try emit(",\"watchedAt\":")
                try emitJSONString(BackupV4DateCodec.formatUTCInstant(watchedAt))
                if let watchedDate = movie.watchedDate {
                    try emit(",\"watchedDate\":")
                    try emitJSONString(BackupV4DateCodec.formatCivilDate(watchedDate))
                }
            }
            if let rating = movie.rating {
                try emitRating(rating, emit: emit, emitJSONString: emitJSONString)
            }
            try emitByte(UInt8(ascii: "}"))
        }

        try emit("],\"series\":[")

        for (index, show) in document.series.enumerated() {
            try validateSeriesForEncode(
                show,
                seriesIDs: &seriesIDs,
                episodeIDs: &episodeIDs,
                totalAliases: &totalAliases,
                totalEpisodes: &totalEpisodes
            )
            if index > 0 { try emitByte(UInt8(ascii: ",")) }
            try emit("{\"tmdbId\":\(show.tmdbId),\"title\":")
            try emitJSONString(show.title)
            if !show.tmdbAliases.isEmpty {
                try emit(",\"tmdbAliases\":[")
                for (ai, alias) in show.tmdbAliases.enumerated() {
                    if ai > 0 { try emitByte(UInt8(ascii: ",")) }
                    try emit("\(alias)")
                }
                try emitByte(UInt8(ascii: "]"))
            }
            if let year = show.year { try emit(",\"year\":\(year)") }
            if let addedAt = show.addedAt {
                try emit(",\"addedAt\":")
                try emitJSONString(BackupV4DateCodec.formatUTCInstant(addedAt))
            }
            if show.favorite {
                try emit(",\"favorite\":true")
                if let favAt = show.favoriteAddedAt {
                    try emit(",\"favoriteAddedAt\":")
                    try emitJSONString(BackupV4DateCodec.formatUTCInstant(favAt))
                }
            }
            if let completedAt = show.completedAt {
                try emit(",\"completedAt\":")
                try emitJSONString(BackupV4DateCodec.formatUTCInstant(completedAt))
                if let watchedDate = show.watchedDate {
                    try emit(",\"watchedDate\":")
                    try emitJSONString(BackupV4DateCodec.formatCivilDate(watchedDate))
                }
            }
            if show.abandoned {
                try emit(",\"abandoned\":true")
            }
            if let rating = show.rating {
                try emitRating(rating, emit: emit, emitJSONString: emitJSONString)
            }
            if !show.watchedEpisodes.isEmpty {
                try emit(",\"watchedEpisodes\":[")
                for (ei, ep) in show.watchedEpisodes.enumerated() {
                    if ei > 0 { try emitByte(UInt8(ascii: ",")) }
                    try emit("{\"tmdbId\":\(ep.tmdbId),\"season\":\(ep.season),\"episode\":\(ep.episode),\"watchedAt\":")
                    try emitJSONString(BackupV4DateCodec.formatUTCInstant(ep.watchedAt))
                    try emitByte(UInt8(ascii: "}"))
                }
                try emitByte(UInt8(ascii: "]"))
            }
            try emitByte(UInt8(ascii: "}"))
        }

        try emit("]}")
        try flush()
    }

    static func encodeToData(_ document: BackupV4Document) throws -> Data {
        var result = Data()
        try encode(document) { chunk in
            result.append(chunk)
        }
        return result
    }

    private static func emitRating(
        _ rating: BackupV4Rating,
        emit: (String) throws -> Void,
        emitJSONString: (String) throws -> Void
    ) throws {
        try emit(",\"rating\":{\"value\":\(rating.value),\"ratedAt\":")
        try emitJSONString(BackupV4DateCodec.formatUTCInstant(rating.ratedAt))
        if rating.updatedAt != rating.ratedAt {
            try emit(",\"updatedAt\":")
            try emitJSONString(BackupV4DateCodec.formatUTCInstant(rating.updatedAt))
        }
        try emit("}")
    }

    private static func validateMovieForEncode(
        _ movie: BackupV4Movie,
        movieIDs: inout Set<Int64>,
        totalAliases: inout Int
    ) throws {
        guard movie.tmdbId >= 1, movie.tmdbId <= BackupV4Limits.maxTMDBID else {
            throw BackupV4Error.invalidStructure("movie tmdbId out of range")
        }
        guard ExactText(movie.title).isPortableLabel else {
            throw BackupV4Error.invalidStructure("movie title invalid")
        }
        guard movieIDs.insert(movie.tmdbId).inserted else {
            throw BackupV4Error.duplicateIdentity("duplicate movie tmdbId \(movie.tmdbId)")
        }
        for alias in movie.tmdbAliases {
            guard alias >= 1, alias <= BackupV4Limits.maxTMDBID else {
                throw BackupV4Error.invalidStructure("movie alias out of range")
            }
            totalAliases += 1
            guard totalAliases <= BackupV4Limits.maxAliases else {
                throw BackupV4Error.limitExceeded("aliases > \(BackupV4Limits.maxAliases)")
            }
            guard movieIDs.insert(alias).inserted else {
                throw BackupV4Error.duplicateIdentity("conflicting movie alias \(alias)")
            }
        }
        if let year = movie.year, !(1...BackupV4Limits.maxYear).contains(year) {
            throw BackupV4Error.invalidStructure("movie year out of range")
        }
        if movie.favoriteAddedAt != nil && !movie.favorite {
            throw BackupV4Error.invalidStructure("favoriteAddedAt requires favorite == true")
        }
        if movie.watchedDate != nil && movie.watchedAt == nil {
            throw BackupV4Error.invalidStructure("watchedDate requires watchedAt")
        }
        if let rating = movie.rating {
            guard (1...10).contains(rating.value) else {
                throw BackupV4Error.invalidStructure("rating value out of range")
            }
            guard rating.updatedAt >= rating.ratedAt else {
                throw BackupV4Error.invalidStructure("rating updatedAt < ratedAt")
            }
        }
        guard movie.addedAt != nil || movie.favorite || movie.watchedAt != nil || movie.rating != nil else {
            throw BackupV4Error.invalidStructure("movie has no personal data")
        }
    }

    private static func validateSeriesForEncode(
        _ show: BackupV4Series,
        seriesIDs: inout Set<Int64>,
        episodeIDs: inout Set<Int64>,
        totalAliases: inout Int,
        totalEpisodes: inout Int
    ) throws {
        guard show.tmdbId >= 1, show.tmdbId <= BackupV4Limits.maxTMDBID else {
            throw BackupV4Error.invalidStructure("series tmdbId out of range")
        }
        guard ExactText(show.title).isPortableLabel else {
            throw BackupV4Error.invalidStructure("series title invalid")
        }
        guard seriesIDs.insert(show.tmdbId).inserted else {
            throw BackupV4Error.duplicateIdentity("duplicate series tmdbId \(show.tmdbId)")
        }
        for alias in show.tmdbAliases {
            guard alias >= 1, alias <= BackupV4Limits.maxTMDBID else {
                throw BackupV4Error.invalidStructure("series alias out of range")
            }
            totalAliases += 1
            guard totalAliases <= BackupV4Limits.maxAliases else {
                throw BackupV4Error.limitExceeded("aliases > \(BackupV4Limits.maxAliases)")
            }
            guard seriesIDs.insert(alias).inserted else {
                throw BackupV4Error.duplicateIdentity("conflicting series alias \(alias)")
            }
        }
        if let year = show.year, !(1...BackupV4Limits.maxYear).contains(year) {
            throw BackupV4Error.invalidStructure("series year out of range")
        }
        if show.favoriteAddedAt != nil && !show.favorite {
            throw BackupV4Error.invalidStructure("favoriteAddedAt requires favorite == true")
        }
        if show.watchedDate != nil && show.completedAt == nil {
            throw BackupV4Error.invalidStructure("watchedDate requires completedAt")
        }
        if show.abandoned && show.addedAt == nil {
            throw BackupV4Error.invalidStructure("abandoned requires addedAt")
        }
        if let rating = show.rating {
            guard (1...10).contains(rating.value) else {
                throw BackupV4Error.invalidStructure("rating value out of range")
            }
            guard rating.updatedAt >= rating.ratedAt else {
                throw BackupV4Error.invalidStructure("rating updatedAt < ratedAt")
            }
        }
        var coords = Set<Int64>()
        var localEpIDs = Set<Int64>()
        for ep in show.watchedEpisodes {
            totalEpisodes += 1
            guard totalEpisodes <= BackupV4Limits.maxWatchedEpisodes else {
                throw BackupV4Error.limitExceeded("watchedEpisodes > \(BackupV4Limits.maxWatchedEpisodes)")
            }
            guard ep.tmdbId >= 1, ep.tmdbId <= BackupV4Limits.maxTMDBID else {
                throw BackupV4Error.invalidStructure("episode tmdbId out of range")
            }
            guard ep.season >= 0, ep.episode >= 1 else {
                throw BackupV4Error.invalidStructure("episode season/episode out of range")
            }
            let coord = (Int64(ep.season) << 32) | Int64(ep.episode)
            if !localEpIDs.insert(ep.tmdbId).inserted {
                if !coords.contains(coord) {
                    throw BackupV4Error.conflictingReference("episode id \(ep.tmdbId) used with conflicting coordinates")
                }
                throw BackupV4Error.duplicateIdentity("duplicate episode id \(ep.tmdbId)")
            }
            guard coords.insert(coord).inserted else {
                throw BackupV4Error.conflictingReference("conflicting episode coordinates (\(ep.season), \(ep.episode))")
            }
            guard episodeIDs.insert(ep.tmdbId).inserted else {
                throw BackupV4Error.conflictingReference("episode id \(ep.tmdbId) reused across series")
            }
        }
        guard show.addedAt != nil || show.favorite || show.completedAt != nil || show.abandoned || show.rating != nil || !show.watchedEpisodes.isEmpty else {
            throw BackupV4Error.invalidStructure("series has no personal data")
        }
    }
}

// MARK: - Strict RFC 8259 JSON v4 Streaming Decoder

enum BackupV4Decoder {
    static func decode(data: Data) throws -> BackupV4Document {
        guard data.count <= BackupV4Limits.maxBackupBytes else {
            throw BackupV4Error.sizeLimitExceeded(actual: data.count, limit: BackupV4Limits.maxBackupBytes)
        }
        return try data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
                throw BackupV4Error.malformedJSON("UTF-8 BOM is prohibited")
            }
            do { try BackupInputReader.validateUTF8(bytes) }
            catch { throw BackupV4Error.invalidUTF8 }
            var parser = Parser(bytes: bytes)
            let doc = try parser.parseDocument()
            parser.skipWhitespace()
            guard parser.isAtEnd else {
                throw BackupV4Error.malformedJSON("trailing tokens after root object")
            }
            return doc
        }
    }

    private struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var index: Int = 0

        var movieIDs = Set<Int64>()
        var seriesIDs = Set<Int64>()
        var episodeIDs = Set<Int64>()
        var totalAliases = 0
        var totalEpisodes = 0

        var isAtEnd: Bool { index >= bytes.count }

        mutating func peek() -> UInt8? {
            index < bytes.count ? bytes[index] : nil
        }

        mutating func advance() -> UInt8? {
            guard index < bytes.count else { return nil }
            let b = bytes[index]
            index += 1
            return b
        }

        mutating func skipWhitespace() {
            while index < bytes.count {
                switch bytes[index] {
                case 0x20, 0x09, 0x0A, 0x0D:
                    index += 1
                default:
                    return
                }
            }
        }

        mutating func expect(_ byte: UInt8, _ label: String) throws {
            skipWhitespace()
            guard advance() == byte else {
                throw BackupV4Error.malformedJSON("expected \(label)")
            }
        }

        mutating func parseDocument() throws -> BackupV4Document {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<String>()
            var formatId: String?
            var schemaVersion: Int64?
            var exportedAt: PortableInstant?
            var movies: [BackupV4Movie]?
            var series: [BackupV4Series]?

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "formatId":
                        let value = try parseString(maxUTF16: BackupV4Limits.maxKeyLength)
                        guard value == BackupV4Document.formatId else {
                            throw BackupV4Error.invalidFormatID(value)
                        }
                        formatId = value
                    case "schemaVersion":
                        let v = try parseStrictInteger()
                        guard v == BackupV4Document.schemaVersion else {
                            throw BackupV4Error.unsupportedVersion(v)
                        }
                        schemaVersion = v
                    case "exportedAt":
                        exportedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "movies":
                        movies = try parseMovies()
                    case "series":
                        series = try parseSeriesArray()
                    default:
                        var nodes = 0
                        try skipUnknownValue(depth: 0, nodes: &nodes)
                    }
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { break }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in root object")
                }
            }

            guard formatId != nil else { throw BackupV4Error.invalidStructure("missing formatId") }
            guard schemaVersion != nil else { throw BackupV4Error.invalidStructure("missing schemaVersion") }
            guard let exportedAt else { throw BackupV4Error.invalidStructure("missing exportedAt") }
            guard let movies else { throw BackupV4Error.invalidStructure("missing movies") }
            guard let series else { throw BackupV4Error.invalidStructure("missing series") }

            guard movies.count + series.count <= BackupV4Limits.maxTitles else {
                throw BackupV4Error.limitExceeded("titles > \(BackupV4Limits.maxTitles)")
            }

            return BackupV4Document(exportedAt: exportedAt, movies: movies, series: series)
        }

        mutating func parseMovies() throws -> [BackupV4Movie] {
            try expect(UInt8(ascii: "["), "'['")
            var result = [BackupV4Movie]()
            skipWhitespace()
            if peek() == UInt8(ascii: "]") {
                index += 1
                return result
            }
            while true {
                try Task.checkCancellation()
                let movie = try parseMovie()
                result.append(movie)
                if result.count > BackupV4Limits.maxTitles {
                    throw BackupV4Error.limitExceeded("movies > \(BackupV4Limits.maxTitles)")
                }
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { break }
                throw BackupV4Error.malformedJSON("expected ',' or ']' in movies array")
            }
            return result
        }

        mutating func parseMovie() throws -> BackupV4Movie {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<String>()
            var tmdbId: Int64?
            var title: String?
            var tmdbAliases: [Int64] = []
            var year: Int?
            var addedAt: PortableInstant?
            var favorite: Bool = false
            var favoriteAddedAt: PortableInstant?
            var watchedAt: PortableInstant?
            var watchedDate: CivilDate?
            var rating: BackupV4Rating?

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "tmdbId":
                        let id = try parseTMDBID()
                        guard movieIDs.insert(id).inserted else {
                            throw BackupV4Error.duplicateIdentity("duplicate movie tmdbId \(id)")
                        }
                        tmdbId = id
                    case "title":
                        let t = try parseString(maxUTF16: BackupV4Limits.maxTitleLength)
                        guard ExactText(t).isPortableLabel else {
                            throw BackupV4Error.invalidStructure("blank movie title")
                        }
                        title = t
                    case "tmdbAliases":
                        tmdbAliases = try parseAliases(isMovie: true)
                    case "year":
                        let y = try parseStrictInteger()
                        guard y >= 1 && y <= Int64(BackupV4Limits.maxYear) else {
                            throw BackupV4Error.invalidStructure("movie year out of range")
                        }
                        year = Int(y)
                    case "addedAt":
                        addedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "favorite":
                        favorite = try parseBool()
                    case "favoriteAddedAt":
                        favoriteAddedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "watchedAt":
                        watchedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "watchedDate":
                        watchedDate = try BackupV4DateCodec.parseCivilDate(parseString(maxUTF16: 10))
                    case "rating":
                        rating = try parseRating()
                    default:
                        var nodes = 0
                        try skipUnknownValue(depth: 0, nodes: &nodes)
                    }
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { break }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in movie object")
                }
            }

            guard let tmdbId else { throw BackupV4Error.invalidStructure("movie missing tmdbId") }
            guard let title else { throw BackupV4Error.invalidStructure("movie missing title") }
            if favoriteAddedAt != nil && !favorite {
                throw BackupV4Error.invalidStructure("favoriteAddedAt requires favorite == true")
            }
            if watchedDate != nil && watchedAt == nil {
                throw BackupV4Error.invalidStructure("watchedDate requires watchedAt")
            }
            guard addedAt != nil || favorite || watchedAt != nil || rating != nil else {
                throw BackupV4Error.invalidStructure("movie has no personal data")
            }

            return BackupV4Movie(
                tmdbId: tmdbId,
                title: title,
                tmdbAliases: tmdbAliases,
                year: year,
                addedAt: addedAt,
                favorite: favorite,
                favoriteAddedAt: favoriteAddedAt,
                watchedAt: watchedAt,
                watchedDate: watchedDate,
                rating: rating
            )
        }

        mutating func parseSeriesArray() throws -> [BackupV4Series] {
            try expect(UInt8(ascii: "["), "'['")
            var result = [BackupV4Series]()
            skipWhitespace()
            if peek() == UInt8(ascii: "]") {
                index += 1
                return result
            }
            while true {
                try Task.checkCancellation()
                let show = try parseSeries()
                result.append(show)
                if result.count > BackupV4Limits.maxTitles {
                    throw BackupV4Error.limitExceeded("series > \(BackupV4Limits.maxTitles)")
                }
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { break }
                throw BackupV4Error.malformedJSON("expected ',' or ']' in series array")
            }
            return result
        }

        mutating func parseSeries() throws -> BackupV4Series {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<String>()
            var tmdbId: Int64?
            var title: String?
            var tmdbAliases: [Int64] = []
            var year: Int?
            var addedAt: PortableInstant?
            var favorite: Bool = false
            var favoriteAddedAt: PortableInstant?
            var completedAt: PortableInstant?
            var watchedDate: CivilDate?
            var abandoned: Bool = false
            var rating: BackupV4Rating?
            var watchedEpisodes: [BackupV4WatchedEpisode] = []

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "tmdbId":
                        let id = try parseTMDBID()
                        guard seriesIDs.insert(id).inserted else {
                            throw BackupV4Error.duplicateIdentity("duplicate series tmdbId \(id)")
                        }
                        tmdbId = id
                    case "title":
                        let t = try parseString(maxUTF16: BackupV4Limits.maxTitleLength)
                        guard ExactText(t).isPortableLabel else {
                            throw BackupV4Error.invalidStructure("blank series title")
                        }
                        title = t
                    case "tmdbAliases":
                        tmdbAliases = try parseAliases(isMovie: false)
                    case "year":
                        let y = try parseStrictInteger()
                        guard y >= 1 && y <= Int64(BackupV4Limits.maxYear) else {
                            throw BackupV4Error.invalidStructure("series year out of range")
                        }
                        year = Int(y)
                    case "addedAt":
                        addedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "favorite":
                        favorite = try parseBool()
                    case "favoriteAddedAt":
                        favoriteAddedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "completedAt":
                        completedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "watchedDate":
                        watchedDate = try BackupV4DateCodec.parseCivilDate(parseString(maxUTF16: 10))
                    case "abandoned":
                        abandoned = try parseBool()
                    case "rating":
                        rating = try parseRating()
                    case "watchedEpisodes":
                        watchedEpisodes = try parseWatchedEpisodes()
                    default:
                        var nodes = 0
                        try skipUnknownValue(depth: 0, nodes: &nodes)
                    }
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { break }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in series object")
                }
            }

            guard let tmdbId else { throw BackupV4Error.invalidStructure("series missing tmdbId") }
            guard let title else { throw BackupV4Error.invalidStructure("series missing title") }
            if favoriteAddedAt != nil && !favorite {
                throw BackupV4Error.invalidStructure("favoriteAddedAt requires favorite == true")
            }
            if watchedDate != nil && completedAt == nil {
                throw BackupV4Error.invalidStructure("watchedDate requires completedAt")
            }
            if abandoned && addedAt == nil {
                throw BackupV4Error.invalidStructure("abandoned requires addedAt")
            }
            guard addedAt != nil || favorite || completedAt != nil || abandoned || rating != nil || !watchedEpisodes.isEmpty else {
                throw BackupV4Error.invalidStructure("series has no personal data")
            }

            return BackupV4Series(
                tmdbId: tmdbId,
                title: title,
                tmdbAliases: tmdbAliases,
                year: year,
                addedAt: addedAt,
                favorite: favorite,
                favoriteAddedAt: favoriteAddedAt,
                completedAt: completedAt,
                watchedDate: watchedDate,
                abandoned: abandoned,
                rating: rating,
                watchedEpisodes: watchedEpisodes
            )
        }

        mutating func parseAliases(isMovie: Bool) throws -> [Int64] {
            let kind = isMovie ? "movie" : "series"
            try expect(UInt8(ascii: "["), "'['")
            var result = [Int64]()
            skipWhitespace()
            if peek() == UInt8(ascii: "]") {
                index += 1
                return result
            }
            while true {
                skipWhitespace()
                let id = try parseTMDBID()
                totalAliases += 1
                guard totalAliases <= BackupV4Limits.maxAliases else {
                    throw BackupV4Error.limitExceeded("aliases > \(BackupV4Limits.maxAliases)")
                }
                let inserted = isMovie ? movieIDs.insert(id).inserted : seriesIDs.insert(id).inserted
                guard inserted else {
                    throw BackupV4Error.duplicateIdentity("duplicate or conflicting \(kind) alias \(id)")
                }
                result.append(id)
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { break }
                throw BackupV4Error.malformedJSON("expected ',' or ']' in tmdbAliases")
            }
            return result
        }

        mutating func parseWatchedEpisodes() throws -> [BackupV4WatchedEpisode] {
            try expect(UInt8(ascii: "["), "'['")
            var result = [BackupV4WatchedEpisode]()
            var localIDs = Set<Int64>()
            var coords = Set<Int64>()
            skipWhitespace()
            if peek() == UInt8(ascii: "]") {
                index += 1
                return result
            }
            while true {
                try Task.checkCancellation()
                let ep = try parseWatchedEpisode()
                totalEpisodes += 1
                guard totalEpisodes <= BackupV4Limits.maxWatchedEpisodes else {
                    throw BackupV4Error.limitExceeded("watchedEpisodes > \(BackupV4Limits.maxWatchedEpisodes)")
                }
                let coord = (Int64(ep.season) << 32) | Int64(ep.episode)
                if !localIDs.insert(ep.tmdbId).inserted {
                    if !coords.contains(coord) {
                        throw BackupV4Error.conflictingReference("episode id \(ep.tmdbId) used with conflicting coordinates")
                    }
                    throw BackupV4Error.duplicateIdentity("duplicate episode id \(ep.tmdbId)")
                }
                guard coords.insert(coord).inserted else {
                    throw BackupV4Error.conflictingReference("conflicting episode coordinates (\(ep.season), \(ep.episode))")
                }
                guard episodeIDs.insert(ep.tmdbId).inserted else {
                    throw BackupV4Error.conflictingReference("episode id \(ep.tmdbId) reused across series")
                }
                result.append(ep)
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { break }
                throw BackupV4Error.malformedJSON("expected ',' or ']' in watchedEpisodes")
            }
            return result
        }

        mutating func parseWatchedEpisode() throws -> BackupV4WatchedEpisode {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<String>()
            var tmdbId: Int64?
            var season: Int32?
            var episode: Int32?
            var watchedAt: PortableInstant?

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "tmdbId":
                        tmdbId = try parseTMDBID()
                    case "season":
                        let s = try parseStrictInteger()
                        guard s >= 0 && s <= BackupV4Limits.maxInt32 else {
                            throw BackupV4Error.invalidStructure("season out of range")
                        }
                        season = Int32(s)
                    case "episode":
                        let e = try parseStrictInteger()
                        guard e >= 1 && e <= BackupV4Limits.maxInt32 else {
                            throw BackupV4Error.invalidStructure("episode out of range")
                        }
                        episode = Int32(e)
                    case "watchedAt":
                        watchedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    default:
                        var nodes = 0
                        try skipUnknownValue(depth: 0, nodes: &nodes)
                    }
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { break }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in watchedEpisode")
                }
            }

            guard let tmdbId, let season, let episode, let watchedAt else {
                throw BackupV4Error.invalidStructure("incomplete watchedEpisode")
            }
            return BackupV4WatchedEpisode(tmdbId: tmdbId, season: season, episode: episode, watchedAt: watchedAt)
        }

        mutating func parseRating() throws -> BackupV4Rating {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<String>()
            var value: Int?
            var ratedAt: PortableInstant?
            var updatedAt: PortableInstant?

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "value":
                        let v = try parseStrictInteger()
                        guard v >= 1 && v <= 10 else {
                            throw BackupV4Error.invalidStructure("rating value out of range")
                        }
                        value = Int(v)
                    case "ratedAt":
                        ratedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "updatedAt":
                        updatedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    default:
                        var nodes = 0
                        try skipUnknownValue(depth: 0, nodes: &nodes)
                    }
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { break }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in rating")
                }
            }

            guard let value, let ratedAt else {
                throw BackupV4Error.invalidStructure("incomplete rating")
            }
            let effectiveUpdatedAt = updatedAt ?? ratedAt
            guard effectiveUpdatedAt >= ratedAt else {
                throw BackupV4Error.invalidStructure("rating updatedAt < ratedAt")
            }
            return BackupV4Rating(value: value, ratedAt: ratedAt, updatedAt: effectiveUpdatedAt)
        }

        mutating func parseKey(seen: inout Set<String>) throws -> String {
            skipWhitespace()
            guard seen.count < BackupV4Limits.maxObjectProperties else {
                throw BackupV4Error.limitExceeded("object properties > \(BackupV4Limits.maxObjectProperties)")
            }
            let key = try parseString(maxUTF16: BackupV4Limits.maxKeyLength)
            guard seen.insert(key).inserted else {
                throw BackupV4Error.duplicateProperty(key)
            }
            return key
        }

        mutating func parseTMDBID() throws -> Int64 {
            let v = try parseStrictInteger()
            guard v >= 1 && v <= BackupV4Limits.maxTMDBID else {
                throw BackupV4Error.invalidStructure("tmdbId out of range: \(v)")
            }
            return v
        }

        mutating func parseBool() throws -> Bool {
            skipWhitespace()
            if matchLiteral("true") { return true }
            if matchLiteral("false") { return false }
            throw BackupV4Error.invalidStructure("expected boolean")
        }

        mutating func matchLiteral(_ literal: StaticString) -> Bool {
            let utf8 = literal.utf8Start
            let count = literal.utf8CodeUnitCount
            guard index + count <= bytes.count else { return false }
            for i in 0..<count where bytes[index + i] != utf8[i] {
                return false
            }
            index += count
            return true
        }

        mutating func parseStrictInteger() throws -> Int64 {
            skipWhitespace()
            guard let first = peek() else {
                throw BackupV4Error.malformedJSON("unexpected EOF in integer")
            }
            if first == UInt8(ascii: "-") {
                throw BackupV4Error.invalidStructure("negative integer not allowed")
            }
            guard first >= UInt8(ascii: "0"), first <= UInt8(ascii: "9") else {
                throw BackupV4Error.invalidStructure("expected integer literal")
            }
            let start = index
            if first == UInt8(ascii: "0") {
                index += 1
                if let next = peek(), next >= UInt8(ascii: "0"), next <= UInt8(ascii: "9") {
                    throw BackupV4Error.malformedJSON("leading zeros not allowed")
                }
            } else {
                while let b = peek(), b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") {
                    index += 1
                }
            }
            if let next = peek(),
               next == UInt8(ascii: ".") || next == UInt8(ascii: "e") || next == UInt8(ascii: "E") {
                throw BackupV4Error.invalidStructure("non-integer JSON number not allowed")
            }
            var value: Int64 = 0
            for i in start..<index {
                let digit = Int64(bytes[i] - UInt8(ascii: "0"))
                let (mul, o1) = value.multipliedReportingOverflow(by: 10)
                let (add, o2) = mul.addingReportingOverflow(digit)
                if o1 || o2 {
                    throw BackupV4Error.invalidStructure("integer overflow")
                }
                value = add
            }
            return value
        }

        mutating func parseString(maxUTF16: Int) throws -> String {
            skipWhitespace()
            guard advance() == UInt8(ascii: "\"") else {
                throw BackupV4Error.invalidStructure("expected string")
            }
            var out = ""
            var utf16Count = 0
            while let b = advance() {
                if b == UInt8(ascii: "\"") {
                    return out
                }
                if b == UInt8(ascii: "\\") {
                    guard let esc = advance() else {
                        throw BackupV4Error.malformedJSON("unterminated escape")
                    }
                    switch esc {
                    case UInt8(ascii: "\""): out.append("\""); utf16Count += 1
                    case UInt8(ascii: "\\"): out.append("\\"); utf16Count += 1
                    case UInt8(ascii: "/"): out.append("/"); utf16Count += 1
                    case UInt8(ascii: "b"): out.append("\u{08}"); utf16Count += 1
                    case UInt8(ascii: "f"): out.append("\u{0C}"); utf16Count += 1
                    case UInt8(ascii: "n"): out.append("\n"); utf16Count += 1
                    case UInt8(ascii: "r"): out.append("\r"); utf16Count += 1
                    case UInt8(ascii: "t"): out.append("\t"); utf16Count += 1
                    case UInt8(ascii: "u"):
                        let hi = try parseHex4()
                        if (0xD800...0xDBFF).contains(hi) {
                            guard advance() == UInt8(ascii: "\\"), advance() == UInt8(ascii: "u") else {
                                throw BackupV4Error.malformedJSON("unpaired high surrogate")
                            }
                            let lo = try parseHex4()
                            guard (0xDC00...0xDFFF).contains(lo) else {
                                throw BackupV4Error.malformedJSON("invalid low surrogate")
                            }
                            let codePoint = 0x10000 + ((UInt32(hi) - 0xD800) << 10) + (UInt32(lo) - 0xDC00)
                            guard let scalar = Unicode.Scalar(codePoint) else {
                                throw BackupV4Error.malformedJSON("invalid unicode scalar")
                            }
                            out.unicodeScalars.append(scalar)
                            utf16Count += 2
                        } else if (0xDC00...0xDFFF).contains(hi) {
                            throw BackupV4Error.malformedJSON("unpaired low surrogate")
                        } else {
                            guard let scalar = Unicode.Scalar(hi) else {
                                throw BackupV4Error.malformedJSON("invalid unicode scalar")
                            }
                            out.unicodeScalars.append(scalar)
                            utf16Count += 1
                        }
                    default:
                        throw BackupV4Error.malformedJSON("invalid escape character")
                    }
                } else if b < 0x20 {
                    throw BackupV4Error.malformedJSON("unescaped control character")
                } else if b < 0x80 {
                    out.unicodeScalars.append(Unicode.Scalar(b))
                    utf16Count += 1
                } else {
                    // Decode multi-byte UTF-8 sequence starting at b.
                    var seq: [UInt8] = [b]
                    let extra: Int
                    if (b & 0xE0) == 0xC0 { extra = 1 }
                    else if (b & 0xF0) == 0xE0 { extra = 2 }
                    else if (b & 0xF8) == 0xF0 { extra = 3 }
                    else { throw BackupV4Error.invalidUTF8 }
                    for _ in 0..<extra {
                        guard let nb = advance() else { throw BackupV4Error.invalidUTF8 }
                        seq.append(nb)
                    }
                    guard let s = String(bytes: seq, encoding: .utf8) else {
                        throw BackupV4Error.invalidUTF8
                    }
                    out.append(s)
                    utf16Count += s.utf16.count
                }
                if utf16Count > maxUTF16 {
                    throw BackupV4Error.limitExceeded("string length > \(maxUTF16)")
                }
            }
            throw BackupV4Error.malformedJSON("unterminated string")
        }

        mutating func parseHex4() throws -> UInt16 {
            var v: UInt16 = 0
            for _ in 0..<4 {
                guard let b = advance() else { throw BackupV4Error.malformedJSON("truncated \\u escape") }
                v <<= 4
                if b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { v |= UInt16(b - UInt8(ascii: "0")) }
                else if b >= UInt8(ascii: "a"), b <= UInt8(ascii: "f") { v |= UInt16(b - UInt8(ascii: "a") + 10) }
                else if b >= UInt8(ascii: "A"), b <= UInt8(ascii: "F") { v |= UInt16(b - UInt8(ascii: "A") + 10) }
                else { throw BackupV4Error.malformedJSON("invalid hex digit") }
            }
            return v
        }

        mutating func skipUnknownValue(depth: Int, nodes: inout Int) throws {
            nodes += 1
            guard nodes <= BackupV4Limits.maxUnknownNodes else {
                throw BackupV4Error.limitExceeded("unknown nodes > \(BackupV4Limits.maxUnknownNodes)")
            }
            guard depth <= BackupV4Limits.maxUnknownDepth else {
                throw BackupV4Error.limitExceeded("unknown depth > \(BackupV4Limits.maxUnknownDepth)")
            }
            skipWhitespace()
            guard let b = peek() else {
                throw BackupV4Error.malformedJSON("unexpected EOF in unknown value")
            }
            switch b {
            case UInt8(ascii: "{"):
                index += 1
                var seen = Set<String>()
                skipWhitespace()
                if peek() == UInt8(ascii: "}") { index += 1; return }
                while true {
                    _ = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    try skipUnknownValue(depth: depth + 1, nodes: &nodes)
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "}") { return }
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in unknown object")
                }
            case UInt8(ascii: "["):
                index += 1
                skipWhitespace()
                if peek() == UInt8(ascii: "]") { index += 1; return }
                while true {
                    try skipUnknownValue(depth: depth + 1, nodes: &nodes)
                    skipWhitespace()
                    let next = advance()
                    if next == UInt8(ascii: ",") { continue }
                    if next == UInt8(ascii: "]") { return }
                    throw BackupV4Error.malformedJSON("expected ',' or ']' in unknown array")
                }
            case UInt8(ascii: "\""):
                _ = try parseString(maxUTF16: BackupV4Limits.maxTitleLength)
            case UInt8(ascii: "t"):
                guard matchLiteral("true") else { throw BackupV4Error.malformedJSON("invalid token") }
            case UInt8(ascii: "f"):
                guard matchLiteral("false") else { throw BackupV4Error.malformedJSON("invalid token") }
            case UInt8(ascii: "n"):
                guard matchLiteral("null") else { throw BackupV4Error.malformedJSON("invalid token") }
            default:
                if b == UInt8(ascii: "-") || (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9")) {
                    try skipNumber()
                } else {
                    throw BackupV4Error.malformedJSON("unexpected byte in unknown value")
                }
            }
        }

        mutating func skipNumber() throws {
            if peek() == UInt8(ascii: "-") { index += 1 }
            guard let first = peek(), first >= UInt8(ascii: "0"), first <= UInt8(ascii: "9") else {
                throw BackupV4Error.malformedJSON("invalid number")
            }
            if first == UInt8(ascii: "0") {
                index += 1
            } else {
                while let b = peek(), b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { index += 1 }
            }
            if peek() == UInt8(ascii: ".") {
                index += 1
                guard let f = peek(), f >= UInt8(ascii: "0"), f <= UInt8(ascii: "9") else {
                    throw BackupV4Error.malformedJSON("invalid fraction")
                }
                while let b = peek(), b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { index += 1 }
            }
            if peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") {
                index += 1
                if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { index += 1 }
                guard let e = peek(), e >= UInt8(ascii: "0"), e <= UInt8(ascii: "9") else {
                    throw BackupV4Error.malformedJSON("invalid exponent")
                }
                while let b = peek(), b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { index += 1 }
            }
        }
    }
}
