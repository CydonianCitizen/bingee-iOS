#if DEBUG
import Foundation
import UIKit
import Testing
import os
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct ArtworkM42Tests {
    private func key(_ name: String = "print") -> ArtworkRequest {
        ArtworkRequest(ExactText("https://image.tmdb.org/t/p/w500/\(name).png"), size: .w342, pixels: 120)!
    }

    @Test func fullCacheWrites() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        for i in 0..<1024 { try Data([1]).write(to: directory.appending(path: String(i))) }
        let data = ArtworkFixture.data(key().url)
        let service = ArtworkService(directory: directory, fetch: { _ in data })
        let start = ContinuousClock.now
        for i in 0..<8 { #expect(await service.image(key("full-\(i)")) != nil) }
        print("Full cache writes", start.duration(to: .now))
        #expect(await service.directoryScans == 1)
        #expect(try fm.contentsOfDirectory(atPath: directory.path).count == 1024)
    }

    @Test func allowlistSpoilersRedirectsAndPrivacy() async throws {
        let valid = "https://image.tmdb.org/t/p/w500/print.png"
        for size in TMDBArtworkSize.allCases {
            let item = try #require(ArtworkRequest(ExactText(valid), size: size, pixels: 30))
            #expect(item.url.path == "/t/p/\(size.rawValue)/print.png")
        }
        #expect(ArtworkRequest(ExactText(valid), size: .w300, pixels: 20, hidden: true) == nil)
        for bad in ["http://image.tmdb.org/t/p/w342/a.jpg", valid + "?auth=1", valid + "#a",
                    "https://image.tmdb.org.evil.test/t/p/w342/a.png", "https://image.tmdb.org/t/p/original/a.png",
                    "https://image.tmdb.org/t/p/w342/../a.jpg", "https://image.tmdb.org/t/p/w342/%2Fa.png"] {
            #expect(ArtworkRequest(ExactText(bad), size: .w300, pixels: 20) == nil)
        }
        let request = try ArtworkTransport.request(key().url)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!request.httpShouldHandleCookies)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let redirect = HTTPURLResponse(url: key().url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        for url in [key().url, URL(string: "https://example.org/a.png")!] {
            let next = await ArtworkTransport().urlSession(session, task: session.dataTask(with: request),
                willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: url))
            #expect(next == nil)
        }
    }

    @Test func downsamplingAndLimits() throws {
        let image = try #require(ArtworkService.decode(ArtworkFixture.data(key().url), pixels: 128))
        #expect(image.height == 128)
        #expect(ArtworkService.decode(Data(repeating: 1, count: ArtworkTransport.byteLimit + 1), pixels: 128) == nil)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 8193, height: 2), format: format).pngData { _ in }
        #expect(ArtworkService.decode(wide, pixels: 128) == nil)
    }

    @Test func sharedReaderEvictsOversizedAndCorruptArtwork() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = ArtworkService(directory: dir)
        let file = dir.appending(path: key().filename)
        for bytes in [Data([0]), Data(count: ArtworkTransport.byteLimit + 1)] {
            try bytes.write(to: file)
            #expect(await service.cachedImage(key(), pixels: 128) == nil)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
        try ArtworkFixture.data(key().url).write(to: file)
        #expect(await service.cachedImage(key(), pixels: 128)?.height == 128)
    }

    @Test func diskOfflineEvictionCorruptionAndPurge() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let data = ArtworkFixture.data(key().url)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = ArtworkService(directory: dir, memoryLimit: 0, diskLimit: data.count) { _ in
            calls.withLock { $0 += 1 }
            return data
        }
        let offline = ArtworkService(directory: dir, memoryLimit: 0) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await service.image(key()) != nil)
        #expect(await service.cost == 0)
        #expect(await offline.image(key()) != nil)
        #expect(await service.image(key("other")) != nil)
        #expect(await offline.image(key()) == nil)
        try Data([0,1]).write(to: dir.appending(path: key("other").filename))
        #expect(await service.image(key("other")) != nil)
        try fm.removeItem(at: dir)
        #expect(await service.image(key()) != nil)
        #expect(calls.withLock { $0 } == 4)
    }

    @Test func coalescingMemoryEvictionAndConsumerCancellation() async throws {
        let data = ArtworkFixture.data(key().url)
        let sample = try #require(ArtworkService.decode(data, pixels: 128))
        let budget = sample.bytesPerRow * sample.height
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let service = ArtworkService(directory: nil, memoryLimit: budget) { _ in
            calls.withLock { $0 += 1 }
            try await Task.sleep(for: .milliseconds(80))
            return data
        }
        let first = Task { await service.image(key()) }
        let second = Task { await service.image(key()) }
        while calls.withLock({ $0 }) == 0 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(10))
        first.cancel()
        #expect(await first.value == nil)
        #expect(await second.value != nil)
        #expect(await service.image(key()) != nil)
        #expect(calls.withLock { $0 } == 1)
        _ = await service.image(key("other"))
        #expect(await service.cost == budget)
        _ = await service.image(key())
        #expect(calls.withLock { $0 } == 3)
    }

    @Test func simultaneousDownloadsAreBounded() async {
        let counts = OSAllocatedUnfairLock(initialState: (active: 0, peak: 0))
        let service = ArtworkService(directory: nil) { _ in
            counts.withLock {
                $0.active += 1
                $0.peak = max($0.peak, $0.active)
            }
            defer { counts.withLock { $0.active -= 1 } }
            try await Task.sleep(for: .milliseconds(50))
            return Data()
        }
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<12 {
                let item = key("bounded-\(index)")
                group.addTask { _ = await service.image(item) }
            }
        }
        #expect(counts.withLock { $0.peak } == 4)
    }

    @Test func lastConsumerCancelsAndLateWorkerCannotReplaceNewImage() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let service = ArtworkService(directory: nil) { url in
            let count = calls.withLock { $0 += 1; return $0 }
            if count == 1 {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { cancelled.withLock { $0 = true } }
                return Data()
            }
            return ArtworkFixture.data(url)
        }
        let old = Task { await service.image(key()) }
        while calls.withLock({ $0 }) == 0 { await Task.yield() }
        old.cancel()
        #expect(await old.value == nil)
        #expect(await service.image(key()) != nil)
        #expect(cancelled.withLock { $0 })
    }
}
#endif
