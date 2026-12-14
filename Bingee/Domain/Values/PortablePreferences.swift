public struct PortablePreferences: Hashable, Sendable {
    public enum Theme: String, CaseIterable, Sendable {
        case systemDefault = "SYSTEM_DEFAULT"
        case light = "LIGHT"
        case dark = "DARK"
    }

    public enum Language: String, CaseIterable, Sendable {
        case english = "ENGLISH"
        case italian = "ITALIAN"
    }

    public enum DisplayMode: String, CaseIterable, Sendable {
        case list = "LIST"
        case grid = "GRID"
    }

    public enum CollectionDisplayPreference: String, CaseIterable, Hashable, Sendable {
        case watchedMovies
        case watchedTvSeries
        case watchLaterMovies
        case watchLaterTvSeries
        case favoritesMovies
        case favoritesTvSeries
    }

    public enum NotificationLeadDays: Int32, CaseIterable, Sendable {
        case sameDay = 0
        case one = 1
        case three = 3
        case seven = 7
    }

    public struct DisplayModes: Hashable, Sendable {
        public let watchedMovies: DisplayMode
        public let watchedTvSeries: DisplayMode
        public let watchLaterMovies: DisplayMode
        public let watchLaterTvSeries: DisplayMode
        public let favoritesMovies: DisplayMode
        public let favoritesTvSeries: DisplayMode

        public init(
            watchedMovies: DisplayMode = .list,
            watchedTvSeries: DisplayMode = .list,
            watchLaterMovies: DisplayMode = .list,
            watchLaterTvSeries: DisplayMode = .list,
            favoritesMovies: DisplayMode = .list,
            favoritesTvSeries: DisplayMode = .list
        ) {
            self.watchedMovies = watchedMovies
            self.watchedTvSeries = watchedTvSeries
            self.watchLaterMovies = watchLaterMovies
            self.watchLaterTvSeries = watchLaterTvSeries
            self.favoritesMovies = favoritesMovies
            self.favoritesTvSeries = favoritesTvSeries
        }

        public subscript(_ preference: CollectionDisplayPreference) -> DisplayMode {
            switch preference {
            case .watchedMovies: watchedMovies
            case .watchedTvSeries: watchedTvSeries
            case .watchLaterMovies: watchLaterMovies
            case .watchLaterTvSeries: watchLaterTvSeries
            case .favoritesMovies: favoritesMovies
            case .favoritesTvSeries: favoritesTvSeries
            }
        }

        public func updating(_ preference: CollectionDisplayPreference, to mode: DisplayMode) -> DisplayModes {
            DisplayModes(
                watchedMovies: preference == .watchedMovies ? mode : watchedMovies,
                watchedTvSeries: preference == .watchedTvSeries ? mode : watchedTvSeries,
                watchLaterMovies: preference == .watchLaterMovies ? mode : watchLaterMovies,
                watchLaterTvSeries: preference == .watchLaterTvSeries ? mode : watchLaterTvSeries,
                favoritesMovies: preference == .favoritesMovies ? mode : favoritesMovies,
                favoritesTvSeries: preference == .favoritesTvSeries ? mode : favoritesTvSeries
            )
        }
    }

    public func updating(displayModes: DisplayModes) -> PortablePreferences {
        PortablePreferences(
            theme: theme,
            language: language,
            hideEpisodeSpoilers: hideEpisodeSpoilers,
            displayModes: displayModes,
            notificationLeadDays: notificationLeadDays,
            notifyMovieReleases: notifyMovieReleases,
            notifySeasonPremieres: notifySeasonPremieres,
            notifyEpisodeAirings: notifyEpisodeAirings
        )
    }

    public let theme: Theme
    public let language: Language
    public let hideEpisodeSpoilers: Bool
    public let displayModes: DisplayModes
    public let notificationLeadDays: NotificationLeadDays
    public let notifyMovieReleases: Bool
    public let notifySeasonPremieres: Bool
    public let notifyEpisodeAirings: Bool

    public init(
        theme: Theme = .systemDefault,
        language: Language = .english,
        hideEpisodeSpoilers: Bool = false,
        displayModes: DisplayModes = DisplayModes(),
        notificationLeadDays: NotificationLeadDays,
        notifyMovieReleases: Bool,
        notifySeasonPremieres: Bool,
        notifyEpisodeAirings: Bool
    ) {
        self.theme = theme
        self.language = language
        self.hideEpisodeSpoilers = hideEpisodeSpoilers
        self.displayModes = displayModes
        self.notificationLeadDays = notificationLeadDays
        self.notifyMovieReleases = notifyMovieReleases
        self.notifySeasonPremieres = notifySeasonPremieres
        self.notifyEpisodeAirings = notifyEpisodeAirings
    }
}
