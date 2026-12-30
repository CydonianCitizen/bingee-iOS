import Foundation

// MARK: - Symmetric Operational Limits (docs/backup-format-v4.md §7)

enum BackupV4Limits {
    static let maxTMDBID: Int64 = 9_007_199_254_740_991 // 2^53 - 1
    static let maxTitles = 50_000
    static let maxAliases = 50_000
    static let maxWatchedEpisodes = 1_000_000
    static let maxBackupBytes = 134_217_728 // 128 MiB
    static let maxLists = 1_000
    static let maxListItems = 50_000
    static let maxTotalListItems = 100_000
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
    case unreadable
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
    var releaseDate: CivilDate? = nil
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
    var releaseDate: CivilDate? = nil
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

struct BackupV4ListItem: Equatable, Sendable, Hashable {
    var kind: MediaKind
    var tmdbId: Int64
}

struct BackupV4List: Equatable, Sendable {
    var id: String
    var name: String
    var items: [BackupV4ListItem]
}

struct BackupV4Document: Equatable, Sendable {
    static let formatId = "bingee-backup"
    static let schemaVersion: Int64 = 4

    var exportedAt: PortableInstant
    var movies: [BackupV4Movie]
    var series: [BackupV4Series]
    var lists: [BackupV4List] = []

    /// Resolve aliases only after all root properties have been read.
    func validatedGraph() throws -> Self {
        guard movies.count + series.count <= BackupV4Limits.maxTitles,
              lists.count <= BackupV4Limits.maxLists else { throw BackupV4Error.limitExceeded("titles or lists") }
        var references = [BackupV4ListItem: BackupV4ListItem]()
        var eligible = Set<BackupV4ListItem>()
        var aliasCount = 0
        func register(_ kind: MediaKind, _ id: Int64, _ aliases: [Int64], _ hasFacts: Bool) throws {
            let primary = BackupV4ListItem(kind: kind, tmdbId: id)
            aliasCount += aliases.count
            guard aliasCount <= BackupV4Limits.maxAliases else { throw BackupV4Error.limitExceeded("aliases") }
            for external in [id] + aliases {
                guard (1...BackupV4Limits.maxTMDBID).contains(external) else {
                    throw BackupV4Error.invalidStructure("title ID")
                }
                let key = BackupV4ListItem(kind: kind, tmdbId: external)
                guard references.updateValue(primary, forKey: key) == nil else {
                    throw BackupV4Error.duplicateIdentity("title or alias")
                }
            }
            if hasFacts { eligible.insert(primary) }
        }
        for movie in movies {
            guard movie.releaseDate == nil || movie.year == nil else { throw BackupV4Error.invalidStructure("releaseDate and year") }
            try register(.movie, movie.tmdbId, movie.tmdbAliases,
                         movie.addedAt != nil || movie.favorite || movie.watchedAt != nil || movie.rating != nil)
        }
        for show in series {
            guard show.releaseDate == nil || show.year == nil else { throw BackupV4Error.invalidStructure("releaseDate and year") }
            try register(.tvSeries, show.tmdbId, show.tmdbAliases,
                         show.addedAt != nil || show.favorite || show.completedAt != nil ||
                         show.abandoned || show.rating != nil || !show.watchedEpisodes.isEmpty)
        }
        var result = self
        var ids = Set<CustomListID>()
        var total = 0
        for index in result.lists.indices {
            let list = result.lists[index]
            guard let id = CustomListID(list.id), CustomListName(list.name) != nil else {
                throw BackupV4Error.invalidStructure("lists[\(index)]")
            }
            guard ids.insert(id).inserted else { throw BackupV4Error.duplicateIdentity("lists[\(index)].id") }
            guard list.items.count <= BackupV4Limits.maxListItems,
                  list.items.count <= BackupV4Limits.maxTotalListItems - total else {
                throw BackupV4Error.limitExceeded("list items")
            }
            total += list.items.count
            var seen = Set<BackupV4ListItem>()
            for itemIndex in list.items.indices {
                guard let primary = references[list.items[itemIndex]] else {
                    throw BackupV4Error.conflictingReference("lists[\(index)].items[\(itemIndex)]")
                }
                guard seen.insert(primary).inserted else {
                    throw BackupV4Error.duplicateIdentity("lists[\(index)].items[\(itemIndex)]")
                }
                result.lists[index].items[itemIndex] = primary
                eligible.insert(primary)
            }
        }
        guard movies.allSatisfy({ eligible.contains(.init(kind: .movie, tmdbId: $0.tmdbId)) }),
              series.allSatisfy({ eligible.contains(.init(kind: .tvSeries, tmdbId: $0.tmdbId)) }) else {
            throw BackupV4Error.invalidStructure("title without personal data or list")
        }
        return result
    }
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
}

// MARK: - Canonical Streaming JSON v4 Encoder (Uncompressed UTF-8)

final class BackupV4Writer {
    private let sink: (Data) throws -> Void
    private let maxBytes: Int
    private var buffer: [UInt8]
    private(set) var totalBytesWritten: Int = 0
    private let flushThreshold = 65_536

