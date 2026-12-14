import Foundation
import GRDB
import Testing
@testable import Bingee

struct PortableRecordTests {
    @Test func exactInstantsCivilDaysUnicodeAndInt64BoundariesSurviveStorageAndSorting() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let strings = [
            "-1000000000-01-01T00:00:00Z",
            "1969-12-31T23:59:58.999999999Z",
            "1969-12-31T23:59:59Z",
            "1969-12-31T23:59:59.000000001Z",
            "1969-12-31T23:59:59.999999999Z",
            "1970-01-01T00:00:00Z",
            "1970-01-01T00:00:00.001Z",
            "1970-01-01T00:00:00.001001Z",
            "1970-01-01T00:00:00.001001001Z",
            "1970-01-01T00:00:00.001001002Z",
            "2026-06-01T12:00:00Z",
            "2026-06-01T12:00:00.125Z",
            "2026-06-01T12:00:00.125001Z",
            "2026-06-01T12:00:00.125001009Z",
            "+1000000000-12-31T23:59:59.999999999Z"
        ]
        let instants = try strings.map { try #require(PortableInstant(iso8601: $0)) }
        let dates: [CivilDate] = [
            .min,
            try #require(CivilDate(iso8601: "-10000-01-01")),
            try #require(CivilDate(iso8601: "0000-02-29")),
            try #require(CivilDate(iso8601: "+10000-12-31")),
            .max
        ]
        let titles = [ExactText("e\u{301}"), ExactText("\u{00E9}"), ExactText("\u{1F3A5}\u{0}")]
        let maxGenre = try #require(GenreIdentity(provider: .tmdb, id: Int64.max))
        let genres = try [
            #require(GenreLabel(name: titles[1], identity: maxGenre)),
            #require(GenreLabel(name: titles[0], identity: nil)),
            #require(GenreLabel(name: titles[2], identity: nil))
        ]
        let seriesRef = try testMediaRef(.tvSeries, Int64.max)
        let seasonRef = SeasonReference(identifier: try testIdentifier(String(Int64.max)))
        let seasonNumber = try #require(SeasonNumber(1))
        let seasonIdentity = try #require(SeasonIdentity(reference: seasonRef, series: seriesRef, number: seasonNumber))
        let seriesMetadata = try testMetadata([seriesRef], title: titles[2])

        try await database.write { db in
            _ = try PortableStore.insertMedia(db, metadata: seriesMetadata)
            _ = try PortableStore.insertSeason(db, identity: seasonIdentity, metadata: .init(), coverage: nil)

            for index in instants.indices.reversed() {
                let ref = try testMediaRef(.movie, Int64(index + 1))
                let metadata = try testMetadata(
                    [ref],
                    title: titles[index % titles.count],
                    date: dates[index % dates.count],
                    genres: genres
                )
                let id = try PortableStore.insertMedia(db, metadata: metadata)
                try PortableStore.insertMediaFacts(db, id: id, facts: .init(
                    favorite: Favorite(addedAt: instants[index]),
                    movieViewing: MovieViewing(watchedAt: instants[index], watchedDate: dates[index % dates.count])
                ))

                let epExternal = index == instants.count - 1 ? Int64.max : Int64(index + 1)
                let epRef = EpisodeReference(identifier: try testIdentifier(String(epExternal)))
                let epNumber = try #require(EpisodeNumber(Int32(index + 1)))
                let epID = try PortableStore.insertEpisode(
                    db,
                    identity: EpisodeIdentity(reference: epRef, season: seasonRef, number: epNumber),
                    metadata: .init(title: titles[index % titles.count])
                )
                try PortableStore.insertEpisodeViewing(db, id: epID, viewing: .init(watchedAt: instants[index]))
            }
        }

        let orderedMovies = try await database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT watched_s, watched_ns FROM movie_viewing ORDER BY watched_s, watched_ns, media_id
                """).map { try $0.instant(seconds: "watched_s", nanos: "watched_ns") }
        }
        #expect(orderedMovies.map(\.iso8601) == strings)

        let orderedEpisodesDesc = try await database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT watched_s, watched_ns FROM episode_viewing ORDER BY watched_s DESC, watched_ns DESC, episode_id DESC
                """).map { try $0.instant(seconds: "watched_s", nanos: "watched_ns") }
        }
        #expect(orderedEpisodesDesc.map(\.iso8601) == strings.reversed())

        let orderedDates = try await database.read { db in
            try Int64.fetchAll(db, sql: "SELECT DISTINCT release_day FROM media WHERE release_day IS NOT NULL ORDER BY release_day")
        }
        #expect(orderedDates == dates.map(\.epochDay))

        try await database.read { db in
            for index in instants.indices {
                let ref = try testMediaRef(.movie, Int64(index + 1))
                let resolved = try PortableStore.resolveMedia(db, reference: ref)
                let id = try #require(resolved)
                let loadedMetadata = try PortableStore.media(db, id: id)
                let metadata = try #require(loadedMetadata)
                let loadedFacts = try PortableStore.mediaFacts(db, id: id)
                let facts = try #require(loadedFacts)
                #expect(metadata.title == titles[index % titles.count])
                #expect(metadata.genres == genres)
                #expect(facts.favorite?.addedAt == instants[index])
                #expect(facts.movieViewing?.watchedDate == dates[index % dates.count])
            }
            let distinctTitles = try Int.fetchOne(db, sql: "SELECT count(DISTINCT title) FROM media")
            #expect(distinctTitles == 3)
            let exactNFDCount = try Int.fetchOne(
                db,
                sql: "SELECT count(*) FROM media WHERE title = ?",
                arguments: [Data(titles[0].string.utf8)]
            )
            #expect(exactNFDCount == 5)
            // Exact Int64.max storage class verification (never REAL).
            let maxGenreType = try String.fetchOne(
                db,
                sql: "SELECT typeof(genre_id) FROM media_genres WHERE genre_id = ?",
                arguments: [Int64.max]
            )
            let maxAliasType = try String.fetchOne(
                db,
                sql: "SELECT typeof(external_id) FROM media_aliases WHERE external_id = ?",
                arguments: [Int64.max]
            )
            let maxSeasonType = try String.fetchOne(
                db,
                sql: "SELECT typeof(external_id) FROM seasons WHERE external_id = ?",
                arguments: [Int64.max]
            )
            let maxEpisodeType = try String.fetchOne(
                db,
                sql: "SELECT typeof(external_id) FROM episodes WHERE external_id = ?",
                arguments: [Int64.max]
            )
            #expect(maxGenreType == "integer")
            #expect(maxAliasType == "integer")
            #expect(maxSeasonType == "integer")
            #expect(maxEpisodeType == "integer")
        }
    }

    @Test func aliasesResolveOncePerTypeAndIndependentNamespacesCoexist() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let movie = try testMediaRef(.movie, 42)
        let series = try testMediaRef(.tvSeries, 42)
        let alias = try testMediaRef(.tvSeries, 7)
        let padded = MediaReference(kind: .tvSeries, identifier: try testIdentifier("00042"))
        let seriesMetadata = try testMetadata([alias, padded])
        let movieMetadata = try testMetadata([movie])
        // Same TMDB numeric ID 42 across movie, series, season, and episode namespaces simultaneously.
        let seasonRef = SeasonReference(identifier: try testIdentifier("0042"))
        let seasonNumber = try #require(SeasonNumber(0))
        let seasonIdentity = try #require(SeasonIdentity(reference: seasonRef, series: alias, number: seasonNumber))
        let episodeRef = EpisodeReference(identifier: try testIdentifier("042"))
        let episodeNumber = try #require(EpisodeNumber(1))
        let episodeIdentity = EpisodeIdentity(reference: episodeRef, season: seasonRef, number: episodeNumber)

        let owners = try await database.write { db in
            let movieID = try PortableStore.insertMedia(db, metadata: movieMetadata)
            let seriesID = try PortableStore.insertMedia(db, metadata: seriesMetadata)
            let seasonID = try PortableStore.insertSeason(db, identity: seasonIdentity, metadata: .init(), coverage: nil)
            let episodeID = try PortableStore.insertEpisode(db, identity: episodeIdentity, metadata: .init(title: ExactText("Special")))
            try PortableStore.insertMediaFacts(db, id: seriesID, facts: .init(membership: .init(addedAt: .min)))
            return (movieID, seriesID, seasonID, episodeID)
        }
        #expect(owners.0 != owners.1)

        await #expect(throws: DatabaseError.self) {
            try await database.write { db in _ = try PortableStore.insertMedia(db, metadata: seriesMetadata) }
        }
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                let resolved = try PortableStore.resolveMedia(db, reference: series)
                let sameOwner = try #require(resolved)
                try PortableStore.insertMediaFacts(db, id: sameOwner, facts: .init(membership: .init(addedAt: .max)))
            }
        }
        await #expect(throws: PersistenceError.missingParent) {
            let unknown = try testMediaRef(.tvSeries, 999)
            let misplaced = try #require(SeasonIdentity(reference: seasonRef, series: unknown, number: seasonNumber))
            try await database.write { db in
                _ = try PortableStore.insertSeason(db, identity: misplaced, metadata: .init(), coverage: nil)
            }
        }

        // R-11: Multiple distinct aliases on one media record cannot duplicate derived release events.
        let eventDate = try #require(CivilDate(iso8601: "2026-06-03"))
        try await database.write { db in
            try PortableStore.insertReleaseEvent(db, event: .init(
                target: .seasonPremiere(media: owners.1, season: owners.2),
                eventDate: eventDate
            ))
            try PortableStore.insertReleaseEvent(db, event: .init(
                target: .episodeAiring(media: owners.1, season: owners.2, episode: owners.3),
                eventDate: eventDate
            ))
        }
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                let resolvedViaPrimary = try PortableStore.resolveMedia(db, reference: series)
                let mediaID = try #require(resolvedViaPrimary)
                try PortableStore.insertReleaseEvent(db, event: .init(
                    target: .seasonPremiere(media: mediaID, season: owners.2),
                    eventDate: eventDate
                ))
            }
        }

        try await database.read { db in
            let resolvedMovie = try PortableStore.resolveMedia(db, reference: movie)
            let resolvedAlias = try PortableStore.resolveMedia(db, reference: alias)
            let resolvedSeries = try PortableStore.resolveMedia(db, reference: series)
            let loadedSeries = try PortableStore.media(db, id: owners.1)
            let loadedFacts = try PortableStore.mediaFacts(db, id: owners.1)
            let loadedSeason = try PortableStore.season(db, reference: seasonRef)
            let loadedEpisode = try PortableStore.episode(db, reference: episodeRef)
            let mediaCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM media")
            let events = try PortableStore.releaseEvents(db)
            #expect(resolvedMovie == owners.0)
            #expect(resolvedAlias == owners.1)
            #expect(resolvedSeries == owners.1)
            #expect(loadedSeries?.aliases.references.count == 2)
            #expect(loadedFacts?.membership?.addedAt == .min)
            #expect(loadedSeason?.series == owners.1)
            #expect(loadedEpisode?.season == owners.2)
            #expect(mediaCount == 2)
            #expect(events.count == 2)
        }
    }

    @Test func membershipRemovalKeepsIndependentFactsSpecialsAndFutureDates() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let movie = try testMediaRef(.movie, 1)
        let series = try testMediaRef(.tvSeries, 1)
        let season = SeasonReference(identifier: try testIdentifier("1"))
        let specialPosition = try #require(SeasonNumber(0))
        let seasonIdentity = try #require(SeasonIdentity(reference: season, series: series, number: specialPosition))
        let episode = EpisodeReference(identifier: try testIdentifier("1"))
        let firstEpisode = try #require(EpisodeNumber(1))
        let episodeIdentity = EpisodeIdentity(reference: episode, season: season, number: firstEpisode)
        let future = try #require(CivilDate(iso8601: "+12000-01-01"))
        let movieMetadata = try testMetadata([movie], date: future)
        let seriesMetadata = try testMetadata([series], date: future)
        let coverage = try #require(SeasonCoverage(declaredEpisodeCount: 2))
        let movieViewing = MovieViewing(watchedAt: .min, watchedDate: .min)
        let completion = SeriesCompletion(completedAt: .min, watchedDate: .min)
        let rating = try #require(PersonalRating(value: 10, ratedAt: .min, updatedAt: .max))
        let membership = LibraryMembership(addedAt: .min)

        let ids = try await database.write { db in
            let movieID = try PortableStore.insertMedia(db, metadata: movieMetadata)
            let seriesID = try PortableStore.insertMedia(db, metadata: seriesMetadata)
            _ = try PortableStore.insertSeason(db, identity: seasonIdentity, metadata: .init(airDate: future), coverage: coverage)
            let episodeID = try PortableStore.insertEpisode(
                db, identity: episodeIdentity, metadata: .init(title: ExactText(""), airDate: future)
            )
            try PortableStore.insertMediaFacts(db, id: movieID, facts: .init(
                membership: membership, favorite: Favorite(addedAt: nil), rating: rating, movieViewing: movieViewing
            ))
            try PortableStore.insertMediaFacts(db, id: seriesID, facts: .init(
                membership: membership, favorite: Favorite(addedAt: .max), seriesCompletion: completion, isAbandoned: true
            ))
            try PortableStore.insertEpisodeViewing(db, id: episodeID, viewing: .init(watchedAt: .min))
            return (movieID, seriesID, episodeID)
        }
        try await database.write { db in try db.execute(sql: "DELETE FROM library_membership") }
        try await database.read { db in
            let loadedMovieFacts = try PortableStore.mediaFacts(db, id: ids.0)
            let movieFacts = try #require(loadedMovieFacts)
            let loadedSeriesFacts = try PortableStore.mediaFacts(db, id: ids.1)
            let seriesFacts = try #require(loadedSeriesFacts)
            let loadedMovie = try PortableStore.media(db, id: ids.0)
            let loadedEpisode = try PortableStore.episode(db, reference: episode)
            let loadedEpViewing = try PortableStore.episodeViewing(db, id: ids.2)
            let loadedSeason = try PortableStore.season(db, reference: season)
            let specialSeason = try #require(loadedSeason)
            let specialCoverage = try PortableStore.coverage(db, season: specialSeason.id)
            #expect(movieFacts == .init(favorite: Favorite(addedAt: nil), rating: rating, movieViewing: movieViewing))
            #expect(seriesFacts == .init(favorite: Favorite(addedAt: .max), seriesCompletion: completion))
            #expect(loadedMovie?.releaseDate == future)
            #expect(loadedEpisode?.metadata.airDate == future)
            #expect(loadedEpViewing?.watchedAt == .min)
            #expect(specialSeason.position.value == 0)
            #expect(specialCoverage?.state == .partial)
        }
    }

    @Test func coverageRequiresExplicitEmptyEvidenceAndChecksAtCommit() async throws {
        let database = try AppDatabase.makeDatabase(inMemory: true)
        let ref = try testMediaRef(.tvSeries, 1)
        let metadata = try testMetadata([ref])
        let seasonRef = SeasonReference(identifier: try testIdentifier("1"))
        let seasonZero = try #require(SeasonNumber(0))
        let identity = try #require(SeasonIdentity(reference: seasonRef, series: ref, number: seasonZero))
        let zero = try #require(SeasonCoverage(declaredEpisodeCount: 0))
        let knownEmpty = try #require(SeasonCoverage(declaredEpisodeCount: 0, isKnownEmpty: true))
        let complete = try #require(SeasonCoverage(declaredEpisodeCount: 1))
        let firstEpisode = try #require(EpisodeNumber(1))

        let seasonID = try await database.write { db in
            _ = try PortableStore.insertMedia(db, metadata: metadata)
            return try PortableStore.insertSeason(db, identity: identity, metadata: .init(), coverage: nil)
        }
        let initialCoverage = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(initialCoverage?.declared == nil)
        #expect(initialCoverage?.state == .unknown)

        try await database.write { try PortableStore.setCoverage($0, season: seasonID, coverage: zero) }
        let zeroCoverage = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(zeroCoverage?.state == .unknown)

        try await database.write { try PortableStore.setCoverage($0, season: seasonID, coverage: knownEmpty) }
        let emptyCoverage = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(emptyCoverage?.state == .knownEmpty)

        // Compound write: insert episode first (temporarily violating deferred FK), then clear is_known_empty.
        let episodeRef = EpisodeReference(identifier: try testIdentifier("1"))
        let episodeID = try await database.write { db in
            let epIdentity = EpisodeIdentity(reference: episodeRef, season: seasonRef, number: firstEpisode)
            let epID = try PortableStore.insertEpisode(db, identity: epIdentity, metadata: .init(title: ExactText("Synthetic")))
            try PortableStore.setCoverage(db, season: seasonID, coverage: complete)
            return epID
        }
        let completeCoverage = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(completeCoverage?.state == .complete)

        // Marking known-empty while episodes still exist must fail at commit.
        await #expect(throws: DatabaseError.self) {
            try await database.write { try PortableStore.setCoverage($0, season: seasonID, coverage: knownEmpty) }
        }
        let afterRejected = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(afterRejected?.state == .complete)

        // Reverse compound write: mark known-empty first, then delete episodes before commit.
        try await database.write { db in
            try PortableStore.setCoverage(db, season: seasonID, coverage: knownEmpty)
            try db.execute(sql: "DELETE FROM episodes WHERE id = ?", arguments: [episodeID.value])
        }
        let backToEmpty = try await database.read { try PortableStore.coverage($0, season: seasonID) }
        #expect(backToEmpty?.state == .knownEmpty)

        // R-07: No fabricated freshness rows in season_cache_state.
        let cacheRows = try await database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM season_cache_state") }
        #expect(cacheRows == 0)
    }

    @Test func retentionDistinguishesCacheSurvivesReopenMigrationAndResolvesDynamically() async throws {
        try await withDatabaseLocation { url in
            let retainedRef = try testMediaRef(.tvSeries, 1)
            let disposableRef = try testMediaRef(.movie, 3)
            let runtime = try #require(RuntimeMinutes(25))
            let retainedMetadata = try testMetadata([retainedRef], runtime: runtime)
            let disposableMetadata = try testMetadata([disposableRef])
            let retention = try #require(PortableStore.ImportRetention(
                sourceVersion: .v2,
                reasons: [.metadataOnly, .positiveSeriesRuntime]
            ))

            let (retainedID, disposableID) = try await seedLegacyStress(
                at: url,
                retainedMetadata: retainedMetadata,
                retention: retention,
                disposableMetadata: disposableMetadata
            )

            // Ordinary disposable cache cleanup removes disposable cache media but preserves retained media.
            do {
                let database = try AppDatabase.makeDatabase(at: url)
                defer { try? database.close() }
                let pruned = try await database.write { db -> Int in
                    try db.execute(sql: "DELETE FROM season_cache_state")
                    try PortableStore.setPreferences(db, testPreferences)
                    return try PortableStore.pruneDisposableCacheMedia(db)
                }
                #expect(pruned == 1)
            }

            // Reopen and also verify survival across an additive future migration.
            do {
                let pool = try DatabasePool(path: url.path)
                defer { try? pool.close() }
                var extended = AppDatabase.migrator
                extended.registerMigration("v99_test_additive_noop") { db in
                    try db.execute(sql: "CREATE TABLE test_future_marker (id INT NOT NULL PRIMARY KEY) STRICT")
                }
                try extended.migrate(pool)
            }

            let reopened = try AppDatabase.makeDatabase(at: url)
            defer { try? reopened.close() }
            try await reopened.read { db in
                let disposed = try PortableStore.media(db, id: disposableID)
                let kept = try PortableStore.media(db, id: retainedID)
                let keptFacts = try PortableStore.mediaFacts(db, id: retainedID)
                let retainedRows = try PortableStore.retainedMedia(db)
                let counts = try PortableStore.recordCounts(db)
                let prefs = try PortableStore.preferences(db)
                let cacheCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM season_cache_state")
                #expect(disposed == nil)
                #expect(kept == retainedMetadata)
                #expect(keptFacts == PortableStore.MediaFacts())
                #expect(retainedRows == [
                    .init(id: retainedID, version: .v2, reason: .metadataOnly),
                    .init(id: retainedID, version: .v2, reason: .positiveSeriesRuntime)
                ])
                #expect(counts.episodes == 100_001)
                #expect(counts.episodeProgress == 100_001)
                #expect(prefs == testPreferences)
                #expect(cacheCount == 0)
            }

            let exporter = BackupExportService(database: reopened)
            let beforeFact = try await exporter.evaluateExportEligibility()
            #expect(!beforeFact.isExportable)
            #expect(beforeFact.blockingReasons.contains(.episodesExceedV3Limit(actual: 100_001, limit: 100_000)))
            #expect(beforeFact.blockingReasons.contains(.episodeProgressExceedV3Limit(actual: 100_001, limit: 100_000)))
            #expect(beforeFact.blockingReasons.contains(.metadataOnlyMedia([.init(reference: retainedRef, sourceVersion: .v2)])))
            #expect(beforeFact.blockingReasons.contains(.positiveSeriesRuntime([.init(reference: retainedRef, runtime: runtime, sourceVersion: .v2)])))

            // Adding a personal fact dynamically resolves metadata-only eligibility while retaining series runtime.
            try await reopened.write { db in
                try PortableStore.insertMediaFacts(db, id: retainedID, facts: .init(favorite: Favorite(addedAt: .min)))
            }
            let afterFact = try await exporter.evaluateExportEligibility()
            #expect(!afterFact.blockingReasons.contains { if case .metadataOnlyMedia = $0 { return true }; return false })
            #expect(afterFact.blockingReasons.contains(.positiveSeriesRuntime([.init(reference: retainedRef, runtime: runtime, sourceVersion: .v2)])))
        }
    }

    private func seedLegacyStress(
        at url: URL,
        retainedMetadata: MediaItem.PortableMetadata,
        retention: PortableStore.ImportRetention,
        disposableMetadata: MediaItem.PortableMetadata
    ) async throws -> (MediaLocalID, MediaLocalID) {
        let database = try AppDatabase.makeDatabase(at: url)
        defer { try? database.close() }
        return try await database.write { db in
            let retained = try PortableStore.insertMedia(db, metadata: retainedMetadata, retention: retention)
            let disposable = try PortableStore.insertMedia(db, metadata: disposableMetadata)
            let legacySeries = try PortableStore.insertMedia(db, metadata: testMetadata([testMediaRef(.tvSeries, 2)]))
            try db.execute(sql: """
                INSERT INTO seasons (id,media_id,source,external_id,position,declared_count)
                    VALUES (1,?,'TMDB',1,0,100001);
                INSERT INTO season_cache_state VALUES (1,'ENGLISH',0,0);
                WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM seq WHERE i<100001)
                INSERT INTO episodes (id,season_id,source,external_id,position,title)
                    SELECT i,1,'TMDB',i,i,X'' FROM seq;
                INSERT INTO episode_viewing SELECT id,0,0 FROM episodes;
                """, arguments: [legacySeries.value])
            return (retained, disposable)
        }
    }
}

