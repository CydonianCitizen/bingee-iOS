import Foundation
import Testing
@testable import Bingee

struct BackupWireAndGraphValidationTests {
    // MARK: - Version-Specific Wire Decoding, Defaults & Omission vs Null (Section 6)

    @Test func envelopeOrderVersionDispatchAndExplicitNullVsOmission() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // Reversed root key order ("data" before "formatId" and "schemaVersion") MUST succeed.
        let reversedRoot = """
        {
          "data": {
            "media": [], "seasons": [], "episodes": [], "library": [], "movieProgress": [],
            "episodeProgress": [], "ratings": [],
            "preferences": {"notificationLeadDays": 1, "notifyMovieReleases": true, "notifySeasonPremieres": true, "notifyEpisodeAirings": true}
          },
          "exportedAt": "2026-06-02T00:00:00Z",
          "schemaVersion": 1,
          "formatId": "bingee-backup"
        }
        """
        let reversedSnapshot = try BackupCodec.importBackup(data: Data(reversedRoot.utf8), context: context)
        #expect(reversedSnapshot.sourceVersion == .v1)
        #expect(reversedSnapshot.preferences.theme == .systemDefault)
        #expect(reversedSnapshot.preferences.language == .english)
        #expect(!reversedSnapshot.preferences.hideEpisodeSpoilers)
        #expect(reversedSnapshot.preferences.displayModes == PortablePreferences.DisplayModes())
        #expect(reversedSnapshot.normalizations.legacyPreferencesDefaulted)

        // Unsupported versions (0, -1, 4) fail UNSUPPORTED_VERSION even if data comes first.
        for badVersion in [0, -1, 4] {
            let payload = """
            {"data":{},"exportedAt":"2026-06-02T00:00:00Z","schemaVersion":\(badVersion),"formatId":"bingee-backup"}
            """
            try expectFailure(payload, category: .unsupportedVersion, code: .unsupportedSchemaVersion)
        }

        // Wrong formatId fails WRONG_FORMAT even if data is empty object.
        let wrongFormat = """
        {"data":{},"exportedAt":"2026-06-02T00:00:00Z","schemaVersion":3,"formatId":"other-backup"}
        """
        try expectFailure(wrongFormat, category: .wrongFormat, code: .wrongFormatID)

        // Defaulted non-nullable fields reject explicit null:
        // seriesProgress: null, abandonedSeries: null, isFavorite: null, isKnownEmpty: null, v1 genres: null.
        let nullSeriesProgress = String(decoding: BackupTestJSON.minimalV3(), as: UTF8.self)
            .replacingOccurrences(of: "\"seriesProgress\":[]", with: "\"seriesProgress\":null")
        try expectFailure(nullSeriesProgress, category: .invalidStructure, code: .unexpectedNull)

        let nullAbandoned = String(decoding: BackupTestJSON.minimalV3(), as: UTF8.self)
            .replacingOccurrences(of: "\"abandonedSeries\":[]", with: "\"abandonedSeries\":null")
        try expectFailure(nullAbandoned, category: .invalidStructure, code: .unexpectedNull)

        let v1NullIsFavorite = """
        {"formatId":"bingee-backup","schemaVersion":1,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"A","isFavorite":null}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}}}
        """
        try expectFailure(v1NullIsFavorite, category: .invalidStructure, code: .unexpectedNull)

        let v1NullGenres = """
        {"formatId":"bingee-backup","schemaVersion":1,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"A","genres":null}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}}}
        """
        try expectFailure(v1NullGenres, category: .invalidStructure, code: .unexpectedNull)

        let v2MissingGenres = """
        {"formatId":"bingee-backup","schemaVersion":2,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"A"}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}}}
        """
        try expectFailure(v2MissingGenres, category: .invalidStructure, code: .missingRequiredField)

        let v3MissingGenres = v2MissingGenres.replacingOccurrences(of: "\"schemaVersion\":2", with: "\"schemaVersion\":3")
        try expectFailure(v3MissingGenres, category: .invalidStructure, code: .missingRequiredField)