    init(maxBytes: Int = BackupV4Limits.maxBackupBytes, sink: @escaping (Data) throws -> Void) {
        self.sink = sink
        self.maxBytes = maxBytes
        self.buffer = []
        self.buffer.reserveCapacity(flushThreshold)
    }

    private func emit(_ string: String) throws {
        try writeBytes(string.utf8)
    }

    private func emitJSONString(_ string: String) throws {
        try writeByte(0x22) // "
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x22: try writeBytes(#"\""#.utf8)
            case 0x5C: try writeBytes(#"\\"#.utf8)
            case 0x08: try writeBytes(#"\b"#.utf8)
            case 0x0C: try writeBytes(#"\f"#.utf8)
            case 0x0A: try writeBytes(#"\n"#.utf8)
            case 0x0D: try writeBytes(#"\r"#.utf8)
            case 0x09: try writeBytes(#"\t"#.utf8)
            case 0x00..<0x20:
                let hex = String(format: "\\u%04x", scalar.value)
                try writeBytes(hex.utf8)
            default:
                try writeBytes(String(scalar).utf8)
            }
        }
        try writeByte(0x22) // "
    }

    private func writeByte(_ byte: UInt8) throws {
        if totalBytesWritten + 1 > maxBytes {
            throw BackupV4OperationalError.limitExceeded("Backup exceeds \(maxBytes) bytes.")
        }
        buffer.append(byte)
        totalBytesWritten += 1
        if buffer.count >= flushThreshold {
            try flush()
        }
    }

    private func writeBytes<S: Sequence>(_ bytes: S) throws where S.Element == UInt8 {
        for byte in bytes { try writeByte(byte) }
    }

    private func flush() throws {
        guard !buffer.isEmpty else { return }
        try sink(Data(buffer))
        buffer.removeAll(keepingCapacity: true)
    }

    private(set) var movieCount = 0
    private(set) var seriesCount = 0
    private(set) var episodeCount = 0
    private(set) var aliasCount = 0
    private var seriesEpisodes = 0

    func begin(_ exportedAt: PortableInstant) throws {
        try emit(#"{"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"#)
        try emitJSONString(Self.timestamp(exportedAt))
        try emit(#","movies":["#)
    }

    private func title(_ id: Int64, _ text: String, _ aliases: [Int64], _ date: CivilDate?, _ year: Int?) throws {
        try Task.checkCancellation()
        guard movieCount + seriesCount <= BackupV4Limits.maxTitles,
              aliases.count <= BackupV4Limits.maxAliases - aliasCount else {
            throw BackupV4OperationalError.limitExceeded("Titles or aliases")
        }
        guard (1...BackupV4Limits.maxTMDBID).contains(id), ExactText(text).isPortableLabel else {
            throw BackupV4OperationalError.invalidData("Title or TMDB ID")
        }
        aliasCount += aliases.count
        try emit("{\"tmdbId\":\(id),\"title\":")
        try emitJSONString(text)
        if !aliases.isEmpty {
            try emit(#","tmdbAliases":["#)
            for (index, alias) in aliases.enumerated() {
                guard (1...BackupV4Limits.maxTMDBID).contains(alias) else {
                    throw BackupV4OperationalError.invalidData("Alias")
                }
                if index > 0 { try emit(",") }
                try emit(String(alias))
            }
            try emit("]")
        }
        if let date {
            guard year == nil else { throw BackupV4OperationalError.invalidData("Release date and year") }
            try emit(",\"releaseDate\":")
            try emitJSONString(Self.civilDate(date))
        }
        if let year {
            guard (1...BackupV4Limits.maxYear).contains(year) else { throw BackupV4OperationalError.invalidYear }
            try emit(",\"year\":\(year)")
        }
    }

    func movie(_ movie: BackupV4Movie, listed: Bool = false) throws {
        guard movie.favorite || movie.favoriteAddedAt == nil,
              movie.watchedAt != nil || movie.watchedDate == nil,
              listed || movie.addedAt != nil || movie.favorite || movie.watchedAt != nil || movie.rating != nil else {
            throw BackupV4OperationalError.invalidData("Movie facts")
        }
        if movieCount > 0 { try emit(",") }
        movieCount += 1
        try title(movie.tmdbId, movie.title, movie.tmdbAliases, movie.releaseDate, movie.year)
        if let addedAt = movie.addedAt {
            try emit(",\"addedAt\":")
            try emitJSONString(Self.timestamp(addedAt))
        }
        if movie.favorite {
            try emit(",\"favorite\":true")
            if let favAt = movie.favoriteAddedAt {
                try emit(",\"favoriteAddedAt\":")
                try emitJSONString(Self.timestamp(favAt))
            }
        }
        if let watchedAt = movie.watchedAt {
            try emit(",\"watchedAt\":")
            try emitJSONString(Self.timestamp(watchedAt))
            if let watchedDate = movie.watchedDate {
                try emit(",\"watchedDate\":")
                try emitJSONString(Self.civilDate(watchedDate))
            }
        }
        if let rating = movie.rating {
            try emitRating(rating)
        }
        try writeByte(UInt8(ascii: "}"))
    }

    func beginSeries() throws {
        try emit(#"],"series":["#)
    }

    func series(_ show: BackupV4Series) throws {
        guard show.favorite || show.favoriteAddedAt == nil,
              show.completedAt != nil || show.watchedDate == nil,
              !show.abandoned || show.addedAt != nil else {
            throw BackupV4OperationalError.invalidData("Series facts")
        }
        if seriesCount > 0 { try emit(",") }
        seriesCount += 1
        seriesEpisodes = 0
        try title(show.tmdbId, show.title, show.tmdbAliases, show.releaseDate, show.year)
        if let addedAt = show.addedAt {
            try emit(",\"addedAt\":")
            try emitJSONString(Self.timestamp(addedAt))
        }
        if show.favorite {
            try emit(",\"favorite\":true")
            if let favAt = show.favoriteAddedAt {
                try emit(",\"favoriteAddedAt\":")
                try emitJSONString(Self.timestamp(favAt))
            }
        }
        if let completedAt = show.completedAt {
            try emit(",\"completedAt\":")
            try emitJSONString(Self.timestamp(completedAt))
            if let watchedDate = show.watchedDate {
                try emit(",\"watchedDate\":")
                try emitJSONString(Self.civilDate(watchedDate))
            }
        }
        if show.abandoned {
            try emit(",\"abandoned\":true")
        }
        if let rating = show.rating {
            try emitRating(rating)
        }
    }

    func episode(_ ep: BackupV4WatchedEpisode) throws {
        try Task.checkCancellation()
        guard episodeCount < BackupV4Limits.maxWatchedEpisodes else {
            throw BackupV4OperationalError.limitExceeded("Watched episodes")
        }
        guard (1...BackupV4Limits.maxTMDBID).contains(ep.tmdbId), ep.season >= 0, ep.episode > 0 else {
            throw BackupV4OperationalError.invalidData("Episode")
        }
        try emit(seriesEpisodes == 0 ? #","watchedEpisodes":["# : ",")
        seriesEpisodes += 1
        episodeCount += 1
        try emit("{\"tmdbId\":\(ep.tmdbId),\"season\":\(ep.season),\"episode\":\(ep.episode),\"watchedAt\":")
        try emitJSONString(Self.timestamp(ep.watchedAt))
        try writeByte(UInt8(ascii: "}"))
    }

    func endSeries() throws {
        if seriesEpisodes > 0 { try emit("]") }
        try emit("}")
    }

    func beginLists() throws { try emit(#"],"lists":["#) }

    func beginList(id: String, name: String, first: Bool) throws {
        guard CustomListID(id) != nil, CustomListName(name) != nil else {
            throw BackupV4OperationalError.invalidData("List identity or name")
        }
        if !first { try emit(",") }
        try emit("{\"id\":")
        try emitJSONString(id)
        try emit(",\"name\":")
        try emitJSONString(name)
        try emit(",\"items\":[")
    }

    func listItem(_ item: BackupV4ListItem, first: Bool) throws {
        guard (1...BackupV4Limits.maxTMDBID).contains(item.tmdbId) else {
            throw BackupV4OperationalError.invalidData("List item ID")
        }
        if !first { try emit(",") }
        try emit("{\"type\":\"\(item.kind.portableName)\",\"tmdbId\":\(item.tmdbId)}")
    }

    func endList() throws { try emit("]}") }

    func finish() throws {
        try emit("]}")
        try flush()
    }

    private func emitRating(
        _ rating: BackupV4Rating
    ) throws {
        guard (1...10).contains(rating.value), rating.updatedAt >= rating.ratedAt else {
            throw BackupV4OperationalError.invalidData("Rating")
        }
        try emit(",\"rating\":{\"value\":\(rating.value),\"ratedAt\":")
        try emitJSONString(Self.timestamp(rating.ratedAt))
        if rating.updatedAt != rating.ratedAt {
            try emit(",\"updatedAt\":")
            try emitJSONString(Self.timestamp(rating.updatedAt))
        }
        try emit("}")
    }

    private static func timestamp(_ value: PortableInstant) throws -> String {
        guard (-62_135_596_800...253_402_300_799).contains(value.epochSeconds) else {
            throw BackupV4OperationalError.invalidData("Timestamp outside years 0001–9999")
        }
        return value.iso8601
    }

    private static func civilDate(_ value: CivilDate) throws -> String {
        guard (1...9999).contains(value.year) else {
            throw BackupV4OperationalError.invalidData("Viewing date outside years 0001–9999")
        }
        return value.iso8601
    }

}

enum BackupV4Encoder {
    static func encode(_ document: BackupV4Document, write: @escaping (Data) throws -> Void) throws {
        guard document.movies.count + document.series.count <= BackupV4Limits.maxTitles else {
            throw BackupV4OperationalError.limitExceeded("Titles")
        }
        let document = try document.validatedGraph()
        let writer = BackupV4Writer(sink: write)
        try writer.begin(document.exportedAt)
        var movieIDs = Set<Int64>()
        var seriesIDs = Set<Int64>()
        var episodeIDs = Set<Int64>()

        for var movie in document.movies.sorted(by: { $0.tmdbId < $1.tmdbId }) {
            try register(movie.tmdbId, movie.tmdbAliases, in: &movieIDs, remaining: BackupV4Limits.maxAliases - writer.aliasCount)
            movie.tmdbAliases.sort()
            try writer.movie(movie, listed: true)
        }
        try writer.beginSeries()
        for var show in document.series.sorted(by: { $0.tmdbId < $1.tmdbId }) {
            try register(show.tmdbId, show.tmdbAliases, in: &seriesIDs, remaining: BackupV4Limits.maxAliases - writer.aliasCount)
            guard show.watchedEpisodes.count <= BackupV4Limits.maxWatchedEpisodes - writer.episodeCount else {
                throw BackupV4OperationalError.limitExceeded("Watched episodes")
            }
            show.tmdbAliases.sort()
            try writer.series(show)
            var previous: BackupV4WatchedEpisode?
            for episode in show.watchedEpisodes.sorted(by: { ($0.season, $0.episode) < ($1.season, $1.episode) }) {
                guard episodeIDs.insert(episode.tmdbId).inserted else {
                    throw BackupV4Error.duplicateIdentity("Episode ID")
                }
                guard previous?.season != episode.season || previous?.episode != episode.episode else {
                    throw BackupV4Error.conflictingReference("Episode coordinates")
                }
                try writer.episode(episode)
                previous = episode
            }
            try writer.endSeries()
        }
        try writer.beginLists()
        for (index, list) in document.lists.enumerated() {
            try writer.beginList(id: list.id, name: list.name, first: index == 0)
            for (itemIndex, item) in list.items.enumerated() {
                try writer.listItem(item, first: itemIndex == 0)
            }
            try writer.endList()
        }
        try writer.finish()
    }

    static func encodeToData(_ document: BackupV4Document) throws -> Data {
        var result = Data()
        try encode(document) { chunk in
            result.append(chunk)
        }
        return result
    }

    // SQLite enforces these uniqueness constraints for the live export.
    private static func register(_ id: Int64, _ aliases: [Int64], in ids: inout Set<Int64>, remaining: Int) throws {
        guard aliases.count <= remaining else { throw BackupV4OperationalError.limitExceeded("Aliases") }
        guard ids.insert(id).inserted else { throw BackupV4Error.duplicateIdentity("Title ID") }
        for alias in aliases {
            guard ids.insert(alias).inserted else { throw BackupV4Error.duplicateIdentity("Alias") }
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
            catch is CancellationError { throw CancellationError() }
            catch { throw BackupV4Error.invalidUTF8 }
            var header = Parser(bytes: bytes)
            try header.checkFormatAndVersion()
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
        var totalListItems = 0
        var totalTitles = 0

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

        /// Finds the format and version wherever they are among the root properties, so that a file from
        /// another app or a later version is never judged by its titles. `parseDocument` checks all the rest.
        mutating func checkFormatAndVersion() throws {
            var seen = Set<ExactText>()
            var formatId: String?
            var schemaVersion: Int64?
            try expect(UInt8(ascii: "{"), "'{'")
            skipWhitespace()
            var next = peek() == UInt8(ascii: "}") ? advance() : UInt8(ascii: ",")
            while next == UInt8(ascii: ","), formatId == nil || schemaVersion == nil {
                let key = try parseKey(seen: &seen)
                try expect(UInt8(ascii: ":"), "':'")
                switch key {
                case "formatId": formatId = try parseString(maxUTF16: BackupV4Limits.maxKeyLength)
                case "schemaVersion": schemaVersion = try parseStrictInteger()
                default: try skipToPropertyEnd()
                }
                skipWhitespace()
                next = advance()
            }
            if let formatId, formatId != BackupV4Document.formatId { throw BackupV4Error.invalidFormatID(formatId) }
            if let schemaVersion, schemaVersion != BackupV4Document.schemaVersion {
                throw BackupV4Error.unsupportedVersion(schemaVersion)
            }
            guard formatId != nil, schemaVersion != nil else {
                guard next == UInt8(ascii: "}") else {
                    throw BackupV4Error.malformedJSON("expected ',' or '}' in root object")
                }
                throw BackupV4Error.invalidStructure(formatId == nil ? "missing formatId" : "missing schemaVersion")
            }
        }

        /// Stops at the comma or bracket that ends a root property, matching only quotes and brackets.
        mutating func skipToPropertyEnd() throws {
            var depth = 0
            while let byte = peek() {
                switch byte {
                case UInt8(ascii: "\""):
                    index += 1
                    while let next = advance(), next != UInt8(ascii: "\"") {
                        if next == UInt8(ascii: "\\") { index += 1 }
                    }
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    try Task.checkCancellation()
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return }
                    depth -= 1
                case UInt8(ascii: ",") where depth == 0:
                    return
                default:
                    break
                }
                index += 1
            }
        }

        mutating func parseDocument() throws -> BackupV4Document {
            try expect(UInt8(ascii: "{"), "'{'")
            var seen = Set<ExactText>()
            var exportedAt: PortableInstant?
            var movies: [BackupV4Movie]?
            var series: [BackupV4Series]?
            var lists: [BackupV4List] = []

            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                index += 1
            } else {
                while true {
                    let key = try parseKey(seen: &seen)
                    try expect(UInt8(ascii: ":"), "':'")
                    skipWhitespace()
                    switch key {
                    case "exportedAt":
                        exportedAt = try BackupV4DateCodec.parseUTCInstant(parseString(maxUTF16: 64))
                    case "movies":
                        movies = try parseMovies()
                    case "series":
                        series = try parseSeriesArray()
                    case "lists":
                        lists = try parseLists()
                    default:
                        // Also the format and version, already checked before the titles.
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

            guard let exportedAt else { throw BackupV4Error.invalidStructure("missing exportedAt") }
            guard let movies else { throw BackupV4Error.invalidStructure("missing movies") }
            guard let series else { throw BackupV4Error.invalidStructure("missing series") }

            guard movies.count + series.count <= BackupV4Limits.maxTitles else {
                throw BackupV4Error.limitExceeded("titles > \(BackupV4Limits.maxTitles)")
            }

            return try BackupV4Document(exportedAt: exportedAt, movies: movies, series: series, lists: lists).validatedGraph()
        }

        mutating func parseLists() throws -> [BackupV4List] {
            try expect(UInt8(ascii: "["), "'['")
            var result: [BackupV4List] = []
            skipWhitespace()
            if peek() == UInt8(ascii: "]") { index += 1; return result }
            while true {
                guard result.count < BackupV4Limits.maxLists else { throw BackupV4Error.limitExceeded("lists") }
                try Task.checkCancellation()
                try expect(UInt8(ascii: "{"), "'{'")
                var seen = Set<ExactText>()
                var id: String?
                var name: String?
                var items: [BackupV4ListItem]?
                skipWhitespace()
                if peek() == UInt8(ascii: "}") { index += 1 }
                else {
                    while true {
                        let key = try parseKey(seen: &seen)
                        try expect(UInt8(ascii: ":"), "':'")
                        switch key {
                        case "id": id = try parseString(maxUTF16: 36)
                        case "name": name = try parseString(maxUTF16: 120)
                        case "items": items = try parseListItems()
                        default:
                            var nodes = 0
                            try skipUnknownValue(depth: 0, nodes: &nodes)
                        }
                        skipWhitespace()
                        let next = advance()
                        if next == UInt8(ascii: ",") { continue }
                        if next == UInt8(ascii: "}") { break }
                        throw BackupV4Error.malformedJSON("list object")
                    }
                }
                guard let id, let name, let items else { throw BackupV4Error.invalidStructure("list fields") }
                result.append(.init(id: id, name: name, items: items))
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { return result }
                throw BackupV4Error.malformedJSON("lists array")
            }
        }

        mutating func parseListItems() throws -> [BackupV4ListItem] {
            try expect(UInt8(ascii: "["), "'['")
            var result: [BackupV4ListItem] = []
            skipWhitespace()
            if peek() == UInt8(ascii: "]") { index += 1; return result }
            while true {
                guard result.count < BackupV4Limits.maxListItems,
                      totalListItems < BackupV4Limits.maxTotalListItems else {
                    throw BackupV4Error.limitExceeded("list items")
                }
                try expect(UInt8(ascii: "{"), "'{'")
                var seen = Set<ExactText>()
                var kind: MediaKind?
                var id: Int64?
                skipWhitespace()
                if peek() == UInt8(ascii: "}") { index += 1 }
                else {
                    while true {
                        let key = try parseKey(seen: &seen)
                        try expect(UInt8(ascii: ":"), "':'")
                        switch key {
                        case "type":
                            let raw = try parseString(maxUTF16: 6)
                            guard let value = MediaKind(portableName: raw) else {
                                throw BackupV4Error.invalidStructure("list item type")
                            }
                            kind = value
                        case "tmdbId": id = try parseTMDBID()
                        default:
                            var nodes = 0
                            try skipUnknownValue(depth: 0, nodes: &nodes)
                        }
                        skipWhitespace()
                        let next = advance()
                        if next == UInt8(ascii: ",") { continue }
                        if next == UInt8(ascii: "}") { break }
                        throw BackupV4Error.malformedJSON("list item object")
                    }
                }
                guard let kind, let id else { throw BackupV4Error.invalidStructure("list item fields") }
                result.append(.init(kind: kind, tmdbId: id))
                totalListItems += 1
                skipWhitespace()
                let next = advance()
                if next == UInt8(ascii: ",") { continue }
                if next == UInt8(ascii: "]") { return result }
                throw BackupV4Error.malformedJSON("list items array")
            }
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
                guard totalTitles < BackupV4Limits.maxTitles else { throw BackupV4Error.limitExceeded("titles") }
                totalTitles += 1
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
            var seen = Set<ExactText>()
            var tmdbId: Int64?
            var title: String?
            var tmdbAliases: [Int64] = []
            var year: Int?
            var releaseDate: CivilDate?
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
                    case "releaseDate":
                        releaseDate = try BackupV4DateCodec.parseCivilDate(parseString(maxUTF16: 10))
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
                    case "completedAt", "abandoned", "watchedEpisodes":
                        throw BackupV4Error.invalidStructure("series field in movie")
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

            return BackupV4Movie(
                tmdbId: tmdbId,
                title: title,
                tmdbAliases: tmdbAliases,
                releaseDate: releaseDate,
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
                guard totalTitles < BackupV4Limits.maxTitles else { throw BackupV4Error.limitExceeded("titles") }
                totalTitles += 1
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
            var seen = Set<ExactText>()
            var tmdbId: Int64?
            var title: String?
            var tmdbAliases: [Int64] = []
            var year: Int?
            var releaseDate: CivilDate?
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
                    case "releaseDate":
                        releaseDate = try BackupV4DateCodec.parseCivilDate(parseString(maxUTF16: 10))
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
                    case "watchedAt":
                        throw BackupV4Error.invalidStructure("movie field in series")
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

            return BackupV4Series(
                tmdbId: tmdbId,
                title: title,
                tmdbAliases: tmdbAliases,
                releaseDate: releaseDate,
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
                guard totalEpisodes < BackupV4Limits.maxWatchedEpisodes else {
                    throw BackupV4Error.limitExceeded("watchedEpisodes > \(BackupV4Limits.maxWatchedEpisodes)")
                }
                let ep = try parseWatchedEpisode()
                totalEpisodes += 1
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
            var seen = Set<ExactText>()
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
            var seen = Set<ExactText>()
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

        mutating func parseKey(seen: inout Set<ExactText>) throws -> String {
            skipWhitespace()
            guard seen.count < BackupV4Limits.maxObjectProperties else {
                throw BackupV4Error.limitExceeded("object properties > \(BackupV4Limits.maxObjectProperties)")
            }
            let key = try parseString(maxUTF16: BackupV4Limits.maxKeyLength)
            guard seen.insert(ExactText(key)).inserted else {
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
                var seen = Set<ExactText>()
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
