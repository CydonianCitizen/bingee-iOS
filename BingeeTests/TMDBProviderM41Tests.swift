import Foundation
import os
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
struct TMDBProviderM41Tests {
    private static let syntheticToken = "header.payload.signature"

    final class StubProtocol: URLProtocol {
        typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
        static let routeHeader = "X-Bingee-M41-Route"
        static let handlers = OSAllocatedUnfairLock<[String: Handler]>(initialState: [:])

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let id = request.value(forHTTPHeaderField: Self.routeHeader),
                  let handler = Self.handlers.withLock({ $0[id] })
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    struct StubSession {
        private let id: String
        let session: URLSession

        init(_ handler: @escaping StubProtocol.Handler) {
            let route = UUID().uuidString
            self.id = route
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            config.httpAdditionalHeaders = [StubProtocol.routeHeader: route]
            StubProtocol.handlers.withLock { $0[route] = handler }
            self.session = URLSession(configuration: config)
        }

        func close() {
            StubProtocol.handlers.withLock { $0[id] = nil }
            session.invalidateAndCancel()
        }
    }

    private func ok(_ request: URLRequest, _ json: String, statusCode: Int = 200) -> (HTTPURLResponse, Data) {
        (
            HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!,
            Data(json.utf8)
        )
    }

    private func queryDict(_ request: URLRequest) -> [String: String] {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
    }

