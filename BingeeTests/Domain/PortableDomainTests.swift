import Testing
@testable import Bingee

struct PortableDomainTests {
    @Test(arguments: [
        "", "0", "000", "-1", "+1", " 1", "1\n", "1.0", "1e0", "１", "١",
        "9223372036854775808", "9223372036854776000"
    ])
    func rejectsInvalidTMDBIdentifier(_ literal: String) {
        #expect(ExternalIdentifier(provider: .tmdb, literal: literal) == nil)
    }

    @Test func normalizedIdentityCollisionsAndWireSpelling() throws {
        let padded = try #require(ExternalIDSpelling(provider: .tmdb, literal: "001"))
        let plain = try #require(ExternalIDSpelling(provider: .tmdb, literal: "1"))
        #expect(padded.literal.string == "001")
        #expect(Set([padded, plain]).count == 2)
        #expect(padded.identifier == plain.identifier)
        #expect(padded.identifier.hashValue == plain.identifier.hashValue)
        let movie = MediaReference(kind: .movie, identifier: padded.identifier)
        let series = MediaReference(kind: .tvSeries, identifier: plain.identifier)
        #expect(Set([movie, series]).count == 2)
        #expect([series, movie].sorted() == [movie, series])
        #expect(SeasonReference(identifier: padded.identifier) == SeasonReference(identifier: plain.identifier))
        #expect(EpisodeReference(identifier: padded.identifier) == EpisodeReference(identifier: plain.identifier))
        #expect(MediaAliases([movie, MediaReference(kind: .movie, identifier: plain.identifier)]) == nil)
        #expect(MediaAliases([movie, series]) == nil)
        #expect(ExternalIdentifier(provider: .tmdb, literal: "0009223372036854775807")?.canonical.string == "9223372036854775807")
        #expect(ExternalIdentifier(provider: .tmdb, literal: String(repeating: "0", count: 8191) + "1") == plain.identifier)
        #expect(ExternalIdentifier(provider: .tmdb, literal: String(repeating: "0", count: 8192) + "1") == nil)
    }

