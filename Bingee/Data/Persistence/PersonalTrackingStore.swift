import Foundation
import GRDB

extension WriteFence {
    func accepts(_ incoming: WriteFence, reset: () -> Void) -> Bool {
        guard (generation, revision ?? -1) <= (incoming.generation, incoming.revision ?? -1) else { return false }
        if generation != incoming.generation { reset() }
        return true
    }
}

struct FencedValue<Value: Equatable & Sendable>: Equatable, Sendable {
    let value: Value
    let generation: Int64
    let revision: Int64

    var fence: WriteFence { WriteFence(generation: generation, language: nil, revision: revision) }

    init(value: Value, generation: Int64, revision: Int64) {
        self.value = value
        self.generation = generation
        self.revision = revision
    }

    init(_ value: Value, in db: Database) throws {
        self.value = value
        (generation, revision) = try PersonalTrackingStore.fetchCoordinationCoordinates(db)
    }

    func precedes(_ other: Self) -> Bool {
        !PersonalTrackingStore.isCoordinateAtLeast((generation, revision), (other.generation, other.revision))
    }
}

/// Offline-first transactional store for M2.01 (membership & favorites),
/// M2.02 (personal ratings), M2.03 (movie tracking), and M2.04–M2.06
/// (episode/season tracking, coverage/completion, abandonment/resume,
/// exact episode date editing, and conditional Undo).
/// Independent of SwiftUI screens, networking, and TMDB requests.
struct PersonalTrackingStore: Sendable {
    let database: AppDatabase
    let clock: @Sendable () -> PortableInstant
    let timeZone: @Sendable () -> TimeZone
    let refreshHub: ProjectionRefreshHub