    private func mediaRef(_ kind: MediaKind, _ id: String) throws -> MediaReference {
        MediaReference(kind: kind, identifier: try #require(ExternalIdentifier(provider: .tmdb, literal: id)))
    }

    @Test func endpointConstructionAndLanguageParametersAcrossAllSevenAdapters() async throws {
        let observedRequests = OSAllocatedUnfairLock<[(path: String, query: [String: String], auth: String?, method: String?)]>(initialState: [])

        let stub = StubSession { request in
            let path = request.url?.path ?? ""
            let query = self.queryDict(request)
            observedRequests.withLock {
                $0.append((path, query, request.value(forHTTPHeaderField: "Authorization"), request.httpMethod))
            }
            #expect(request.url?.scheme == "https")
            #expect(request.url?.host == "api.themoviedb.org")
            #expect(request.httpBody == nil)

            switch path {
            case "/3/search/movie", "/3/discover/movie":
                return self.ok(request, #"{"page":1,"total_pages":1,"total_results":0,"results":[]}"#)
            case "/3/search/tv", "/3/discover/tv":
                return self.ok(request, #"{"page":1,"total_pages":1,"total_results":0,"results":[]}"#)
            case "/3/movie/438631":
                return self.ok(request, #"{"id":438631,"title":"Dune"}"#)
            case "/3/tv/1399":
                return self.ok(request, #"{"id":1399,"name":"Game of Thrones"}"#)
            case "/3/tv/1399/season/0":
                return self.ok(request, #"{"id":3627,"season_number":0,"name":"Specials","episodes":[]}"#)
            default:
                return self.ok(request, #"{}"#, statusCode: 404)
            }
        }
        defer { stub.close() }

        // Accepts both https://api.themoviedb.org/ and https://api.themoviedb.org/3
        let rootClient = TMDBClient(session: stub.session, baseURL: try #require(URL(string: "https://api.themoviedb.org/")))
        let v3Client = TMDBClient(session: stub.session, baseURL: try #require(URL(string: "https://api.themoviedb.org/3")))

        _ = try await rootClient.searchMovies(
            query: "  Dune  ",
            language: .english,
            page: 2,
            primaryReleaseYear: 2021,
            token: Self.syntheticToken
        )
        _ = try await v3Client.searchTVSeries(
            query: "  Northbound ",
            language: .italian,
            page: 999, // clamped to 500
            firstAirDateYear: 2023,
            token: Self.syntheticToken
        )
        _ = try await rootClient.discoverMovies(language: .english, page: 0, token: Self.syntheticToken) // clamped to 1
        _ = try await v3Client.discoverTVSeries(language: .italian, page: 1, token: Self.syntheticToken)
        _ = try await rootClient.fetchMovieDetails(reference: try mediaRef(.movie, "438631"), language: .english, token: Self.syntheticToken)
        _ = try await v3Client.fetchSeriesDetails(reference: try mediaRef(.tvSeries, "1399"), language: .italian, token: Self.syntheticToken)
        _ = try await rootClient.fetchSeasonDetails(
            series: try mediaRef(.tvSeries, "1399"),
            seasonNumber: try #require(SeasonNumber(0)),
            language: .english,
            token: Self.syntheticToken
        )

        let captured = observedRequests.withLock { $0 }
        #expect(captured.count == 7)
        for req in captured {
            #expect(req.method == "GET")
            #expect(req.auth == "Bearer \(Self.syntheticToken)")
        }

        #expect(captured[0].path == "/3/search/movie")
        #expect(captured[0].query == [
            "query": "Dune",
            "include_adult": "false",
            "language": "en-US",
            "page": "2",
            "primary_release_year": "2021"
        ])

        #expect(captured[1].path == "/3/search/tv")
        #expect(captured[1].query == [
            "query": "Northbound",
            "include_adult": "false",
            "language": "it-IT",
            "page": "500",
            "first_air_date_year": "2023"
        ])

        #expect(captured[2].path == "/3/discover/movie")
        #expect(captured[2].query == [
            "include_adult": "false",
            "sort_by": "popularity.desc",
            "vote_count.gte": "10",
            "language": "en-US",
            "page": "1"
        ])

        #expect(captured[3].path == "/3/discover/tv")
        #expect(captured[3].query == [
            "include_adult": "false",
            "sort_by": "popularity.desc",
            "vote_count.gte": "5",
            "language": "it-IT",
            "page": "1"
        ])

        #expect(captured[4].path == "/3/movie/438631")
        #expect(captured[4].query == ["language": "en-US"])

        #expect(captured[5].path == "/3/tv/1399")
        #expect(captured[5].query == ["language": "it-IT"])

        #expect(captured[6].path == "/3/tv/1399/season/0")
        #expect(captured[6].query == ["language": "en-US"])

        // Reject untrusted subpath on approved host.
        let evilPathClient = TMDBClient(session: stub.session, baseURL: try #require(URL(string: "https://api.themoviedb.org/evil")))
        await #expect(throws: BingeeError.invalidRemoteResponse) {
            _ = try await evilPathClient.discoverMovies(language: .english, token: Self.syntheticToken)
        }
    }

    @Test func mapsMoviesSeriesOriginalTitleFallbackOptionalMetadataAndArtworkPolicy() async throws {
        let stub = StubSession { request in
            switch request.url?.path {
            case "/3/search/movie":
                let json = """
                {
                  "page": 1,
                  "total_pages": 2,
                  "total_results": 5,
                  "results": [
                    {
                      "id": 129,
                      "title": "La Città Incantata",
                      "original_title": "千と千尋の神隠し",
                      "overview": "  A young girl enters a spirit world.  ",
                      "poster_path": "/spirited_away.jpg",
                      "backdrop_path": "/bg_spirited.WEBP",
                      "release_date": "2001-07-20",
                      "original_language": "ja",
                      "genre_ids": [16, 14, 16, -1, 0]
                    },
                    {
                      "id": 200,
                      "title": "   ",
                      "original_title": "Fallback Original Movie",
                      "overview": "   ",
                      "poster_path": "/../traversal.jpg",
                      "backdrop_path": "/bad.svg",
                      "release_date": "not-a-date"
                    },
                    {
                      "id": 201,
                      "title": "Same Title",
                      "original_title": "Same Title",
                      "poster_path": "no-leading-slash.jpg",
                      "release_date": "2026-02-30"
                    },
                    {
                      "id": 0,
                      "title": "Invalid Zero ID"
                    },
                    {
                      "id": 202,
                      "title": "  ",
                      "original_title": ""
                    },
                    {
                      "id": 129,
                      "title": "Duplicate Movie 129"
                    }
                  ]
                }
                """
                return self.ok(request, json)

            case "/3/movie/129":
                let json = """
                {
                  "id": 129,
                  "title": "Spirited Away",
                  "original_title": "千と千尋の神隠し",
                  "overview": "Chihiro wanders into a world ruled by spirits.",
                  "poster_path": "/spirited.png",
                  "backdrop_path": "/backdrop.jpeg",
                  "release_date": "2001-07-20",
                  "runtime": 125,
                  "status": "Released",
                  "original_language": "ja",
                  "genres": [
                    {"id": 16, "name": "Animation"},
                    {"id": 0, "name": "Invalid Zero"},
                    {"id": 14, "name": "  "},
                    {"id": 14, "name": "Fantasy"},
                    {"id": 16, "name": "Animation Duplicate"}
                  ]
                }
                """
                return self.ok(request, json)

            case "/3/tv/129":
                let json = """
                {
                  "id": 129,
                  "name": "",
                  "original_name": "Original Series Name",
                  "overview": "A series sharing ID 129 with a movie.",
                  "poster_path": "/series_129.jpg",
                  "backdrop_path": "/series_bg.jpg?bad=1",
                  "first_air_date": "2024-05-01",
                  "status": "Returning Series",
                  "original_language": "en",
                  "number_of_seasons": 2,
                  "number_of_episodes": 16,
                  "genres": [{"id": 18, "name": "Drama"}],
                  "seasons": [
                    {
                      "id": 5000,
                      "season_number": 0,
                      "name": "Specials",
                      "episode_count": 1,
                      "air_date": "2024-04-01",
                      "poster_path": "/specials.jpg"
                    },
                    {
                      "id": 5001,
                      "season_number": 1,
                      "name": "Season 1",
                      "episode_count": 8,
                      "air_date": "invalid",
                      "poster_path": "/s1.webp"
                    }
                  ]
                }
                """
                return self.ok(request, json)

            default:
                return self.ok(request, #"{}"#, statusCode: 404)
            }
        }
        defer { stub.close() }

        let client = TMDBClient(session: stub.session)

        // Search movie mapping: valid items kept in order, deduplicated, invalid IDs/titles dropped, artwork filtered.
        let searchPage = try await client.searchMovies(query: "spirited", language: .italian, token: Self.syntheticToken)
        #expect(searchPage.results.count == 3)
        #expect(searchPage.results.map(\.reference.identifier.canonical.string) == ["129", "200", "201"])

        let first = searchPage.results[0]
        #expect(first.kind == .movie)
        #expect(first.title == ExactText("La Città Incantata"))
        #expect(first.originalTitle == ExactText("千と千尋の神隠し"))
        #expect(first.overview == ExactText("A young girl enters a spirit world."))
        #expect(first.posterURL == ExactText("https://image.tmdb.org/t/p/w500/spirited_away.jpg"))
        #expect(first.backdropURL == ExactText("https://image.tmdb.org/t/p/w780/bg_spirited.WEBP"))
        #expect(first.releaseDate == CivilDate(year: 2001, month: 7, day: 20))
        #expect(first.genreIDs == [16, 14])

        let fallback = searchPage.results[1]
        #expect(fallback.title == ExactText("Fallback Original Movie"))
        #expect(fallback.originalTitle == nil)
        #expect(fallback.overview == nil)
        #expect(fallback.posterURL == nil) // traversal rejected
        #expect(fallback.backdropURL == nil) // .svg rejected
        #expect(fallback.releaseDate == nil) // malformed date normalized to nil

        let sameTitle = searchPage.results[2]
        #expect(sameTitle.title == ExactText("Same Title"))
        #expect(sameTitle.originalTitle == nil) // identical original title omitted
        #expect(sameTitle.posterURL == nil) // missing leading slash rejected
        #expect(sameTitle.releaseDate == nil) // invalid Feb 30 normalized to nil

        // Movie details mapping
        let movieDetails = try await client.fetchMovieDetails(
            reference: try mediaRef(.movie, "129"),
            language: .english,
            token: Self.syntheticToken
        )
        #expect(movieDetails.reference.kind == .movie)
        #expect(movieDetails.metadata.runtime == RuntimeMinutes(125))
        #expect(movieDetails.productionStatus == .released)
        #expect(movieDetails.metadata.posterURL == ExactText("https://image.tmdb.org/t/p/w500/spirited.png"))
        #expect(movieDetails.backdropURL == ExactText("https://image.tmdb.org/t/p/w780/backdrop.jpeg"))
        #expect(movieDetails.metadata.genres.map(\.name.string) == ["Animation", "Fantasy"])
        #expect(movieDetails.metadata.genres.compactMap(\.identity?.id) == [16, 14])

        // Series details sharing ID 129: separate namespace, original-title fallback, nil runtime, typed status, seasons.
        let seriesDetails = try await client.fetchSeriesDetails(
            reference: try mediaRef(.tvSeries, "129"),
            language: .english,
            token: Self.syntheticToken
        )
        #expect(seriesDetails.reference.kind == .tvSeries)
        #expect(seriesDetails.reference != movieDetails.reference)
        #expect(seriesDetails.metadata.title == ExactText("Original Series Name"))
        #expect(seriesDetails.metadata.originalTitle == nil)
        #expect(seriesDetails.metadata.runtime == nil)
        #expect(seriesDetails.productionStatus == .returningSeries)
        #expect(seriesDetails.productionStatus.completionWording == .ongoingCaughtUp)
        #expect(seriesDetails.backdropURL == nil) // query string rejected by BACKUP-002
        #expect(seriesDetails.seasons.count == 2)
        #expect(seriesDetails.seasons[0].identity.number == SeasonNumber(0))
        #expect(seriesDetails.seasons[0].declaredEpisodeCount == 1)
        #expect(seriesDetails.seasons[1].identity.number == SeasonNumber(1))
        #expect(seriesDetails.seasons[1].metadata.airDate == nil)

        // Verify all typed production statuses.
        #expect(ProductionStatus(tmdbStatus: "Ended") == .ended)
        #expect(ProductionStatus(tmdbStatus: "Ended").completionWording == .endedSeries)
        #expect(ProductionStatus(tmdbStatus: "Cancelled") == .canceled)
        #expect(ProductionStatus(tmdbStatus: "Canceled").completionWording == .endedSeries)
        #expect(ProductionStatus(tmdbStatus: "Post Production") == .postProduction)
        #expect(ProductionStatus(tmdbStatus: "In Production") == .inProduction)
        #expect(ProductionStatus(tmdbStatus: "Planned") == .planned)
        #expect(ProductionStatus(tmdbStatus: "Pilot") == .pilot)
        #expect(ProductionStatus(tmdbStatus: "Rumored") == .rumored)
        #expect(ProductionStatus(tmdbStatus: "Something Unexpected") == .unknown)
        #expect(ProductionStatus(tmdbStatus: nil).completionWording == .neutral)
    }

    @Test func rejectsInvalidAndConflictingIdentitiesAcrossDetailEndpoints() async throws {
        let seriesRef = try mediaRef(.tvSeries, "500")
        let movieRef = try mediaRef(.movie, "500")
        let season1 = try #require(SeasonNumber(1))

        let badMoviePayloads = [
            #"{"id":999,"title":"Wrong Movie ID"}"#,
            #"{"id":0,"title":"Zero ID"}"#,
            #"{"id":500,"title":"  ","original_title":""}"#
        ]
        for payload in badMoviePayloads {
            let stub = StubSession { request in self.ok(request, payload) }
            defer { stub.close() }
            await #expect(throws: BingeeError.invalidRemoteResponse) {
                _ = try await TMDBClient(session: stub.session).fetchMovieDetails(
                    reference: movieRef,
                    language: .english,
                    token: Self.syntheticToken
                )
            }
        }

        let badSeriesPayloads = [
            #"{"id":999,"name":"Wrong Series ID"}"#,
            #"{"id":500,"name":"Dup Season Number","seasons":[{"id":1,"season_number":1},{"id":2,"season_number":1}]}"#,
            #"{"id":500,"name":"Dup Season ID","seasons":[{"id":1,"season_number":1},{"id":1,"season_number":2}]}"#,
            #"{"id":500,"name":"Negative Season","seasons":[{"id":1,"season_number":-1}]}"#,
            #"{"id":500,"name":"Zero Season ID","seasons":[{"id":0,"season_number":1}]}"#
        ]
        for payload in badSeriesPayloads {
            let stub = StubSession { request in self.ok(request, payload) }
            defer { stub.close() }
            await #expect(throws: BingeeError.invalidRemoteResponse) {
                _ = try await TMDBClient(session: stub.session).fetchSeriesDetails(
                    reference: seriesRef,
                    language: .english,
                    token: Self.syntheticToken
                )
            }
        }

        let badSeasonPayloads = [
            #"{"id":700,"season_number":2,"episodes":[]}"#, // mismatched season number
            #"{"id":0,"season_number":1,"episodes":[]}"#, // non-positive season ID
            #"{"id":700,"season_number":1,"episodes":[{"id":10,"season_number":2,"episode_number":1,"name":"Wrong Parent Season"}]}"#,
            #"{"id":700,"season_number":1,"episodes":[{"id":10,"season_number":1,"episode_number":0,"name":"Zero Ep"}]}"#,
            #"{"id":700,"season_number":1,"episodes":[{"id":10,"season_number":1,"episode_number":1,"name":"A"},{"id":10,"season_number":1,"episode_number":2,"name":"Dup ID"}]}"#,
            #"{"id":700,"season_number":1,"episodes":[{"id":10,"season_number":1,"episode_number":1,"name":"A"},{"id":11,"season_number":1,"episode_number":1,"name":"Dup Pos"}]}"#
        ]
        for payload in badSeasonPayloads {
            let stub = StubSession { request in self.ok(request, payload) }
            defer { stub.close() }
            await #expect(throws: BingeeError.invalidRemoteResponse) {
                _ = try await TMDBClient(session: stub.session).fetchSeasonDetails(
                    series: seriesRef,
                    seasonNumber: season1,
                    language: .english,
                    token: Self.syntheticToken
                )
            }
        }
    }

