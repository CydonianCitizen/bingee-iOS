import Foundation
import Darwin

struct WidgetTarget: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case movie, series }

    let kind: Kind
    let mediaID: Int64
    var episodeID: Int64? = nil

    var isValid: Bool {
        mediaID > 0 && (episodeID.map { kind == .series && $0 > 0 } ?? true)
    }
}

struct WidgetRoute: Equatable, Sendable {
    static let scheme = "bingee-widget"
    static let home = URL(string: "bingee-widget://open/v1/home")!

    let generation: Int64
    let target: WidgetTarget

    var url: URL {
        let path = "/v1/\(generation)/tmdb/\(target.kind.rawValue)/\(target.mediaID)"
        let episode = target.episodeID.map { "/episode/\($0)" } ?? ""
        return URL(string: "\(Self.scheme)://open\(path)\(episode)")!
    }

    init(generation: Int64, target: WidgetTarget) {
        self.generation = generation
        self.target = target
    }

    init?(_ url: URL) {
        guard url.absoluteString.utf8.count <= 128, url.scheme == Self.scheme, url.host == "open" else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 5 || parts.count == 7, parts[0] == "v1", parts[2] == "tmdb",
              let generation = Int64(parts[1]), generation >= 0, generation.isMultiple(of: 2),
              let kind = WidgetTarget.Kind(rawValue: String(parts[3])), let mediaID = Int64(parts[4]) else { return nil }
        var target = WidgetTarget(kind: kind, mediaID: mediaID)
        if parts.count == 7 {
            guard parts[5] == "episode", let episode = Int64(parts[6]) else { return nil }
            target.episodeID = episode
        }
        guard target.isValid else { return nil }
        self.init(generation: generation, target: target)
        guard self.url.absoluteString == url.absoluteString else { return nil }
    }
}

struct WidgetProjection: Codable, Equatable, Sendable {
    static let kind = "ContinueWatchingWidget"
    static let artworkLimit = 48 * 1024
    static let artworkPixels = 240

    struct Watching: Codable, Equatable, Sendable {
        let target: WidgetTarget
        let title: String
        let season: Int32
        let episode: Int32
        let episodeTitle: String?
        var posterJPEG: Data?
    }

    struct Release: Codable, Equatable, Sendable {
        let target: WidgetTarget
        let title: String
        let day: Int64
        let season: Int32?
        let episode: Int32?

        var civilDate: Date { Date(timeIntervalSince1970: Double(day) * 86_400) }
    }

    struct Content: Codable, Equatable, Sendable {
        let civilDay: Int64
        let zoneID: String
        let language: String
        let hideSpoilers: Bool
        var watching: Watching?
        let releases: [Release]
        // Absent from files published by earlier builds.
        var dateFormat: AppDateFormat?

        var locale: Locale { Locale(identifier: language) }
    }

    var version = 1
    let generation: Int64
    let revision: Int64
    let publishedAt: Date
    var content: Content

    var isValid: Bool {
        guard version == 1, generation >= 0, generation.isMultiple(of: 2), revision >= 0,
              publishedAt.timeIntervalSince1970.isFinite,
              let zone = TimeZone(identifier: content.zoneID),
              Self.civilDay(at: publishedAt, zone: zone) == Double(content.civilDay),
              expiration != nil,
              ["en", "it"].contains(content.language), content.releases.count <= 2,
              (-365_243_219_162...365_241_780_471).contains(content.civilDay),
              content.releases.allSatisfy({ release in
                  release.target.isValid && release.title.utf8.count <= 2048 &&
                  (content.civilDay...365_241_780_471).contains(release.day) &&
                  (release.season ?? 0) >= 0 && (release.episode ?? 1) > 0
              }) else { return false }
        guard let watching = content.watching else { return true }
        return watching.target.isValid && watching.target.episodeID != nil &&
            watching.season > 0 && watching.episode > 0 &&
            watching.title.utf8.count <= 2048 && (watching.episodeTitle?.utf8.count ?? 0) <= 2048 &&
            (!content.hideSpoilers || watching.episodeTitle == nil) &&
            (watching.posterJPEG?.count ?? 0) <= Self.artworkLimit
    }

    static func civilDay(at date: Date, zone: TimeZone) -> Double {
        floor((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400)
    }

    var expiration: Date? {
        guard let zone = TimeZone(identifier: content.zoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.dateInterval(of: .day, for: publishedAt)?.end
    }

    /// The next episode does not depend on the day, so it stays valid until the next publication.
    /// Only releases already in the past on that day are left out.
    func projected(at date: Date, zone: TimeZone) -> Self? {
        guard date >= publishedAt else { return nil }
        let today = Self.civilDay(at: date, zone: zone)
        guard today.magnitude < 365_243_219_162 else { return nil }
        var copy = self
        copy.content = Content(civilDay: Int64(today), zoneID: zone.identifier, language: content.language,
                               hideSpoilers: content.hideSpoilers, watching: content.watching,
                               releases: content.releases.filter { Double($0.day) >= today },
                               dateFormat: content.dateFormat)
        return copy
    }

    /// The given instant followed by the next local midnights, ready before the device is locked.
    static func timelineDates(from now: Date, zone: TimeZone, days: Int = 7) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: now)
        return [now] + (1...days).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today).map(calendar.startOfDay)
        }
    }

    func isCurrent(at date: Date, zone: TimeZone) -> Bool {
        guard zone.identifier == content.zoneID, date >= publishedAt, let expiration else { return false }
        return date < expiration
    }
}

struct WidgetProjectionFile: Sendable {
    static let byteLimit = 80 * 1024
    let url: URL

    static func shared() -> Self? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "BingeeAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else {
            return nil
        }
        return Self(url: container.appendingPathComponent("bingee-widget-v1.json"))
    }

    var stagingURL: URL { url.appendingPathExtension("pending") }

    func read() -> WidgetProjection? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: Self.byteLimit + 1), bytes.count <= Self.byteLimit,
              let projection = try? JSONDecoder().decode(WidgetProjection.self, from: bytes),
              projection.isValid else { return nil }
        return projection
    }

    // Only the application calls these operations, serialized on its existing database writer.
    func publish(_ projection: WidgetProjection) throws {
        guard projection.isValid else { throw CocoaError(.fileWriteUnknown) }
        let data = try JSONEncoder().encode(projection)
        guard data.count <= Self.byteLimit else { throw CocoaError(.fileWriteOutOfSpace) }
        try remove(stagingURL)
        defer { try? remove(stagingURL) }
        try data.write(to: stagingURL, options: [.completeFileProtection, .withoutOverwriting])
        guard rename(stagingURL.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func cleanInterruptedPublication() throws { try remove(stagingURL) }

    func invalidate() throws {
        try remove(stagingURL)
        try remove(url)
    }

    private func remove(_ path: URL) throws {
        do { try FileManager.default.removeItem(at: path) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }
}