func testIdentifier(_ literal: String) throws -> ExternalIdentifier {
    try #require(ExternalIdentifier(provider: .tmdb, literal: literal))
}

func testMediaRef(_ kind: MediaKind, _ id: Int64) throws -> MediaReference {
    MediaReference(kind: kind, identifier: try testIdentifier(String(id)))
}

func testMetadata(
    _ refs: [MediaReference], title: ExactText = ExactText("Synthetic"), date: CivilDate? = nil,
    runtime: RuntimeMinutes? = nil, genres: [GenreLabel] = []
) throws -> MediaItem.PortableMetadata {
    let aliases = try #require(MediaAliases(refs))
    return try #require(MediaItem.PortableMetadata(
        aliases: aliases, title: title, releaseDate: date, runtime: runtime, genres: genres
    ))
}

let testPreferences = PortablePreferences(
    theme: .dark, language: .italian, hideEpisodeSpoilers: true,
    displayModes: .init(
        watchedMovies: .grid, watchedTvSeries: .list, watchLaterMovies: .list,
        watchLaterTvSeries: .grid, favoritesMovies: .grid, favoritesTvSeries: .list),
    notificationLeadDays: .seven, notifyMovieReleases: false, notifySeasonPremieres: true, notifyEpisodeAirings: false
)