    init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> PortableInstant = BackupSystemClock.now,
        timeZone: @escaping @Sendable () -> TimeZone = { .autoupdatingCurrent },
        refreshHub: ProjectionRefreshHub = ProjectionRefreshHub()
    ) {
        self.database = database
        self.clock = clock
        self.timeZone = timeZone
        self.refreshHub = refreshHub
    }

    /// Deterministically notifies active collection and Continue Watching observers to re-evaluate
    /// against the current injected clock and timezone (e.g. civil-day rollover without DB mutations).
    func refreshProjections() {
        refreshHub.notify()
    }

    static func isCoordinateAtLeast(
        _ candidate: (generation: Int64, revision: Int64),
        _ previous: (generation: Int64, revision: Int64)
    ) -> Bool {
        (candidate.generation, candidate.revision) >= (previous.generation, previous.revision)
    }

    static func shouldEmit<Value: Equatable>(
        _ candidate: Value,
        after previous: Value?,
        coordinates: (Value) -> (generation: Int64, revision: Int64)
    ) -> Bool {
        guard let previous else { return true }
        return isCoordinateAtLeast(coordinates(candidate), coordinates(previous))
            && candidate != previous
    }

    // MARK: - M2.01: Library Membership

    /// Adds a known title to the library. Repeated adds preserve the existing `addedAt` instant.
    func addToLibrary(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> LibraryMembership {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            if let existing = try Self.fetchMembership(db, mediaID: mediaID) {
                return (existing, false)
            }
            let membership = LibraryMembership(addedAt: now())
            try db.execute(
                sql: "INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [mediaID.value, membership.addedAt.epochSeconds, membership.addedAt.nanoseconds]
            )
            return (membership, true)
        }
    }

    /// Atomically persists basic metadata (or updates/coalesces an existing title) and library membership.
    /// Repeated adds preserve existing `addedAt`, local `MediaLocalID`, protected `retained_media`,
    /// and all independent personal facts.
    func addToLibrary(
        metadata: MediaItem.PortableMetadata,
        expecting fence: WriteFence? = nil
    ) async throws -> (localID: MediaLocalID, membership: LibraryMembership) {
        let sanitized = try Self.sanitizeLocalMetadata(metadata)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            let (mediaID, mediaMutated) = try Self.ensureMedia(db, metadata: sanitized)
            if let existing = try Self.fetchMembership(db, mediaID: mediaID) {
                return ((mediaID, existing), mediaMutated)
            }
            let membership = LibraryMembership(addedAt: now())
            try db.execute(
                sql: "INSERT INTO library_membership (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [mediaID.value, membership.addedAt.epochSeconds, membership.addedAt.nanoseconds]
            )
            return ((mediaID, membership), true)
        }
    }

    /// Removes library membership and cascades abandonment removal while preserving favorites,
    /// ratings, viewing progress, completion records, metadata, and imported retention.
    @discardableResult
    func removeFromLibrary(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM library_membership WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    func membership(for reference: MediaReference) async throws -> LibraryMembership? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let kind = reference.kind
        return try await database.read { db in
            try Self.fetchMembership(db, kind: kind, externalID: externalID)
        }
    }

    func observeMembership(for reference: MediaReference) -> AsyncValueObservation<LibraryMembership?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbExternalID(reference.identifier)
            return try Self.fetchMembership(db, kind: reference.kind, externalID: externalID)
        }
    }

    func memberships(kind: MediaKind? = nil) async throws -> [LibraryMemberEntry] {
        try await database.read { db in
            try Self.fetchMemberships(db, kind: kind)
        }
    }

    /// Reads all TMDB `MediaReference` aliases belonging to current library members.
    func memberReferences(kind: MediaKind? = nil) async throws -> Set<MediaReference> {
        try await database.read { db in
            try Self.fetchMemberReferences(db, kind: kind)
        }
    }

    typealias MembershipState = FencedValue<Set<MediaReference>>

    private static func membershipState(_ db: Database) throws -> MembershipState {
        try MembershipState(fetchMemberReferences(db, kind: nil), in: db)
    }

    func membershipState() async throws -> MembershipState {
        try await database.read(Self.membershipState)
    }

    func observeMemberReferences() -> AsyncValueObservation<MembershipState> {
        database.observeDistinct(Self.membershipState)
    }

    func observePreferenceEdits() -> AsyncValueObservation<FencedValue<PortablePreferences>> {
        database.observeDistinct { db in
            try FencedValue(PortableStore.preferences(db), in: db)
        }
    }

    // MARK: - M2.01: Independent Favorites

    /// Marks a known title as favorite independently of library membership.
    /// Repeated favorite-on preserves the existing favorite timestamp (including unknown `nil` timestamps).
    func addFavorite(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Favorite {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            if let existing = try Self.fetchFavorite(db, mediaID: mediaID) {
                return (existing, false)
            }
            let addedAt = now()
            try db.execute(
                sql: "INSERT INTO favorites (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [mediaID.value, addedAt.epochSeconds, addedAt.nanoseconds]
            )
            return (Favorite(addedAt: addedAt), true)
        }
    }

    /// Atomically persists basic metadata (without adding to library) and marks the title favorite.
    func addFavorite(
        metadata: MediaItem.PortableMetadata,
        expecting fence: WriteFence? = nil
    ) async throws -> (localID: MediaLocalID, favorite: Favorite) {
        let sanitized = try Self.sanitizeLocalMetadata(metadata)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            let (mediaID, mediaMutated) = try Self.ensureMedia(db, metadata: sanitized)
            if let existing = try Self.fetchFavorite(db, mediaID: mediaID) {
                return ((mediaID, existing), mediaMutated)
            }
            let addedAt = now()
            try db.execute(
                sql: "INSERT INTO favorites (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [mediaID.value, addedAt.epochSeconds, addedAt.nanoseconds]
            )
            return ((mediaID, Favorite(addedAt: addedAt)), true)
        }
    }

    /// Clears favorite state and its timestamp without altering membership or other personal facts.
    @discardableResult
    func removeFavorite(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM favorites WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    /// Atomically toggles favorite state on a known title. Returns the new `Favorite` or `nil` when cleared.
    func toggleFavorite(
        reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Favorite? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            if try Self.fetchFavorite(db, mediaID: mediaID) != nil {
                try db.execute(sql: "DELETE FROM favorites WHERE media_id = ?", arguments: [mediaID.value])
                return (nil, true)
            }
            let addedAt = now()
            try db.execute(
                sql: "INSERT INTO favorites (media_id, added_s, added_ns) VALUES (?, ?, ?)",
                arguments: [mediaID.value, addedAt.epochSeconds, addedAt.nanoseconds]
            )
            return (Favorite(addedAt: addedAt), true)
        }
    }

    func favorite(for reference: MediaReference) async throws -> Favorite? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let kind = reference.kind
        return try await database.read { db in
            try Self.fetchFavorite(db, kind: kind, externalID: externalID)
        }
    }

    func observeFavorite(for reference: MediaReference) -> AsyncValueObservation<Favorite?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbExternalID(reference.identifier)
            return try Self.fetchFavorite(db, kind: reference.kind, externalID: externalID)
        }
    }

    /// Reads independent favorites sorted per DOMAIN-LIB-002.
    func favorites(kind: MediaKind? = nil) async throws -> [FavoriteEntry] {
        try await database.read { db in
            try Self.fetchFavorites(db, kind: kind)
        }
    }

    // MARK: - M2.02: Personal Ratings

    func rating(for reference: MediaReference) async throws -> PersonalRating? {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        let kind = reference.kind
        return try await database.read { db in
            try Self.fetchRating(db, kind: kind, externalID: externalID)
        }
    }

    func observeRating(for reference: MediaReference) -> AsyncValueObservation<PersonalRating?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbExternalID(reference.identifier)
            return try Self.fetchRating(db, kind: reference.kind, externalID: externalID)
        }
    }

    /// Sets or updates a personal rating (1...10) independently of membership and viewing state.
    /// Preserves `ratedAt`, clamps `updatedAt = max(previousUpdatedAt, now)`, and is a no-op for the same value.
    func setRating(
        _ value: Int32,
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> PersonalRating {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        guard (1...10).contains(value) else {
            throw PersonalTrackingError.invalidRating(value)
        }
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            let outcome = try Self.upsertRating(db, mediaID: mediaID, value: value, now: now)
            return (outcome.rating, outcome.didMutate)
        }
    }

    /// Atomically persists basic metadata (without adding to library) and sets a personal rating (1...10).
    func setRating(
        _ value: Int32,
        metadata: MediaItem.PortableMetadata,
        expecting fence: WriteFence? = nil
    ) async throws -> (localID: MediaLocalID, rating: PersonalRating) {
        guard (1...10).contains(value) else {
            throw PersonalTrackingError.invalidRating(value)
        }
        let sanitized = try Self.sanitizeLocalMetadata(metadata)
        let now = clock
        return try await database.writeConditional(expecting: fence) { db in
            let (mediaID, mediaMutated) = try Self.ensureMedia(db, metadata: sanitized)
            let (rating, ratingMutated) = try Self.upsertRating(db, mediaID: mediaID, value: value, now: now)
            return ((mediaID, rating), mediaMutated || ratingMutated)
        }
    }

    /// Removes only the personal rating row without modifying other personal facts or metadata.
    @discardableResult
    func removeRating(
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbExternalID(reference.identifier)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: reference.kind, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM ratings WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    // MARK: - M2.03: Movie Tracking

    func movieViewing(for reference: MediaReference) async throws -> MovieViewing? {
        let externalID = try Self.tmdbMovieExternalID(reference)
        return try await database.read { db in
            try Self.fetchMovieViewing(db, externalID: externalID)
        }
    }

    func observeMovieViewing(for reference: MediaReference) -> AsyncValueObservation<MovieViewing?> {
        database.observeDistinct { db in
            let externalID = try Self.tmdbMovieExternalID(reference)
            return try Self.fetchMovieViewing(db, externalID: externalID)
        }
    }

    /// Marks a known movie watched at the current instant (DOMAIN-PROGRESS-003).
    /// When `watchedDate` is omitted (`nil`), any existing manual viewing date is preserved.
    /// When provided, the manual viewing date is validated against known `releaseDate` and `today`.
    func markMovieWatched(
        reference: MediaReference,
        watchedDate: MovieWatchedDateSelection? = nil,
        expecting fence: WriteFence? = nil
    ) async throws -> MovieViewing {
        let externalID = try Self.tmdbMovieExternalID(reference)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let movie = try Self.resolveMovieRow(db, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            let outcome = try Self.applyMarkMovieWatched(
                db,
                mediaID: movie.id,
                releaseDate: movie.releaseDate,
                watchedDate: watchedDate,
                now: now(),
                timeZone: zone()
            )
            return (outcome.viewing, outcome.didMutate)
        }
    }

    /// Atomically persists basic movie metadata (without adding to library) and marks the movie watched.
    func markMovieWatched(
        metadata: MediaItem.PortableMetadata,
        watchedDate: MovieWatchedDateSelection? = nil,
        expecting fence: WriteFence? = nil
    ) async throws -> (localID: MediaLocalID, viewing: MovieViewing) {
        let kind = metadata.aliases.primary.kind
        guard kind == .movie else {
            throw PersonalTrackingError.invalidMediaKind(expected: .movie, actual: kind)
        }
        let sanitized = try Self.sanitizeLocalMetadata(metadata)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            let (mediaID, mediaMutated) = try Self.ensureMedia(db, metadata: sanitized)
            let releaseDate = try Self.fetchReleaseDate(db, mediaID: mediaID)
            let (viewing, viewingMutated) = try Self.applyMarkMovieWatched(
                db,
                mediaID: mediaID,
                releaseDate: releaseDate,
                watchedDate: watchedDate,
                now: now(),
                timeZone: zone()
            )
            return ((mediaID, viewing), mediaMutated || viewingMutated)
        }
    }

    /// Sets an explicit manual viewing date on a movie (today, release date, or custom civil date).
    /// Preserves existing `watchedAt` when already watched, or creates a viewing record at `now` if absent.
    func setMovieWatchedDate(
        _ selection: MovieWatchedDateSelection,
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> MovieViewing {
        let externalID = try Self.tmdbMovieExternalID(reference)
        let now = clock
        let zone = timeZone
        return try await database.writeConditional(expecting: fence) { db in
            guard let movie = try Self.resolveMovieRow(db, externalID: externalID) else {
                throw PersonalTrackingError.titleNotFound(reference)
            }
            let instant = now()
            let today = try Self.resolveToday(instant, timeZone: zone())
            let resolvedDate = try selection.resolve(releaseDate: movie.releaseDate, today: today)

            if let existing = try Self.fetchMovieViewing(db, mediaID: movie.id) {
                if existing.watchedDate == resolvedDate {
                    return (existing, false)
                }
                try db.execute(
                    sql: "UPDATE movie_viewing SET watched_day = ? WHERE media_id = ?",
                    arguments: [resolvedDate.epochDay, movie.id.value]
                )
                return (MovieViewing(watchedAt: existing.watchedAt, watchedDate: resolvedDate), true)
            }

            try db.execute(
                sql: "INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, ?, ?)",
                arguments: [movie.id.value, instant.epochSeconds, instant.nanoseconds, resolvedDate.epochDay]
            )
            return (MovieViewing(watchedAt: instant, watchedDate: resolvedDate), true)
        }
    }

    /// Clears only the manual viewing date while preserving `watchedAt`.
    /// Returns `nil` without mutating when the movie is not watched.
    @discardableResult
    func clearMovieWatchedDate(
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> MovieViewing? {
        let externalID = try Self.tmdbMovieExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .movie, externalID: externalID),
                  let existing = try Self.fetchMovieViewing(db, mediaID: mediaID)
            else {
                return (nil, false)
            }
            guard existing.watchedDate != nil else {
                return (existing, false)
            }
            try db.execute(
                sql: "UPDATE movie_viewing SET watched_day = NULL WHERE media_id = ?",
                arguments: [mediaID.value]
            )
            return (MovieViewing(watchedAt: existing.watchedAt, watchedDate: nil), true)
        }
    }

    /// Removes only the movie viewing record while preserving membership, favorites, ratings, and metadata.
    @discardableResult
    func markMovieUnwatched(
        for reference: MediaReference,
        expecting fence: WriteFence? = nil
    ) async throws -> Bool {
        let externalID = try Self.tmdbMovieExternalID(reference)
        return try await database.writeConditional(expecting: fence) { db in
            guard let mediaID = try Self.resolveMediaID(db, kind: .movie, externalID: externalID) else {
                return (false, false)
            }
            try db.execute(sql: "DELETE FROM movie_viewing WHERE media_id = ?", arguments: [mediaID.value])
            let removed = db.changesCount > 0
            return (removed, removed)
        }
    }

    // MARK: - Internal Transactional Helpers

    static func tmdbExternalID(_ identifier: ExternalIdentifier) throws -> Int64 {
        guard identifier.provider == .tmdb else {
            throw PersonalTrackingError.unsupportedProvider(identifier.provider)
        }
        guard let value = Int64(identifier.canonical.string), value > 0 else {
            throw PersistenceError.invalidRecord
        }
        return value
    }

    static func tmdbMovieExternalID(_ reference: MediaReference) throws -> Int64 {
        guard reference.kind == .movie else {
            throw PersonalTrackingError.invalidMediaKind(expected: .movie, actual: reference.kind)
        }
        return try tmdbExternalID(reference.identifier)
    }

    static func resolveToday(_ instant: PortableInstant, timeZone: TimeZone) throws -> CivilDate {
        guard let today = instant.civilDate(in: timeZone) else {
            throw PersonalTrackingError.clockOutOfCivilDateRange
        }
        return today
    }

    static func sanitizeLocalMetadata(
        _ metadata: MediaItem.PortableMetadata
    ) throws -> MediaItem.PortableMetadata {
        let kind = metadata.aliases.primary.kind
        for ref in metadata.aliases.references {
            _ = try tmdbExternalID(ref.identifier)
        }
        for genre in metadata.genres {
            if let identity = genre.identity, identity.provider != .tmdb {
                throw PersonalTrackingError.unsupportedProvider(identity.provider)
            }
        }
        // Positive series runtime is import-only (v2_media_integrity / D-02 Option A).
        if kind == .tvSeries && metadata.runtime != nil {
            throw PersonalTrackingError.invalidMetadata
        }
        let sanitizedPoster: ExactText?
        switch TMDBArtworkPolicy.evaluate(metadata.posterURL) {
        case .absent, .strippedUnsupported:
            sanitizedPoster = nil
        case .retained(let url):
            sanitizedPoster = url
        case .oversized:
            throw PersonalTrackingError.invalidMetadata
        }
        guard let rebuilt = MediaItem.PortableMetadata(
            aliases: metadata.aliases,
            title: metadata.title,
            originalTitle: metadata.originalTitle,
            overview: metadata.overview,
            posterURL: sanitizedPoster,
            releaseDate: metadata.releaseDate,
            releaseYear: metadata.releaseYear,
            runtime: metadata.runtime,
            genres: metadata.genres
        ) else {
            throw PersonalTrackingError.invalidMetadata
        }
        return rebuilt
    }

    static func resolveMediaID(
        _ db: Database,
        kind: MediaKind,
        externalID: Int64
    ) throws -> MediaLocalID? {
        try Int64.fetchOne(
            db,
            sql: "SELECT media_id FROM media_aliases WHERE source = 'TMDB' AND kind = ? AND external_id = ?",
            arguments: [kind.portableName, externalID]
        ).map(MediaLocalID.init)
    }

    private static func resolveMovieRow(
        _ db: Database,
        externalID: Int64
    ) throws -> (id: MediaLocalID, releaseDate: CivilDate?)? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT m.id, m.release_day
                FROM media_aliases a
                JOIN media m ON m.id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = 'MOVIE' AND a.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        return (MediaLocalID(row["id"]), row.civilDate("release_day"))
    }

    private static func fetchReleaseDate(_ db: Database, mediaID: MediaLocalID) throws -> CivilDate? {
        let day: Int64? = try Int64.fetchOne(
            db,
            sql: "SELECT release_day FROM media WHERE id = ?",
            arguments: [mediaID.value]
        )
        return day.flatMap(CivilDate.init(epochDay:))
    }

    static func ensureMedia(
        _ db: Database,
        metadata: MediaItem.PortableMetadata, clearReleaseDate: Bool = false
    ) throws -> (id: MediaLocalID, didMutate: Bool) {
        let kind = metadata.aliases.primary.kind
        let externalIDs = try metadata.aliases.references.map { try tmdbExternalID($0.identifier) }

        var matchedMediaIDs: Set<Int64> = []
        var missingExternalIDs: [Int64] = []
        for externalID in externalIDs {
            if let found = try resolveMediaID(db, kind: kind, externalID: externalID) {
                matchedMediaIDs.insert(found.value)
            } else {
                missingExternalIDs.append(externalID)
            }
        }

        if matchedMediaIDs.count > 1 {
            throw PersonalTrackingError.conflictingMediaIdentity
        }

        guard let existingRawID = matchedMediaIDs.first else {
            let newID = try PortableStore.insertMedia(db, metadata: metadata)
            if kind == .movie { try syncMovieRelease(db, newID, metadata.releaseDate) }
            return (newID, true)
        }

        let mediaID = MediaLocalID(existingRawID)
        guard let existing = try PortableStore.media(db, id: mediaID) else {
            throw PersistenceError.invalidRecord
        }

        var didMutate = false
        for externalID in missingExternalIDs {
            try db.execute(
                sql: "INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', ?, ?, ?, 1)",
                arguments: [kind.portableName, externalID, mediaID.value]
            )
            didMutate = true
        }

        let mergedTitle = metadata.title
        let mergedOriginalTitle = metadata.originalTitle ?? existing.originalTitle
        let mergedOverview = metadata.overview ?? existing.overview
        let mergedPosterURL = metadata.posterURL ?? existing.posterURL
        // An absent or less precise provider value never erases a known day.
        let mergedReleaseDate = metadata.releaseDate ?? existing.releaseDate
        let mergedReleaseYear = mergedReleaseDate == nil ? metadata.releaseYear ?? existing.releaseYear : nil

        if kind == .movie {
            let mergedRuntime = metadata.runtime ?? existing.runtime
            let metadataChanged = mergedTitle != existing.title
                || mergedOriginalTitle != existing.originalTitle
                || mergedOverview != existing.overview
                || mergedPosterURL != existing.posterURL
                || mergedReleaseDate != existing.releaseDate
                || mergedReleaseYear != existing.releaseYear
                || mergedRuntime != existing.runtime
            if metadataChanged {
                try db.execute(
                    sql: """
                        UPDATE media
                        SET title = ?, original_title = ?, overview = ?, poster_url = ?, release_day = ?, release_year = ?, runtime_minutes = ?
                        WHERE id = ?
                        """,
                    arguments: [
                        mergedTitle.utf8Bytes,
                        mergedOriginalTitle?.utf8Bytes,
                        mergedOverview?.utf8Bytes,
                        mergedPosterURL?.utf8Bytes,
                        mergedReleaseDate?.epochDay,
                        mergedReleaseYear,
                        mergedRuntime?.value,
                        mediaID.value
                    ]
                )
                didMutate = true
            }
        } else {
            // Never touch `runtime_minutes` on series so imported POSITIVE_SERIES_RUNTIME stays intact.
            let metadataChanged = mergedTitle != existing.title
                || mergedOriginalTitle != existing.originalTitle
                || mergedOverview != existing.overview
                || mergedPosterURL != existing.posterURL
                || mergedReleaseDate != existing.releaseDate
                || mergedReleaseYear != existing.releaseYear
            if metadataChanged {
                try db.execute(
                    sql: """
                        UPDATE media
                        SET title = ?, original_title = ?, overview = ?, poster_url = ?, release_day = ?, release_year = ?
                        WHERE id = ?
                        """,
                    arguments: [
                        mergedTitle.utf8Bytes,
                        mergedOriginalTitle?.utf8Bytes,
                        mergedOverview?.utf8Bytes,
                        mergedPosterURL?.utf8Bytes,
                        mergedReleaseDate?.epochDay,
                        mergedReleaseYear,
                        mediaID.value
                    ]
                )
                didMutate = true
            }
        }

        if !metadata.genres.isEmpty && metadata.genres != existing.genres {
            try db.execute(sql: "DELETE FROM media_genres WHERE media_id = ?", arguments: [mediaID.value])
            for (position, genre) in metadata.genres.enumerated() {
                try db.execute(
                    sql: "INSERT INTO media_genres (media_id, position, name, source, genre_id) VALUES (?, ?, ?, ?, ?)",
                    arguments: [
                        mediaID.value,
                        position,
                        genre.name.utf8Bytes,
                        genre.identity?.provider.rawValue,
                        genre.identity?.id
                    ]
                )
            }
            didMutate = true
        }

        if kind == .movie, mergedReleaseDate != existing.releaseDate {
            try syncMovieRelease(db, mediaID, mergedReleaseDate)
        }
        return (mediaID, didMutate)
    }

    private static func syncMovieRelease(_ db: Database, _ owner: MediaLocalID, _ date: CivilDate?) throws {
        if let date {
            try db.execute(sql: """
                INSERT INTO release_events(media_id,event_type,event_day) VALUES(?,'MOVIE_RELEASE',?)
                ON CONFLICT(media_id) WHERE event_type='MOVIE_RELEASE' DO UPDATE SET event_day=excluded.event_day
                """, arguments: [owner.value, date.epochDay])
        } else {
            try db.execute(sql: "DELETE FROM release_events WHERE media_id=?", arguments: [owner.value])
        }
    }

    static func fetchMembership(_ db: Database, mediaID: MediaLocalID) throws -> LibraryMembership? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT added_s, added_ns FROM library_membership WHERE media_id = ?",
            arguments: [mediaID.value]
        ) else {
            return nil
        }
        return try LibraryMembership(addedAt: row.instant(seconds: "added_s", nanos: "added_ns"))
    }

    private static func fetchMembership(
        _ db: Database,
        kind: MediaKind,
        externalID: Int64
    ) throws -> LibraryMembership? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT l.added_s, l.added_ns
                FROM media_aliases a
                JOIN library_membership l ON l.media_id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = ? AND a.external_id = ?
                """,
            arguments: [kind.portableName, externalID]
        ) else {
            return nil
        }
        return try LibraryMembership(addedAt: row.instant(seconds: "added_s", nanos: "added_ns"))
    }

    private static func fetchMemberships(_ db: Database, kind: MediaKind?) throws -> [LibraryMemberEntry] {
        let rows: [Row]
        if let kind {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT m.id, m.kind, m.title, l.added_s, l.added_ns,
                           (SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id = m.id AND a.is_alias = 0) AS primary_ext
                    FROM library_membership l
                    JOIN media m ON m.id = l.media_id
                    WHERE m.kind = ?
                    ORDER BY l.added_s DESC, l.added_ns DESC, m.id ASC
                    """,
                arguments: [kind.portableName]
            )
        } else {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT m.id, m.kind, m.title, l.added_s, l.added_ns,
                           (SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id = m.id AND a.is_alias = 0) AS primary_ext
                    FROM library_membership l
                    JOIN media m ON m.id = l.media_id
                    ORDER BY l.added_s DESC, l.added_ns DESC, m.id ASC
                    """
            )
        }

        return try rows.map { row in
            let primaryRef = try decodePrimaryReference(row)
            return LibraryMemberEntry(
                localID: MediaLocalID(row["id"]),
                primaryReference: primaryRef,
                title: try row.requiredText("title"),
                membership: LibraryMembership(addedAt: try row.instant(seconds: "added_s", nanos: "added_ns"))
            )
        }
    }

    private static func fetchMemberReferences(_ db: Database, kind: MediaKind?) throws -> Set<MediaReference> {
        let rows: [Row]
        if let kind {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT a.kind, a.external_id
                    FROM library_membership l
                    JOIN media_aliases a ON a.media_id = l.media_id
                    WHERE a.source = 'TMDB' AND a.kind = ?
                    """,
                arguments: [kind.portableName]
            )
        } else {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT a.kind, a.external_id
                    FROM library_membership l
                    JOIN media_aliases a ON a.media_id = l.media_id
                    WHERE a.source = 'TMDB'
                    """
            )
        }

        var refs = Set<MediaReference>()
        refs.reserveCapacity(rows.count)
        for row in rows {
            let kindRaw: String = row["kind"]
            let extID: Int64 = row["external_id"]
            guard let mediaKind = MediaKind(portableName: kindRaw) else {
                throw PersistenceError.invalidRecord
            }
            let identifier = try PortableStore.tmdbIdentifier(extID)
            refs.insert(MediaReference(kind: mediaKind, identifier: identifier))
        }
        return refs
    }

    private static func fetchFavorite(_ db: Database, mediaID: MediaLocalID) throws -> Favorite? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT added_s, added_ns FROM favorites WHERE media_id = ?",
            arguments: [mediaID.value]
        ) else {
            return nil
        }
        return try Favorite(addedAt: row.optionalInstant(seconds: "added_s", nanos: "added_ns"))
    }

    private static func fetchFavorite(
        _ db: Database,
        kind: MediaKind,
        externalID: Int64
    ) throws -> Favorite? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT f.added_s, f.added_ns
                FROM media_aliases a
                JOIN favorites f ON f.media_id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = ? AND a.external_id = ?
                """,
            arguments: [kind.portableName, externalID]
        ) else {
            return nil
        }
        return try Favorite(addedAt: row.optionalInstant(seconds: "added_s", nanos: "added_ns"))
    }

    private static func fetchFavorites(_ db: Database, kind: MediaKind?) throws -> [FavoriteEntry] {
        let rows: [Row]
        if let kind {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT m.id, m.kind, m.title, f.added_s, f.added_ns,
                           (SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id = m.id AND a.is_alias = 0) AS primary_ext
                    FROM favorites f
                    JOIN media m ON m.id = f.media_id
                    WHERE m.kind = ?
                    """,
                arguments: [kind.portableName]
            )
        } else {
            rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT m.id, m.kind, m.title, f.added_s, f.added_ns,
                           (SELECT CAST(a.external_id AS TEXT) FROM media_aliases a WHERE a.media_id = m.id AND a.is_alias = 0) AS primary_ext
                    FROM favorites f
                    JOIN media m ON m.id = f.media_id
                    """
            )
        }

        let entries = try rows.map { row in
            let primaryRef = try decodePrimaryReference(row)
            return FavoriteEntry(
                localID: MediaLocalID(row["id"]),
                primaryReference: primaryRef,
                title: try row.requiredText("title"),
                favorite: Favorite(addedAt: try row.optionalInstant(seconds: "added_s", nanos: "added_ns"))
            )
        }
        return entries.sorted(by: FavoriteEntry.domainOrder)
    }

    private static func fetchRating(_ db: Database, mediaID: MediaLocalID) throws -> PersonalRating? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT value, rated_s, rated_ns, updated_s, updated_ns FROM ratings WHERE media_id = ?",
            arguments: [mediaID.value]
        ) else {
            return nil
        }
        return try decodeRating(row)
    }

    private static func fetchRating(
        _ db: Database,
        kind: MediaKind,
        externalID: Int64
    ) throws -> PersonalRating? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT r.value, r.rated_s, r.rated_ns, r.updated_s, r.updated_ns
                FROM media_aliases a
                JOIN ratings r ON r.media_id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = ? AND a.external_id = ?
                """,
            arguments: [kind.portableName, externalID]
        ) else {
            return nil
        }
        return try decodeRating(row)
    }

    private static func upsertRating(
        _ db: Database,
        mediaID: MediaLocalID,
        value: Int32,
        now: () -> PortableInstant
    ) throws -> (rating: PersonalRating, didMutate: Bool) {
        if let existing = try fetchRating(db, mediaID: mediaID) {
            if existing.value == value {
                return (existing, false)
            }
            let updatedAt = max(existing.updatedAt, now())
            guard let updated = PersonalRating(value: value, ratedAt: existing.ratedAt, updatedAt: updatedAt) else {
                throw PersistenceError.invalidRecord
            }
            try db.execute(
                sql: "UPDATE ratings SET value = ?, updated_s = ?, updated_ns = ? WHERE media_id = ?",
                arguments: [updated.value, updated.updatedAt.epochSeconds, updated.updatedAt.nanoseconds, mediaID.value]
            )
            return (updated, true)
        }

        let timestamp = now()
        guard let created = PersonalRating(value: value, ratedAt: timestamp, updatedAt: timestamp) else {
            throw PersistenceError.invalidRecord
        }
        try db.execute(
            sql: """
                INSERT INTO ratings (media_id, value, rated_s, rated_ns, updated_s, updated_ns)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                mediaID.value,
                created.value,
                created.ratedAt.epochSeconds,
                created.ratedAt.nanoseconds,
                created.updatedAt.epochSeconds,
                created.updatedAt.nanoseconds
            ]
        )
        return (created, true)
    }

    private static func fetchMovieViewing(_ db: Database, mediaID: MediaLocalID) throws -> MovieViewing? {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT watched_s, watched_ns, watched_day FROM movie_viewing WHERE media_id = ?",
            arguments: [mediaID.value]
        ) else {
            return nil
        }
        return try MovieViewing(
            watchedAt: row.instant(seconds: "watched_s", nanos: "watched_ns"),
            watchedDate: row.civilDate("watched_day")
        )
    }

    private static func fetchMovieViewing(_ db: Database, externalID: Int64) throws -> MovieViewing? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT mv.watched_s, mv.watched_ns, mv.watched_day
                FROM media_aliases a
                JOIN movie_viewing mv ON mv.media_id = a.media_id
                WHERE a.source = 'TMDB' AND a.kind = 'MOVIE' AND a.external_id = ?
                """,
            arguments: [externalID]
        ) else {
            return nil
        }
        return try MovieViewing(
            watchedAt: row.instant(seconds: "watched_s", nanos: "watched_ns"),
            watchedDate: row.civilDate("watched_day")
        )
    }

    private static func applyMarkMovieWatched(
        _ db: Database,
        mediaID: MediaLocalID,
        releaseDate: CivilDate?,
        watchedDate: MovieWatchedDateSelection?,
        now: PortableInstant,
        timeZone: TimeZone
    ) throws -> (viewing: MovieViewing, didMutate: Bool) {
        let existing = try fetchMovieViewing(db, mediaID: mediaID)
        let targetDate: CivilDate?
        if let watchedDate {
            let today = try resolveToday(now, timeZone: timeZone)
            targetDate = try watchedDate.resolve(releaseDate: releaseDate, today: today)
        } else {
            targetDate = existing?.watchedDate
        }

        let result = MovieViewing(watchedAt: now, watchedDate: targetDate)
        if let existing {
            if existing == result {
                return (existing, false)
            }
            try db.execute(
                sql: "UPDATE movie_viewing SET watched_s = ?, watched_ns = ?, watched_day = ? WHERE media_id = ?",
                arguments: [result.watchedAt.epochSeconds, result.watchedAt.nanoseconds, result.watchedDate?.epochDay, mediaID.value]
            )
            return (result, true)
        }

        try db.execute(
            sql: "INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day) VALUES (?, ?, ?, ?)",
            arguments: [mediaID.value, result.watchedAt.epochSeconds, result.watchedAt.nanoseconds, result.watchedDate?.epochDay]
        )
        return (result, true)
    }

    static func decodePrimaryReference(_ row: Row) throws -> MediaReference {
        guard let kindRaw: String = row["kind"],
              let kind = MediaKind(portableName: kindRaw),
              let primaryExt: String = row["primary_ext"],
              let identifier = ExternalIdentifier(provider: .tmdb, literal: primaryExt)
        else {
            throw PersistenceError.invalidRecord
        }
        return MediaReference(kind: kind, identifier: identifier)
    }

    static func decodeRating(_ row: Row) throws -> PersonalRating {
        let value: Int32 = row["value"]
        let ratedAt = try row.instant(seconds: "rated_s", nanos: "rated_ns")
        let updatedAt = try row.instant(seconds: "updated_s", nanos: "updated_ns")
        guard let rating = PersonalRating(value: value, ratedAt: ratedAt, updatedAt: updatedAt) else {
            throw PersistenceError.invalidRecord
        }
        return rating
    }
}
