import Foundation
import CryptoKit
import ImageIO

struct ArtworkRequest: Hashable, Sendable {
    let url: URL
    let pixels: Int

    init?(_ value: ExactText?, size: TMDBArtworkSize, pixels: Int, hidden: Bool = false) {
        guard !hidden, case .retained(let source) = TMDBArtworkPolicy.evaluate(value),
              let file = source.string.split(separator: "/").last,
              let target = TMDBArtworkURLBuilder.build(path: "/" + file, size: size),
              let url = URL(string: target.string) else { return nil }
        self.url = url
        self.pixels = ((min(1024, max(1, pixels)) + 63) / 64) * 64
    }

    var filename: String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

final class ArtworkTransport: NSObject, URLSessionTaskDelegate {
    static let byteLimit = 4 * 1024 * 1024
    private let session: URLSession

    override init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    static func request(_ url: URL) throws -> URLRequest {
        guard case .retained = TMDBArtworkPolicy.evaluate(ExactText(url.absoluteString)) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        return request
    }

    func fetch(_ url: URL) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: Self.request(url), delegate: self)
        defer { bytes.task.cancel() }
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Self.byteLimit else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
            if data.count.isMultiple(of: 16384) { try Task.checkCancellation() }
            data.append(byte)
        }
        return data
    }
}

actor ArtworkService {
    static let didCacheArtwork = Notification.Name("Bingee.didCacheArtwork")
    typealias Fetch = @Sendable (URL) async throws -> Data
    static let shared: ArtworkService = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-bingee-ui-testing") {
            return ArtworkService(directory: nil, fetch: { ArtworkFixture.data($0) })
        }
        #endif
        return ArtworkService(directory: URL.cachesDirectory.appending(path: "TMDBArtwork"))
    }()

    private struct Job {
        var largest: ArtworkRequest
        var consumers: [UUID: CheckedContinuation<CGImage?, Never>] = [:]
        var task: Task<Void, Never>?
    }
    private var jobs: [ArtworkRequest: Job] = [:]
    private var queue: [ArtworkRequest] = []
    private var active = 0
    private var memory: [(ArtworkRequest, CGImage)] = []
    private(set) var cost = 0
    private let memoryLimit: Int
    private let diskLimit: Int
    private let directory: URL?
    private let fetch: Fetch

    init(directory: URL?, memoryLimit: Int = 24 << 20, diskLimit: Int = 96 << 20,
         fetch: @escaping Fetch = ArtworkTransport().fetch) {
        self.directory = directory
        self.memoryLimit = memoryLimit
        self.diskLimit = diskLimit
        self.fetch = fetch
    }

    func image(_ request: ArtworkRequest) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let index = memory.firstIndex(where: { $0.0.url == request.url && $0.0.pixels >= request.pixels }) {
            memory.append(memory.remove(at: index))
            return memory.last?.1
        }
        // URL identifies encoded bytes. Concurrent views share one decode sized for the largest consumer.
        let key = jobs.keys.first { $0.url == request.url } ?? request
        let id = UUID()
        let result: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                guard jobs.count < 128 || jobs[key] != nil,
                      (jobs[key]?.consumers.count ?? 0) < 128 else { return waiter.resume(returning: nil) }
                if jobs[key] == nil {
                    queue.append(key)
                    jobs[key] = Job(largest: request)
                }
                if let current = jobs[key]?.largest, current.pixels < request.pixels {
                    jobs[key]?.largest = request
                }
                jobs[key]?.consumers[id] = waiter
                schedule()
            }
        } onCancel: {
            Task { await self.cancel(key, id) }
        }
        return Task.isCancelled ? nil : result
    }

    private func cancel(_ key: ArtworkRequest, _ id: UUID) {
        guard let waiter = jobs[key]?.consumers.removeValue(forKey: id) else { return }
        waiter.resume(returning: nil)
        if jobs[key]?.consumers.isEmpty == true {
            jobs.removeValue(forKey: key)?.task?.cancel()
            queue.removeAll { $0 == key }
        }
    }

    private func schedule() {
        while active < 4, !queue.isEmpty {
            let key = queue.removeFirst()
            active += 1
            jobs[key]?.task = Task {
                let image = await load(key)
                active -= 1
                defer { schedule() }
                // A cancelled worker may have a replacement under the same key.
                guard !Task.isCancelled else { return }
                if let image, let largest = jobs[key]?.largest {
                    let bytes = image.bytesPerRow * image.height
                    if bytes <= memoryLimit {
                        while cost + bytes > memoryLimit || memory.count >= 256 {
                            let old = memory.removeFirst().1
                            cost -= old.bytesPerRow * old.height
                        }
                        memory.append((largest, image))
                        cost += bytes
                    }
                }
                jobs.removeValue(forKey: key)?.consumers.values.forEach { $0.resume(returning: image) }
            }
        }
    }

    private var diskFiles: [(url: URL, size: Int)]?
    private(set) var directoryScans = 0

    func cachedImage(_ key: ArtworkRequest, pixels: Int) -> CGImage? {
        guard !Task.isCancelled, let file = directory?.appending(path: key.filename),
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let data = try? handle.read(upToCount: ArtworkTransport.byteLimit + 1)
        guard !Task.isCancelled else { return nil }
        if let data, let image = Self.decode(data, pixels: pixels) { return image }
        try? FileManager.default.removeItem(at: file)
        diskFiles = nil
        return nil
    }

    private func load(_ key: ArtworkRequest) async -> CGImage? {
        let file = directory?.appending(path: key.filename)
        if let image = cachedImage(key, pixels: jobs[key]?.largest.pixels ?? key.pixels) { return image }
        guard !Task.isCancelled, let data = try? await fetch(key.url), !Task.isCancelled,
              let image = Self.decode(data, pixels: jobs[key]?.largest.pixels ?? key.pixels) else { return nil }
        if let file, (try? publish(data, to: file)) != nil {
            NotificationCenter.default.post(name: Self.didCacheArtwork, object: nil)
        }
        return image
    }

    // Serialized FIFO by publication date. Reserve space before the atomic rename.
    private func publish(_ data: Data, to file: URL) throws {
        guard let directory, data.count <= diskLimit else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if diskFiles == nil {
            directoryScans += 1
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
            diskFiles = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
                .map { ($0, try $0.resourceValues(forKeys: keys)) }
                .sorted { ($0.1.contentModificationDate ?? .distantPast) < ($1.1.contentModificationDate ?? .distantPast) }
                .map { ($0.0, $0.1.fileSize ?? diskLimit) }
        }
        guard var files = diskFiles else { return }
        diskFiles = nil
        files.removeAll { $0.url == file }
        var total = data.count + files.reduce(0) { $0 + $1.size }
        while total > diskLimit || files.count >= 1024 {
            let oldest = files.removeFirst()
            do { try fm.removeItem(at: oldest.url) }
            catch CocoaError.fileNoSuchFile { /* System cache purge. */ }
            total -= oldest.size
        }
        try Task.checkCancellation()
        try data.write(to: file, options: .atomic)
        files.append((file, data.count))
        diskFiles = files
    }

    static func decode(_ data: Data, pixels: Int) -> CGImage? {
        guard data.count <= ArtworkTransport.byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png", "org.webmproject.webp"].contains(type),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 8192, h <= 8192, w * h <= 8_000_000 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(pixels, max(w, h))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return image
    }
}