    @Test func preservesMissingNullAndEmptyEpisodeArrayDistinctionsThroughReconciliation() async throws {
        let seriesRef = try mediaRef(.tvSeries, "888")
        let s1 = try #require(SeasonNumber(1))
        let s2 = try #require(SeasonNumber(2))
        let s3 = try #require(SeasonNumber(3))

        let stub = StubSession { request in
            switch request.url?.path {
            case "/3/tv/888/season/1":
                // Missing "episodes" key entirely
                return self.ok(request, #"{"id":8881,"season_number":1,"name":"Season 1"}"#)
            case "/3/tv/888/season/2":
                // Explicit null "episodes"
                return self.ok(request, #"{"id":8882,"season_number":2,"name":"Season 2","episodes":null}"#)
            case "/3/tv/888/season/3":
                // Explicit empty array "episodes": []
                return self.ok(request, #"{"id":8883,"season_number":3,"name":"Season 3","episodes":[]}"#)
            default:
                return self.ok(request, #"{}"#, statusCode: 404)
            }
        }
        defer { stub.close() }

        let client = TMDBClient(session: stub.session)
        let missingDetails = try await client.fetchSeasonDetails(series: seriesRef, seasonNumber: s1, language: .english, token: Self.syntheticToken)
        let nullDetails = try await client.fetchSeasonDetails(series: seriesRef, seasonNumber: s2, language: .english, token: Self.syntheticToken)
        let emptyDetails = try await client.fetchSeasonDetails(series: seriesRef, seasonNumber: s3, language: .english, token: Self.syntheticToken)

        #expect(missingDetails.episodeList == .missing)
        #expect(nullDetails.episodeList == .nullValue)
        #expect(emptyDetails.episodeList == .present([]))
        #expect(missingDetails.toSeasonResponse(declaredCount: 0).episodes == nil)
        #expect(nullDetails.toSeasonResponse(declaredCount: 0).episodes == nil)
        #expect(emptyDetails.toSeasonResponse(declaredCount: 0).episodes?.isEmpty == true)

        // Prove end-to-end R-07 behavior through PersonalTrackingStore.reconcileMetadata!
        let db = try AppDatabase.makeDatabase(inMemory: true)
        defer { try? db.close() }
        let store = PersonalTrackingStore(database: db)
        let aliases = try #require(MediaAliases([seriesRef]))
        let metadata = try #require(
            MediaItem.PortableMetadata(aliases: aliases, title: ExactText("R-07 Series"))
        )
        _ = try await store.addToLibrary(metadata: metadata)
        let fence = try await db.captureFence(checkLanguage: true, checkRevision: true)
        _ = try await store.reconcileMetadata(
            metadata,
            seasons: [
                missingDetails.toSeasonResponse(declaredCount: 0),
                nullDetails.toSeasonResponse(declaredCount: 0),
                emptyDetails.toSeasonResponse(declaredCount: 0)
            ],
            expecting: fence
        )

        let p1 = try #require(try await store.seasonProgress(for: missingDetails.identity.reference))
        let p2 = try #require(try await store.seasonProgress(for: nullDetails.identity.reference))
        let p3 = try #require(try await store.seasonProgress(for: emptyDetails.identity.reference))

        #expect(p1.summary.coverageStatus == .unknown)
        #expect(!p1.summary.isKnownEmpty)
        #expect(p2.summary.coverageStatus == .unknown)
        #expect(!p2.summary.isKnownEmpty)
        #expect(p3.summary.coverageStatus == .knownEmpty)
        #expect(p3.summary.isKnownEmpty)
    }

    @Test func redactsCredentialsAndMapsAllErrorClassesAndPayloadLimits() async throws {
        let secret = "secretHeader.secretPayload.secretSig"
        let snapshot = CredentialSnapshot(token: secret, revision: 7)
        #expect(!String(describing: snapshot).contains(secret))
        #expect(!String(reflecting: snapshot).contains(secret))

        let client = TMDBClient(maxResponseBytes: 32)
        #expect(!String(describing: client).contains(secret))

        // Oversized response body fails safely as .invalidRemoteResponse.
        let oversizedStub = StubSession { request in
            self.ok(request, #"{"page":1,"total_pages":1,"total_results":0,"results":[],"padding":"abcdefghijklmnopqrstuvwxyz"}"#)
        }
        defer { oversizedStub.close() }
        let boundedClient = TMDBClient(session: oversizedStub.session, maxResponseBytes: 32)
        await #expect(throws: BingeeError.invalidRemoteResponse) {
            _ = try await boundedClient.discoverMovies(language: .english, token: Self.syntheticToken)
        }

        // Typed HTTP error mapping across search endpoint.
        let cases: [(Int, BingeeError)] = [
            (400, .invalidRemoteResponse),
            (401, .unauthorizedToken),
            (403, .unauthorizedToken),
            (404, .missingData),
            (422, .invalidRemoteResponse),
            (429, .rateLimited),
            (500, .remoteServiceFailure),
            (503, .remoteServiceFailure)
        ]
        for (status, expected) in cases {
            let stub = StubSession { request in
                self.ok(request, #"{"status_message":"raw provider text that must never leak"}"#, statusCode: status)
            }
            defer { stub.close() }
            await #expect(throws: expected) {
                _ = try await TMDBClient(session: stub.session).searchMovies(
                    query: "dune",
                    language: .english,
                    token: Self.syntheticToken
                )
            }
        }
    }
}

extension TMDBProviderM41Tests {
    @Test func discoverExactFirstPageCapMissingCredentialAndRevisionFence() async throws {
        let credentials = SearchM41Tests.InMemoryCredentialRepository(token: Self.syntheticToken)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let stub = StubSession { request in
            let movie = request.url?.path == "/3/discover/movie"
            #expect(movie || request.url?.path == "/3/discover/tv")
            #expect(request.httpMethod == "GET")
            #expect(queryDict(request) == [
                "include_adult": "false", "sort_by": "popularity.desc", "vote_count.gte": movie ? "10" : "5",
                "language": movie ? "it-IT" : "en-US", "page": "1"
            ])
            let n = calls.withLock { $0 += 1; return $0 }
            if n == 3 { try credentials.clearToken() }
            let field = movie ? "title" : "name"
            let rows = (1...25).reversed().map { #"{"id":\#($0),"\#(field)":"Test \#($0)"}"# }.joined(separator: ",")
            return ok(request, #"{"page":1,"total_pages":2,"total_results":50,"results":[\#(rows)]}"#)
        }
        defer { stub.close() }
        let service = TMDBSearchService(client: TMDBClient(session: stub.session), credentialRepository: credentials)
        for kind in MediaKind.allCases {
            let items = try await service.discover(kind: kind, language: kind == .movie ? .italian : .english,
                                                   expectedCredentialRevision: 0)
            #expect(items.map(\.title.string) == (6...25).reversed().map { "Test \($0)" })
            #expect(items.allSatisfy { $0.kind == kind })
        }
        await #expect(throws: CancellationError.self) {
            _ = try await service.discover(kind: .movie, language: .italian, expectedCredentialRevision: 0)
        }
        let empty = try await service.discover(kind: .movie, language: .english, expectedCredentialRevision: 1)
        #expect(empty.isEmpty)
        #expect(calls.withLock { $0 } == 3)
    }

    @Test @MainActor func discoverConcurrentPartialFailureRetryTotalFailureAndCancellation() async throws {
        let state = DiscoverResults()
        let started = OSAllocatedUnfairLock(initialState: Set<MediaKind>())
        await state.loadBoth { kind in
            started.withLock { _ = $0.insert(kind) }
            for _ in 0..<100 where started.withLock({ $0.count }) < 2 {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(started.withLock { $0.count } == 2)
            if kind == .tvSeries { throw BingeeError.rateLimited }
            return []
        }
        #expect(state.completeFailure == nil)
        #expect(state.shelves[.movie] != nil)
        #expect(state.failures[.tvSeries] == .rateLimited)
        await state.loadBoth { kind in
            #expect(kind == .tvSeries)
            return []
        }
        #expect(state.shelves.count == 2)
        let failed = DiscoverResults()
        await failed.loadBoth { _ in throw BingeeError.networkUnavailable }
        #expect(failed.completeFailure == .networkUnavailable)
        let obsolete = DiscoverResults()
        let task = Task {
            await obsolete.loadBoth { _ in
                try? await Task.sleep(for: .seconds(2))
                return []
            }
        }
        await Task.yield()
        task.cancel()
        await task.value
        #expect(obsolete.shelves.isEmpty && obsolete.failures.isEmpty)
    }
}