        let nullIsKnownEmpty = """
        {"formatId":"bingee-backup","schemaVersion":2,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"SERIES","title":"S","genres":[]}],"seasons":[{"mediaRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"10"},"seasonNumber":1,"episodeCount":0,"isKnownEmpty":null}],"episodes":[],"library":[],"movieProgress":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true}}}
        """
        try expectFailure(nullIsKnownEmpty, category: .invalidStructure, code: .unexpectedNull)
    }

    @Test func legacyPreferenceExtensionsIgnoredInV1V2AndRequiredInV3() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // v1 and v2 MUST ignore theme/language/hideEpisodeSpoilers/profileDisplayModes even when present.
        for version in [1, 2] {
            let legacyWithV3Prefs = """
            {
              "formatId": "bingee-backup",
              "schemaVersion": \(version),
              "exportedAt": "2026-06-02T00:00:00Z",
              "data": {
                "media": [], "seasons": [], "episodes": [], "library": [], "movieProgress": [],
                "episodeProgress": [], "ratings": [],
                "preferences": {
                  "notificationLeadDays": 7,
                  "notifyMovieReleases": false,
                  "notifySeasonPremieres": true,
                  "notifyEpisodeAirings": false,
                  "theme": "DARK",
                  "language": "ITALIAN",
                  "hideEpisodeSpoilers": true,
                  "profileDisplayModes": {
                    "watchedMovies": "GRID",
                    "watchedTvSeries": "GRID",
                    "watchLaterMovies": "GRID",
                    "watchLaterTvSeries": "GRID",
                    "favoritesMovies": "GRID",
                    "favoritesTvSeries": "GRID"
                  }
                }
              }
            }
            """
            let snapshot = try BackupCodec.importBackup(data: Data(legacyWithV3Prefs.utf8), context: context)
            #expect(snapshot.preferences.notificationLeadDays == .seven)
            #expect(!snapshot.preferences.notifyMovieReleases)
            #expect(snapshot.preferences.notifySeasonPremieres)
            #expect(!snapshot.preferences.notifyEpisodeAirings)
            #expect(snapshot.preferences.theme == .systemDefault)
            #expect(snapshot.preferences.language == .english)
            #expect(!snapshot.preferences.hideEpisodeSpoilers)
            #expect(snapshot.preferences.displayModes == PortablePreferences.DisplayModes())
        }

        // v3 requires all preference fields and rejects unknown enums.
        let v3MissingTheme = String(decoding: BackupTestJSON.minimalV3(), as: UTF8.self)
            .replacingOccurrences(of: "\"theme\":\"DARK\",", with: "")
        try expectFailure(v3MissingTheme, category: .invalidStructure, code: .missingRequiredField)

        let v3UnknownTheme = String(decoding: BackupTestJSON.minimalV3(), as: UTF8.self)
            .replacingOccurrences(of: "\"theme\":\"DARK\"", with: "\"theme\":\"OLED\"")
        try expectFailure(v3UnknownTheme, category: .invalidStructure, code: .unknownEnumValue)

        let v3UnknownMode = String(decoding: BackupTestJSON.minimalV3(), as: UTF8.self)
            .replacingOccurrences(of: "\"watchedMovies\":\"GRID\"", with: "\"watchedMovies\":\"COMPACT\"")
        try expectFailure(v3UnknownMode, category: .invalidStructure, code: .unknownEnumValue)
    }

    @Test func utf16StringLimitsNonblankChecksEmptyEpisodeTitlesAndGenrePairs() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // 4,096 emoji == 8,192 UTF-16 units (at exact limit -> accepted); 4,097 == 8,194 (over limit -> INVALID_STRUCTURE).
        let exactUTF16Title = String(repeating: "🎬", count: 4096)
        let overUTF16Title = String(repeating: "🎬", count: 4097)

        let validBoundary = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [{
              "primaryRef": {"source": "TMDB", "externalId": "1"},
              "externalRefs": [{"source": "TMDB", "externalId": "1"}],
              "mediaType": "SERIES",
              "title": "\(exactUTF16Title)",
              "genres": [
                {"name": "Legacy Omitted"},
                {"name": "Legacy Null", "source": null, "genreId": null},
                {"name": "Canonical", "source": "TMDB", "genreId": 18}
              ]
            }],
            "seasons": [{"mediaRef":{"source":"TMDB","externalId":"1"},"externalRef":{"source":"TMDB","externalId":"10"},"seasonNumber":1,"episodeCount":1}],
            "episodes": [{"seasonRef":{"source":"TMDB","externalId":"10"},"externalRef":{"source":"TMDB","externalId":"100"},"episodeNumber":1,"title":""}],
            "library": [{"mediaRef":{"source":"TMDB","externalId":"1"},"mediaType":"SERIES","addedAt":"2026-06-01T00:00:00Z"}],
            "movieProgress": [], "seriesProgress": [], "abandonedSeries": [], "episodeProgress": [], "ratings": [],
            "preferences": {"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}
          }
        }
        """
        let snap = try BackupCodec.importBackup(data: Data(validBoundary.utf8), context: context)
        #expect(snap.media[0].metadata.title.utf16Count == 8192)
        #expect(snap.episodes[0].metadata.title == ExactText(""))
        #expect(snap.media[0].metadata.genres.count == 3)
        #expect(snap.media[0].metadata.genres[0].identity == nil)
        #expect(snap.media[0].metadata.genres[1].identity == nil)
        #expect(snap.media[0].metadata.genres[2].identity == GenreIdentity(provider: .tmdb, id: 18))
        #expect(snap.normalizations.legacyGenreIdentityOmittedCount == 1)

        // Over 8,192 UTF-16 units fails INVALID_STRUCTURE.
        let overTitle = validBoundary.replacingOccurrences(of: exactUTF16Title, with: overUTF16Title)
        try expectFailure(overTitle, category: .invalidStructure, code: .stringTooLong)

        // Whitespace-only media title (including JVM space separator U+00A0 / U+001C) fails VALIDATION.
        let blankTitle = validBoundary.replacingOccurrences(of: exactUTF16Title, with: "\\u001C\\u00A0 ")
        try expectFailure(blankTitle, category: .validation, code: .blankLabel)

        // Whitespace-only genre name fails VALIDATION.
        let blankGenre = validBoundary.replacingOccurrences(of: "Legacy Omitted", with: "   ")
        try expectFailure(blankGenre, category: .validation, code: .blankLabel)

        // Half-populated genre identity pair fails VALIDATION.
        let sourceOnlyGenre = validBoundary.replacingOccurrences(
            of: "{\"name\": \"Legacy Omitted\"}",
            with: "{\"name\": \"Broken\", \"source\": \"TMDB\", \"genreId\": null}"
        )
        try expectFailure(sourceOnlyGenre, category: .validation, code: .invalidGenreIdentityPair)

        let idOnlyGenre = validBoundary.replacingOccurrences(
            of: "{\"name\": \"Legacy Omitted\"}",
            with: "{\"name\": \"Broken\", \"source\": null, \"genreId\": 18}"
        )
        try expectFailure(idOnlyGenre, category: .validation, code: .invalidGenreIdentityPair)

        // 101 genres fails TOO_LARGE.
        let genres101 = Array(repeating: "{\"name\":\"G\",\"source\":null,\"genreId\":null}", count: 101).joined(separator: ",")
        let tooManyGenres = """
        {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"A","genres":[\(genres101)]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
        """
        try expectFailure(tooManyGenres, category: .tooLarge, code: .tooManyGenres)
    }

    // MARK: - Identity Graph, Aliases & Early Collision Rejection (Section 8)

    @Test func identityGraphAliasResolutionCollisionsAndAbandonment() throws {
        let context = BackupTestJSON.defaultRestoreContext()

        // Movie 42 and Series 42 (with aliases 00042 and 9) coexist with Season 42 and Episode 42.
        // Abandonment uses alias 9 while library uses alias 0042 -> resolved target matches -> ACCEPTED!
        let richAliasesJSON = """
        {
          "formatId": "bingee-backup",
          "schemaVersion": 3,
          "exportedAt": "2026-06-02T00:00:00Z",
          "data": {
            "media": [
              {
                "primaryRef": {"source": "TMDB", "externalId": "0042"},
                "externalRefs": [{"source": "TMDB", "externalId": "42"}, {"source": "TMDB", "externalId": "100"}],
                "mediaType": "MOVIE",
                "title": "Movie 42",
                "genres": []
              },
              {
                "primaryRef": {"source": "TMDB", "externalId": "9"},
                "externalRefs": [{"source": "TMDB", "externalId": "00042"}, {"source": "TMDB", "externalId": "9"}],
                "mediaType": "SERIES",
                "title": "Series 42",
                "genres": []
              }
            ],
            "seasons": [{
              "mediaRef": {"source": "TMDB", "externalId": "9"},
              "externalRef": {"source": "TMDB", "externalId": "042"},
              "seasonNumber": 0,
              "episodeCount": 1,
              "isKnownEmpty": false
            }],
            "episodes": [{
              "seasonRef": {"source": "TMDB", "externalId": "0042"},
              "externalRef": {"source": "TMDB", "externalId": "00042"},
              "episodeNumber": 1,
              "title": "Special"
            }],
            "library": [{"mediaRef":{"source":"TMDB","externalId":"0042"},"mediaType":"SERIES","addedAt":"2026-06-01T00:00:00Z"}],
            "movieProgress": [{
              "mediaRef": {"source": "TMDB", "externalId": "100"},
              "watchedAt": "2026-06-01T00:00:00Z"
            }],
            "seriesProgress": [],
            "abandonedSeries": [{
              "mediaRef": {"source": "TMDB", "externalId": "9"}
            }],
            "episodeProgress": [{
              "episodeRef": {"source": "TMDB", "externalId": "42"},
              "watchedAt": "2026-06-01T00:00:00Z"
            }],
            "ratings": [{
              "mediaRef": {"source": "TMDB", "externalId": "100"},
              "rating": 8,
              "ratedAt": "2026-06-01T00:00:00Z",
              "updatedAt": "2026-06-01T00:00:00Z"
            }],
            "preferences": {
              "notificationLeadDays": 1, "notifyMovieReleases": true, "notifySeasonPremieres": true, "notifyEpisodeAirings": true,
              "theme": "SYSTEM_DEFAULT", "language": "ENGLISH", "hideEpisodeSpoilers": false,
              "profileDisplayModes": {"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}
            }
          }
        }
        """
        let snap = try BackupCodec.importBackup(data: Data(richAliasesJSON.utf8), context: context)
        #expect(snap.media.count == 2)
        // Lexicographic primary for Movie ("100", "42") is "100"; for Series ("42", "9") is "42"!
        #expect(snap.media[0].metadata.aliases.primary.identifier.canonical == ExactText("100"))
        #expect(snap.media[0].metadata.aliases.primary.kind == .movie)
        #expect(snap.media[0].facts.movieViewing != nil)
        #expect(snap.media[0].facts.rating?.value == 8)
        #expect(snap.media[1].metadata.aliases.primary.identifier.canonical == ExactText("42"))
        #expect(snap.media[1].metadata.aliases.primary.kind == .tvSeries)
        #expect(snap.media[1].facts.membership != nil)
        #expect(snap.media[1].facts.isAbandoned)
        #expect(snap.seasons[0].identity.series == snap.media[1].metadata.aliases.primary)
        #expect(snap.episodes[0].viewing != nil)

        // Primary ref not in externalRefs -> VALIDATION.
        let missingPrimary = richAliasesJSON.replacingOccurrences(
            of: "\"primaryRef\": {\"source\": \"TMDB\", \"externalId\": \"0042\"}",
            with: "\"primaryRef\": {\"source\": \"TMDB\", \"externalId\": \"999\"}"
        )
        try expectFailure(missingPrimary, category: .validation, code: .primaryNotInAliases)

        // Alias-resolved personal fact collisions across library, movieProgress, ratings, abandonedSeries, episodeProgress.
        let dupLibrary = richAliasesJSON.replacingOccurrences(
            of: "\"library\": [{",
            with: "\"library\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"9\"},\"mediaType\":\"SERIES\",\"addedAt\":\"2026-06-01T00:00:00Z\"},{"
        )
        try expectFailure(dupLibrary, category: .duplicateIdentity, code: .duplicatePersonalFact)

        let dupMovieProgress = richAliasesJSON.replacingOccurrences(
            of: "\"movieProgress\": [{",
            with: "\"movieProgress\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"42\"},\"watchedAt\":\"2026-06-01T00:00:00Z\"},{"
        )
        try expectFailure(dupMovieProgress, category: .duplicateIdentity, code: .duplicatePersonalFact)

        let dupRating = richAliasesJSON.replacingOccurrences(
            of: "\"ratings\": [{",
            with: "\"ratings\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"42\"},\"mediaType\":\"MOVIE\",\"rating\":7,\"ratedAt\":\"2026-06-01T00:00:00Z\",\"updatedAt\":\"2026-06-01T00:00:00Z\"},{"
        )
        try expectFailure(dupRating, category: .duplicateIdentity, code: .duplicatePersonalFact)

        let dupAbandoned = richAliasesJSON.replacingOccurrences(
            of: "\"abandonedSeries\": [{",
            with: "\"abandonedSeries\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"42\"}},{"
        )
        try expectFailure(dupAbandoned, category: .duplicateIdentity, code: .duplicatePersonalFact)

        let dupEpisodeProgress = richAliasesJSON.replacingOccurrences(
            of: "\"episodeProgress\": [{",
            with: "\"episodeProgress\": [{\"episodeRef\":{\"source\":\"TMDB\",\"externalId\":\"00042\"},\"watchedAt\":\"2026-06-01T00:00:00Z\"},{"
        )
        try expectFailure(dupEpisodeProgress, category: .duplicateIdentity, code: .duplicatePersonalFact)

        // Untyped library/rating referencing ambiguous ID 42 (both movie and series exist) -> CONFLICTING_REFERENCE.
        let untypedLibraryJSON = richAliasesJSON.replacingOccurrences(
            of: "\"library\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"0042\"},\"mediaType\":\"SERIES\",\"addedAt\":\"2026-06-01T00:00:00Z\"}],",
            with: "\"library\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"0042\"},\"addedAt\":\"2026-06-01T00:00:00Z\"}],"
        )
        #expect(untypedLibraryJSON != richAliasesJSON)
        try expectFailure(untypedLibraryJSON, category: .conflictingReference, code: .ambiguousUntypedReference)

        // Kind mismatch (seriesProgress targeting movie-only alias 100) -> CONFLICTING_REFERENCE.
        let kindMismatch = richAliasesJSON.replacingOccurrences(
            of: "\"seriesProgress\": []",
            with: "\"seriesProgress\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"100\"},\"completedAt\":\"2026-06-01T00:00:00Z\"}]"
        )
        try expectFailure(kindMismatch, category: .conflictingReference, code: .mediaKindMismatch)

        // Nonexistent target -> MISSING_REFERENCE (distinct from CONFLICTING_REFERENCE).
        let missingTarget = richAliasesJSON.replacingOccurrences(
            of: "\"seriesProgress\": []",
            with: "\"seriesProgress\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"77777\"},\"completedAt\":\"2026-06-01T00:00:00Z\"}]"
        )
        try expectFailure(missingTarget, category: .missingReference, code: .missingMediaReference)

        // Abandoned series NOT in library -> VALIDATION.
        let abandonedWithoutLibrary = richAliasesJSON.replacingOccurrences(
            of: "\"library\": [{\"mediaRef\":{\"source\":\"TMDB\",\"externalId\":\"0042\"},\"mediaType\":\"SERIES\",\"addedAt\":\"2026-06-01T00:00:00Z\"}],",
            with: "\"library\": [],"
        )
        #expect(abandonedWithoutLibrary != richAliasesJSON)
        try expectFailure(abandonedWithoutLibrary, category: .validation, code: .abandonedSeriesNotInLibrary)

        // Known-empty season with episodes -> VALIDATION.
        let knownEmptyWithEpisodes = richAliasesJSON
            .replacingOccurrences(of: "\"episodeCount\": 1", with: "\"episodeCount\": 0")
            .replacingOccurrences(of: "\"isKnownEmpty\": false", with: "\"isKnownEmpty\": true")
        try expectFailure(knownEmptyWithEpisodes, category: .validation, code: .knownEmptySeasonHasEpisodes)

        // Favorite timestamp without isFavorite -> VALIDATION.
        let favTimestampOnly = richAliasesJSON.replacingOccurrences(
            of: "\"title\": \"Movie 42\",",
            with: "\"title\": \"Movie 42\",\"isFavorite\": false,\"favoriteAddedAt\": \"2026-06-01T00:00:00Z\","
        )
        try expectFailure(favTimestampOnly, category: .validation, code: .favoriteTimestampWithoutFavorite)

        // Rating updatedAt < ratedAt -> VALIDATION.
        let badRatingOrder = richAliasesJSON.replacingOccurrences(
            of: "\"updatedAt\": \"2026-06-01T00:00:00Z\"",
            with: "\"updatedAt\": \"2026-05-31T23:59:59.999999999Z\""
        )
        try expectFailure(badRatingOrder, category: .validation, code: .invalidRatingOrder)
    }

    // MARK: - Temporal, UTC+14 Cutoff & Unicode Semantics (Section 9)

    @Test func utcPlus14CutoffPreservesCivilDatesAcrossRestoreAndExport() throws {
        // 2026-11-28T10:00:00Z is Nov 29 in Pacific/Kiritimati (UTC+14) and Nov 28 in Pacific/Honolulu (UTC-10).
        let cutoffInstant = try #require(PortableInstant(iso8601: "2026-11-28T10:00:00Z"))
        let oneNanoEarly = try #require(cutoffInstant.adding(nanoseconds: -1))
        let honolulu = try #require(TimeZone(identifier: "Pacific/Honolulu"))
        let honoluluContext = RestoreValidationContext.make(restoreInstant: cutoffInstant, timeZone: honolulu)
        #expect(honoluluContext.restoreLocalDate == CivilDate(iso8601: "2026-11-28"))

        func backupWithWatchedDates(exportedAt: String, movieDate: String, seriesDate: String) -> Data {
            Data("""
            {
              "formatId": "bingee-backup",
              "schemaVersion": 3,
              "exportedAt": "\(exportedAt)",
              "data": {
                "media": [
                  {"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"e\\u0301 é 🎬\\u0000","releaseDate":"+999999999-12-31","genres":[]},
                  {"primaryRef":{"source":"TMDB","externalId":"2"},"externalRefs":[{"source":"TMDB","externalId":"2"}],"mediaType":"SERIES","title":"Series","releaseDate":"-999999999-01-01","genres":[]}
                ],
                "seasons": [], "episodes": [], "library": [],
                "movieProgress": [{"mediaRef":{"source":"TMDB","externalId":"1"},"watchedAt":"1969-12-31T23:59:59.999999999Z","watchedDate":"\(movieDate)"}],
                "seriesProgress": [{"mediaRef":{"source":"TMDB","externalId":"2"},"completedAt":"2026-11-28T12:00:00+02:00","watchedDate":"\(seriesDate)"}],
                "abandonedSeries": [], "episodeProgress": [], "ratings": [],
                "preferences": {"notificationLeadDays":0,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}
              }
            }
            """.utf8)
        }

        // Exact inclusive boundary passes and preserves original civil date 2026-11-29 (not converted to Honolulu Nov 28!).
        let atCutoff = backupWithWatchedDates(
            exportedAt: "2026-11-28T10:00:00Z",
            movieDate: "2026-11-29",
            seriesDate: "2026-11-29"
        )
        let accepted = try BackupCodec.importBackup(data: atCutoff, context: honoluluContext)
        #expect(accepted.media[0].facts.movieViewing?.watchedDate == CivilDate(iso8601: "2026-11-29"))
        #expect(accepted.media[1].facts.seriesCompletion?.watchedDate == CivilDate(iso8601: "2026-11-29"))
        // Verify watchedDate earlier than releaseDate (+999999999-12-31) is preserved, plus Unicode NFC/NFD + U+0000!
        #expect(accepted.media[0].metadata.releaseDate == CivilDate.max)
        #expect(accepted.media[1].metadata.releaseDate == CivilDate.min)
        #expect(accepted.media[0].metadata.title == ExactText("e\u{0301} \u{00E9} 🎬\u{0000}"))
        #expect(accepted.media[1].facts.seriesCompletion?.completedAt == cutoffInstant)
        #expect(accepted.normalizations.nonCanonicalInstantCount == 1)

        // 1 ns early in exportedAt -> REJECTED for both movie and series.
        let earlyExport = backupWithWatchedDates(
            exportedAt: oneNanoEarly.iso8601,
            movieDate: "2026-11-29",
            seriesDate: "2026-11-28"
        )
        try expectFailure(String(decoding: earlyExport, as: UTF8.self), category: .validation, code: .futureWatchedDate)

        let earlyExportSeries = backupWithWatchedDates(
            exportedAt: oneNanoEarly.iso8601,
            movieDate: "2026-11-28",
            seriesDate: "2026-11-29"
        )
        try expectFailure(String(decoding: earlyExportSeries, as: UTF8.self), category: .validation, code: .futureWatchedDate)

        // 1 ns early in restoreInstant -> REJECTED.
        let earlyRestoreContext = RestoreValidationContext(
            restoreInstant: oneNanoEarly,
            restoreLocalDate: CivilDate(iso8601: "2026-11-28")!
        )
        do {
            _ = try BackupCodec.importBackup(data: atCutoff, context: earlyRestoreContext)
            Issue.record("Expected futureWatchedDate when restoreInstant is 1ns early")
        } catch let failure as BackupFailure {
            #expect(failure.category == .validation)
            #expect(failure.code == .futureWatchedDate)
        }

        // The export clock governs eligibility independently of the receiving local day.
        let futureDate = try #require(CivilDate(iso8601: "2099-12-31"))
        let movieRef = MediaReference(kind: .movie, identifier: ExternalIdentifier(provider: .tmdb, literal: "1")!)
        let movieAliases = try #require(MediaAliases([movieRef]))
        let movieMeta = try #require(MediaItem.PortableMetadata(
            aliases: movieAliases,
            title: ExactText("Future Date Movie")
        ))
        let futureGraph = PortableBackupGraph(
            media: [
                .init(
                    metadata: movieMeta,
                    facts: .init(movieViewing: MovieViewing(
                        watchedAt: cutoffInstant,
                        watchedDate: futureDate
                    ))
                )
            ],
            preferences: accepted.preferences
        )
        let blocked = BackupExportEligibility(blockingReasons: [
            .watchedDateCutoff(exportedAt: cutoffInstant, earliestSafeExportAt: futureDate.utcPlus14Midnight)
        ])
        #expect(throws: BackupExportError.blocked(blocked)) {
            try BackupCodec.exportCanonicalV3(futureGraph, exportedAt: cutoffInstant)
        }
        let exportBytes = try BackupCodec.exportCanonicalV3(futureGraph, exportedAt: futureDate.utcPlus14Midnight)
        #expect(String(decoding: exportBytes, as: UTF8.self).contains("\"watchedDate\":\"2099-12-31\""))
    }

    // MARK: - TMDB Artwork Allowlist (Section 10)

    @Test func tmdbArtworkAllowlistExactValidationAndNormalization() throws {
        // Approved URLs across all 4 sizes and all 4 extensions (case-insensitive).
        let approved = [
            "https://image.tmdb.org/t/p/w300/abc123.jpg",
            "https://image.tmdb.org/t/p/w342/A_B-1.2.JPEG",
            "https://image.tmdb.org/t/p/w500/poster_01.Png",
            "https://image.tmdb.org/t/p/w780/still-99.wEbP"
        ]
        for url in approved {
            #expect(TMDBArtworkPolicy.evaluate(ExactText(url)) == .retained(ExactText(url)), "Expected retained: \(url)")
        }

        // Disallowed in-limit URLs normalize to strippedUnsupported.
        let unsupported = [
            "",
            "http://image.tmdb.org/t/p/w500/a.jpg",
            "HTTPS://image.tmdb.org/t/p/w500/a.jpg",
            "https://IMAGE.TMDB.ORG/t/p/w500/a.jpg",
            "https://image.tmdb.org:443/t/p/w500/a.jpg",
            "https://evil.image.tmdb.org/t/p/w500/a.jpg",
            "https://image.tmdb.org/t/p/original/a.jpg",
            "https://image.tmdb.org/t/p/w185/a.jpg",
            "https://image.tmdb.org/t/p/W500/a.jpg",
            "https://image.tmdb.org/t/p/w500/.jpg",
            "https://image.tmdb.org/t/p/w500/a.gif",
            "https://image.tmdb.org/t/p/w500/a.jpg?size=1",
            "https://image.tmdb.org/t/p/w500/a.jpg#frag",
            "https://image.tmdb.org/t/p/w500/sub/a.jpg",
            "https://image.tmdb.org/t/p/w500/a b.jpg",
            "https://image.tmdb.org/t/p/w500/café.jpg",
            "https://artwork.invalid/poster.jpg"
        ]
        for url in unsupported {
            #expect(TMDBArtworkPolicy.evaluate(ExactText(url)) == .strippedUnsupported, "Expected stripped: \(url)")
        }

        // Distinction between 2,048 UTF-16 unit limit (stripped if non-TMDB) vs 2,049 (VALIDATION urlTooLong) vs 8,193 (INVALID_STRUCTURE stringTooLong).
        let exact2048 = "https://artwork.invalid/" + String(repeating: "a", count: 2048 - 24)
        #expect(exact2048.utf16.count == 2048)
        #expect(TMDBArtworkPolicy.evaluate(ExactText(exact2048)) == .strippedUnsupported)

        let over2048 = exact2048 + "a"
        #expect(over2048.utf16.count == 2049)
        #expect(TMDBArtworkPolicy.evaluate(ExactText(over2048)) == .oversized)

        func backupWithPoster(_ poster: String) -> String {
            """
            {"formatId":"bingee-backup","schemaVersion":3,"exportedAt":"2026-06-02T00:00:00Z","data":{"media":[{"primaryRef":{"source":"TMDB","externalId":"1"},"externalRefs":[{"source":"TMDB","externalId":"1"}],"mediaType":"MOVIE","title":"A","posterUrl":"\(poster)","isFavorite":true,"genres":[]}],"seasons":[],"episodes":[],"library":[],"movieProgress":[],"seriesProgress":[],"abandonedSeries":[],"episodeProgress":[],"ratings":[],"preferences":{"notificationLeadDays":1,"notifyMovieReleases":true,"notifySeasonPremieres":true,"notifyEpisodeAirings":true,"theme":"SYSTEM_DEFAULT","language":"ENGLISH","hideEpisodeSpoilers":false,"profileDisplayModes":{"watchedMovies":"LIST","watchedTvSeries":"LIST","watchLaterMovies":"LIST","watchLaterTvSeries":"LIST","favoritesMovies":"LIST","favoritesTvSeries":"LIST"}}}}
            """
        }

        let strippedSnap = try BackupCodec.importBackup(
            data: Data(backupWithPoster(exact2048).utf8),
            context: BackupTestJSON.defaultRestoreContext()
        )
        #expect(strippedSnap.media[0].metadata.posterURL == nil)
        #expect(strippedSnap.media[0].facts.favorite != nil) // Personal facts preserved!
        #expect(strippedSnap.normalizations.unsupportedArtworkStrippedCount == 1)

        try expectFailure(backupWithPoster(over2048), category: .validation, code: .urlTooLong)

        let over8192 = "https://artwork.invalid/" + String(repeating: "a", count: 8193 - 24)
        try expectFailure(backupWithPoster(over8192), category: .invalidStructure, code: .stringTooLong)
    }

    // MARK: - Helpers

    private func expectFailure(
        _ json: String,
        category: BackupErrorCategory,
        code: BackupDiagnosticCode
    ) throws {
        do {
            _ = try BackupCodec.importBackup(data: Data(json.utf8), context: BackupTestJSON.defaultRestoreContext())
            Issue.record("Expected failure \(category.rawValue)/\(code.rawValue)")
        } catch let failure as BackupFailure {
            #expect(failure.category == category)
            #expect(failure.code == code)
        }
    }
}