    @Test func providerNamespacesAndDeterministicAliases() throws {
        let one = try #require(ExternalIdentifier(provider: .tmdb, literal: "1"))
        let two = try #require(ExternalIdentifier(provider: .tmdb, literal: "2"))
        let ten = try #require(ExternalIdentifier(provider: .tmdb, literal: "10"))
        let opaque = try #require(ExternalIdentifier(provider: .tvTime, literal: "001"))
        let otherProvider = try #require(ExternalIdentifier(provider: .tvdb, literal: "1"))
        let imdb = try #require(ExternalIdentifier(provider: .imdb, literal: "tt0000001"))
        #expect(opaque.canonical.string == "001")
        #expect(imdb.canonical.string == "tt0000001")
        #expect(one != otherProvider)
        #expect(opaque != ExternalIdentifier(provider: .tvTime, literal: "1"))
        #expect(Set([ExternalIdentifier(provider: .tvTime, literal: "é"),
                     ExternalIdentifier(provider: .tvTime, literal: "e\u{301}")]).count == 2)
        let refs = [two, ten, one].map { MediaReference(kind: .tvSeries, identifier: $0) }
        let aliases = try #require(MediaAliases(refs))
        #expect(aliases.references.map(\.identifier) == [one, ten, two])
        #expect(aliases.primary == refs[2])
        #expect(MediaAliases(Array(refs.reversed())) == aliases)
        #expect(MediaAliases([]) == nil)
        #expect(MediaKind(portableName: "SERIES") == .tvSeries)
        #expect(MediaKind.movie.portableName == "MOVIE")
        #expect(MediaKind(portableName: "tvSeries") == nil)
        #expect(MediaKind.tvSeries.rawValue == "tvSeries")
    }

    @Test func parentAndPositionNamespaces() throws {
        let id = try #require(ExternalIdentifier(provider: .tmdb, literal: "1"))
        let season = SeasonReference(identifier: id)
        let episode = EpisodeReference(identifier: id)
        #expect(ObjectIdentifier(type(of: season)) != ObjectIdentifier(type(of: episode)))
        #expect(Set([season, SeasonReference(identifier: id)]).count == 1)
        #expect(Set([episode, EpisodeReference(identifier: id)]).count == 1)
        let seasonNumber = try #require(SeasonNumber(0))
        let episodeNumber = try #require(EpisodeNumber(1))
        let series = MediaReference(kind: .tvSeries, identifier: id)
        let movie = MediaReference(kind: .movie, identifier: id)
        #expect(SeasonIdentity(reference: season, series: movie, number: seasonNumber) == nil)
        #expect(SeasonIdentity(reference: season, series: series, number: seasonNumber)?.series == series)
        #expect(EpisodeIdentity(reference: episode, season: season, number: episodeNumber).season == season)
        #expect(SeasonNumber(-1) == nil)
        #expect(EpisodeNumber(0) == nil)
        #expect(SeasonNumber(.max)?.value == Int32.max)
        #expect(EpisodeNumber(.max)?.value == Int32.max)
        let laterSeason = try #require(SeasonNumber(10))
        let laterEpisode = try #require(EpisodeNumber(10))
        #expect(seasonNumber < laterSeason)
        #expect(episodeNumber < laterEpisode)
        #expect(ObjectIdentifier(MediaLocalID.self) != ObjectIdentifier(SeasonLocalID.self))
        #expect(ObjectIdentifier(SeasonLocalID.self) != ObjectIdentifier(EpisodeLocalID.self))
        #expect(SeasonLocalID(.max).value == Int64.max)
        #expect(EpisodeLocalID(.min).value == Int64.min)
    }

    @Test func exactUnicodeEqualityHashingAndLengths() {
        let composed = ExactText("é")
        let decomposed = ExactText("e\u{301}")
        let other = ExactText("\u{00E9}")
        let emoji = ExactText("👩‍💻e\u{301}")
        #expect(composed.string == decomposed.string)
        #expect(composed != decomposed)
        #expect(composed == other)
        #expect(composed.hashValue == other.hashValue)
        #expect(Set([composed, decomposed, other]).count == 2)
        #expect(Array(decomposed.string.utf8) == [101, 204, 129])
        #expect(Array(emoji.string.unicodeScalars.map(\.value)) == [0x1F469, 0x200D, 0x1F4BB, 0x65, 0x301])
        #expect(emoji.utf16Count == 7)
        #expect(ExactText(String(repeating: "🎬", count: 4096)).utf16Count == 8192)
        #expect([composed, decomposed].sorted() == [decomposed, composed])
    }

    @Test func exactNumericDomainBoundaries() throws {
        #expect(RuntimeMinutes(1)?.value == 1)
        #expect(RuntimeMinutes(.max)?.value == Int32.max)
        #expect(RuntimeMinutes(0) == nil)
        #expect(RuntimeMinutes(.min) == nil)
        #expect(Int32(exactly: Int64(2_147_483_648)) == nil)
        #expect(Int32(exactly: Int64(-2_147_483_649)) == nil)
        let genre = try #require(GenreIdentity(provider: .tmdb, id: Int64.max))
        #expect(genre.id == 9_223_372_036_854_775_807)
        #expect(GenreIdentity(provider: .tmdb, id: 0) == nil)
        #expect(GenreIdentity(provider: .tmdb, id: .min) == nil)
        #expect(genre != GenreIdentity(provider: .tvdb, id: .max))
        #expect(Int64("9223372036854775808") == nil)
        #expect(Int64("9223372036854776000") == nil)
        let legacy = try #require(GenreLabel(name: ExactText("Drama"), identity: nil))
        let canonical = try #require(GenreLabel(name: legacy.name, identity: genre))
        #expect(legacy.identity == nil)
        #expect(legacy != canonical)
        #expect(GenreLabel(name: ExactText("\u{001C}\u{00A0}"), identity: nil) == nil)
        #expect(GenreLabel(name: ExactText(String(repeating: "🎬", count: 4096)), identity: nil) != nil)
        #expect(GenreLabel(name: ExactText(String(repeating: "🎬", count: 4097)), identity: nil) == nil)
    }

    @Test func distinctPersonalFactsAndImportOnlyMetadata() throws {
        let earlier = try #require(PortableInstant(iso8601: "1970-01-01T00:00:00Z"))
        let later = try #require(earlier.adding(nanoseconds: 1))
        let day = try #require(CivilDate(iso8601: "1969-12-31"))
        let release = try #require(CivilDate(iso8601: "1970-01-01"))
        let rating = try #require(PersonalRating(value: 10, ratedAt: earlier, updatedAt: later))
        #expect(rating.ratedAt == earlier)
        #expect(rating.updatedAt == later)
        #expect(PersonalRating(value: 1, ratedAt: earlier, updatedAt: earlier) != nil)
        #expect(PersonalRating(value: 0, ratedAt: earlier, updatedAt: later) == nil)
        #expect(PersonalRating(value: 11, ratedAt: earlier, updatedAt: later) == nil)
        #expect(PersonalRating(value: 10, ratedAt: later, updatedAt: earlier) == nil)
        #expect(LibraryMembership(addedAt: earlier).addedAt == earlier)
        #expect(Favorite(addedAt: nil).addedAt == nil)
        #expect(Favorite(addedAt: later).addedAt == later)
        #expect(MovieViewing(watchedAt: later, watchedDate: day).watchedDate == day)
        #expect(EpisodeViewing(watchedAt: later).watchedAt == later)
        #expect(SeriesCompletion(completedAt: earlier, watchedDate: day).watchedDate == day)

        let id = try #require(ExternalIdentifier(provider: .tmdb, literal: "1399"))
        let aliases = try #require(MediaAliases([MediaReference(kind: .tvSeries, identifier: id)]))
        let runtime = try #require(RuntimeMinutes(45))
        let genre = try #require(GenreLabel(name: ExactText("Legacy"), identity: nil))
        let otherGenre = try #require(GenreLabel(name: ExactText("Drama"), identity: GenreIdentity(provider: .tmdb, id: 18)))
        let metadata = try #require(MediaItem.PortableMetadata(
            aliases: aliases, title: ExactText("Série"), releaseDate: release, runtime: runtime, genres: [genre, otherGenre]
        ))
        #expect(metadata.runtime == runtime)
        #expect(metadata.genres == [genre, otherGenre])
        #expect(day < release)
        #expect(MediaItem.PortableMetadata(aliases: aliases, title: ExactText("Se\u{301}rie"))?.title != metadata.title)
        #expect(MediaItem.PortableMetadata(aliases: aliases, title: ExactText(" ")) == nil)
        #expect(MediaItem.PortableMetadata(aliases: aliases, title: ExactText("Synthetic"), genres: Array(repeating: genre, count: 101)) == nil)
    }

    @Test func episodeCoverageEvidence() throws {
        let unknown = try #require(SeasonCoverage(declaredEpisodeCount: 0))
        let empty = try #require(SeasonCoverage(declaredEpisodeCount: 0, isKnownEmpty: true))
        let populated = try #require(SeasonCoverage(declaredEpisodeCount: 2))
        #expect(!unknown.hasCompleteCoverage(storedEpisodeCount: 0))
        #expect(empty.hasCompleteCoverage(storedEpisodeCount: 0))
        #expect(!empty.hasCompleteCoverage(storedEpisodeCount: 1))
        #expect(!populated.hasCompleteCoverage(storedEpisodeCount: 1))
        #expect(populated.hasCompleteCoverage(storedEpisodeCount: 2))
        #expect(!populated.hasCompleteCoverage(storedEpisodeCount: 3))
        #expect(SeasonCoverage(declaredEpisodeCount: -1) == nil)
        #expect(SeasonCoverage(declaredEpisodeCount: 1, isKnownEmpty: true) == nil)
        #expect(SeasonCoverage(declaredEpisodeCount: .max)?.declaredEpisodeCount == Int32.max)
    }

    @Test func portablePreferenceChoices() {
        #expect(PortablePreferences.Theme.allCases.map(\.rawValue) == ["SYSTEM_DEFAULT", "LIGHT", "DARK"])
        #expect(PortablePreferences.Language.allCases.map(\.rawValue) == ["ENGLISH", "ITALIAN"])
        #expect(PortablePreferences.DisplayMode.allCases.map(\.rawValue) == ["LIST", "GRID"])
        #expect(PortablePreferences.NotificationLeadDays.allCases.map(\.rawValue) == [0, 1, 3, 7])
        #expect(PortablePreferences.NotificationLeadDays(rawValue: 2) == nil)
        let modes = PortablePreferences.DisplayModes(watchedTvSeries: .grid, favoritesMovies: .grid)
        #expect(modes.watchedMovies == .list)
        #expect(modes.watchedTvSeries == .grid)
        #expect(modes.watchLaterMovies == .list)
        #expect(modes.watchLaterTvSeries == .list)
        #expect(modes.favoritesMovies == .grid)
        #expect(modes.favoritesTvSeries == .list)
        let settings = PortablePreferences(
            notificationLeadDays: .three, notifyMovieReleases: true,
            notifySeasonPremieres: false, notifyEpisodeAirings: true
        )
        #expect(settings.theme == .systemDefault)
        #expect(settings.language == .english)
        #expect(!settings.hideEpisodeSpoilers)
        #expect(settings.displayModes == PortablePreferences.DisplayModes())
        #expect(settings.notifyMovieReleases && !settings.notifySeasonPremieres && settings.notifyEpisodeAirings)
    }
}
