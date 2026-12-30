#if DEBUG
import Foundation
import os

/// Deterministic URLProtocol stub for `#if DEBUG` Search UI tests.
/// Exercises real production `TMDBClient`, `TMDBSearchService`, `SearchController`, and GRDB persistence
/// with zero live network access and zero real credentials.
final class SearchUITestURLProtocol: URLProtocol, @unchecked Sendable {
    private static let page2Attempts = OSAllocatedUnfairLock<Int>(initialState: 0)

    private static let attempts = OSAllocatedUnfairLock(initialState: [String: Int]())

    private static let waitStart = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

    static let syntheticToken = "synthetic.m41uitest.token"

    static func makeSession() -> URLSession {
        page2Attempts.withLock { $0 = 0 }
        attempts.withLock { $0.removeAll() }
        waitStart.withLock { $0 = nil }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.protocolClasses = [SearchUITestURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let queryItems = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
        let query = (queryItems["query"] ?? "").lowercased()
        let page = Int(queryItems["page"] ?? "1") ?? 1
        let isItalian = queryItems["language"] == "it-IT"

        if components.path == "/3/authentication" {
            respond(url: url, statusCode: 200, json: #"{"success":true}"#)
            return
        }

        if ProcessInfo.processInfo.arguments.contains("-bingee-provider-wait-fixture"),
           components.path.hasPrefix("/3/movie/") || components.path.hasPrefix("/3/tv/") {
            // The first title requests ask for a two-day wait. Later ones, sent on confirmation, succeed.
            let start = Self.waitStart.withLock { start in
                start = start ?? .now
                return start!
            }
            if ContinuousClock.now - start < .seconds(2) {
                respond(url: url, statusCode: 429, json: "{}", headers: ["Retry-After": "172800"])
                return
            }
        }

        let attempt = Self.attempts.withLock { counts in
            counts[components.path, default: 0] += 1
            return counts[components.path, default: 0]
        }
        let parts = components.path.split(separator: "/")
        if parts.count >= 3, let id = Int(parts[2]), (1...7).contains(id),
           ProcessInfo.processInfo.arguments.contains("-bingee-home-fixture") {
            if id == 1 && attempt == 1 && parts.count == 3 { Thread.sleep(forTimeInterval: 8) }
            let titles = ["Northbound", "After the Tide", "Paper Satellites", "The Night Ferry",
                          "A Quiet Orbit", "Winter Letters", "Blue Hour"]
            if parts.count == 5 {
                respond(url: url, statusCode: attempt == 2 && id == 1 ? 503 : 200,
                        json: HomeFixture.seasonJSON(id))
            } else if id <= 2 {
                respond(url: url, statusCode: 200, json: #"{"id":\#(id),"name":"\#(titles[id-1])","seasons":[]}"#)
            } else {
                respond(url: url, statusCode: 200, json: #"{"id":\#(id),"title":"\#(titles[id-1])","release_date":"2026-12-16"}"#)
            }
            return
        }
        switch components.path {
        case "/3/movie/1399":
            if attempt > 1 {
                // Keep the native refresh indicator observable before the synthetic offline failure.
                Thread.sleep(forTimeInterval: 9)
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            respond(url: url, statusCode: 200, json: """
                {"id":1399,"title":"The Northern Passage","original_title":"Le Passage du Nord",
                 "overview":"An atmospheric voyage across frozen waters.","release_date":"2025-11-14",
                 "runtime":112,"status":"Released","genres":[{"id":12,"name":"Adventure"}],
                 "poster_path":"/northern_passage.jpg","backdrop_path":"/frozen_bay.jpg"}
                """)
            return
        case "/3/tv/1399":
            respond(url: url, statusCode: 200, json: """
                {"id":1399,"name":"Northbound Chronicles","original_name":"Nordwärts","status":"Returning Series",
                 "poster_path":"/northbound_tv.jpg","backdrop_path":"/tides.jpg","first_air_date":"2023-09-18",
                 "number_of_seasons":1,"number_of_episodes":2,
                 "seasons":[{"id":800,"season_number":1,"name":"First voyage","episode_count":2}]}
                """)
            return
        case "/3/tv/1399/season/1":
            if attempt == 1 {
                Thread.sleep(forTimeInterval: 8) // DEBUG fixture, URLProtocol worker only
                respond(url: url, statusCode: 429, json: "{}")
            } else {
                respond(url: url, statusCode: 200, json: """
                    {"id":800,"season_number":1,"name":"First voyage","episodes":[
                     {"id":801,"season_number":1,"episode_number":1,"name":"Departure","air_date":"2023-09-18"},
                     {"id":802,"season_number":1,"episode_number":2,"name":"Landfall","air_date":"2023-09-25"}]}
                    """)
            }
            return
        default: break
        }

        switch query {
        case "offline":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case "err401":
            respond(url: url, statusCode: 401, json: #"{"status_message":"Invalid API key"}"#)
            return
        case "err429":
            respond(url: url, statusCode: 429, json: #"{"status_message":"Rate limited"}"#)
            return
        case "err500":
            respond(url: url, statusCode: 500, json: #"{"status_message":"Server error"}"#)
            return
        case "empty":
            respond(url: url, statusCode: 200, json: #"{"page":1,"total_pages":0,"total_results":0,"results":[]}"#)
            return
        default:
            break
        }

        if components.path == "/3/search/movie" || components.path == "/3/discover/movie" {
            if page == 1 {
                let firstTitle = isItalian ? "Il Passaggio del Nord" : "The Northern Passage"
                let json = """
                {
                  "page": 1,
                  "total_pages": 2,
                  "total_results": 4,
                  "results": [
                    {
                      "id": 1399,
                      "title": "\(firstTitle)",
                      "original_title": "Le Passage du Nord",
                      "overview": "An atmospheric voyage across frozen waters.",
                      "poster_path": "/northern_passage.jpg",
                      "release_date": "2025-11-14",
                      "genre_ids": [18, 12]
                    },
                    {
                      "id": 438631,
                      "title": "Dune",
                      "original_title": "Dune",
                      "overview": "Paul Atreides unites with the Fremen on Arrakis.",
                      "poster_path": "/dune_2021.jpg",
                      "release_date": "2021-10-22",
                      "genre_ids": [878, 12]
                    },
                    {
                      "id": 693134,
                      "title": "",
                      "original_title": "Dune: Part Two",
                      "overview": "Paul Atreides journeys through the desert to shape the future.",
                      "poster_path": "/dune_part_two.jpg",
                      "release_date": "2024-03-01",
                      "genre_ids": [878]
                    }
                  ]
                }
                """
                respond(url: url, statusCode: 200, json: json)
            } else {
                if query == "pagerr" {
                    let attempt = Self.page2Attempts.withLock { value -> Int in
                        value += 1
                        return value
                    }
                    if attempt == 1 {
                        respond(url: url, statusCode: 503, json: #"{"status_message":"Temporarily unavailable"}"#)
                        return
                    }
                }
                let json = """
                {
                  "page": 2,
                  "total_pages": 2,
                  "total_results": 4,
                  "results": [
                    {
                      "id": 438631,
                      "title": "Dune",
                      "original_title": "Dune",
                      "overview": "Duplicate entry across pages to verify deduplication.",
                      "poster_path": "/dune_2021.jpg",
                      "release_date": "2021-10-22"
                    },
                    {
                      "id": 700001,
                      "title": "Solaris Station",
                      "original_title": "Solaris Station",
                      "overview": "Deep-space observers investigate a silent ocean planet.",
                      "poster_path": "/solaris_station.jpg",
                      "release_date": "2026-04-10"
                    }
                  ]
                }
                """
                respond(url: url, statusCode: 200, json: json)
            }
            return
        }

        if components.path == "/3/search/tv" || components.path == "/3/discover/tv" {
            let seriesTitle = isItalian ? "Cronache del Nord" : "Northbound Chronicles"
            let json = """
            {
              "page": 1,
              "total_pages": 1,
              "total_results": 2,
              "results": [
                {
                  "id": 1399,
                  "name": "\(seriesTitle)",
                  "original_name": "Nordwärts",
                  "overview": "A coastal research crew charts shifting northern currents.",
                  "poster_path": "/northbound_tv.jpg",
                  "first_air_date": "2023-09-18",
                  "genre_ids": [18, 9648]
                },
                {
                  "id": 90210,
                  "name": "Dune: Prophecy",
                  "original_name": "Dune: Prophecy",
                  "overview": "Ten thousand years before Paul Atreides, two sisters shape the Bene Gesserit.",
                  "poster_path": "/dune_prophecy.jpg",
                  "first_air_date": "2024-11-17",
                  "genre_ids": [10765, 18]
                }
              ]
            }
            """
            respond(url: url, statusCode: 200, json: json)
            return
        }

        respond(url: url, statusCode: 404, json: #"{"status_message":"Not found"}"#)
    }

    override func stopLoading() {}

    private func respond(url: URL, statusCode: Int, json: String, headers: [String: String] = [:]) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers.merging(["Content-Type": "application/json"]) { $1 }
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif

#if DEBUG
import UIKit

/// Synthetic travel prints, generated locally with a stable palette per filename.
enum ArtworkFixture {
    static func data(_ url: URL) -> Data {
        let seed = url.lastPathComponent.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 360, height: 540)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
            let context = renderer.cgContext
            let hue = CGFloat(seed % 100) / 100
            func color(_ offset: CGFloat, _ brightness: CGFloat) -> CGColor {
                UIColor(hue: (hue + offset).truncatingRemainder(dividingBy: 1),
                        saturation: 0.64, brightness: brightness, alpha: 1).cgColor
            }
            let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [color(0, 0.55), color(0.13, 1)] as CFArray, locations: nil)!
            context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 380), options: .drawsAfterEndLocation)
            context.setFillColor(UIColor(red: 1, green: 0.91, blue: 0.68, alpha: 1).cgColor)
            context.fillEllipse(in: CGRect(x: 30 + seed % 140, y: 92, width: 160, height: 160))
            for layer in 0...5 {
                context.setFillColor(color(0.95, 0.67 - CGFloat(layer) * 0.1))
                context.move(to: CGPoint(x: 0, y: 540))
                for x in stride(from: 0, through: 360, by: 6) {
                    let phase = Double(seed + layer * 19) + Double(x) / 77
                    let y = Double(242 + layer * 42) + 52 * sin(phase) + 12 * cos(phase * 4)
                    context.addLine(to: CGPoint(x: CGFloat(x), y: y))
                }
                context.addLine(to: CGPoint(x: 360, y: 540))
                context.fillPath()
            }
        }
    }
}
#endif
