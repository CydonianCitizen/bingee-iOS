import Foundation
import GRDB

struct ReleaseNotificationCandidate: Sendable {
    let keys: [String]
    let reference: MediaReference
    let day: CivilDate
    let kind: HomeReleaseEventKind
    let title: String
    let season: Int?
    let episode: Int?
    let episodeTitle: String?

    func request(id: String, date: Date, zone: TimeZone, remaining: Int,
                 language: PortablePreferences.Language, sound: Bool) -> ReleaseNotificationRequest {
        let locale = language.locale
        let heading: String
        var subject = title
        switch kind {
        case .movieRelease:
            heading = L10n.string("Movie release", locale: locale)
        case .seasonPremiere:
            heading = L10n.string("Season premiere", locale: locale)
            if let season {
                subject += L10n.string(" · Season \(Int64(season))", locale: locale)
            }
        case .episodeAiring:
            heading = L10n.string("Episode airing", locale: locale)
            if let season, let episode { subject += " · S\(season)E\(episode)" }
            if let episodeTitle, !episodeTitle.isEmpty { subject += " · \(episodeTitle)" }
        }
        let timing: String
        switch remaining {
        case 0: timing = L10n.string("Releases today", locale: locale)
        case 1: timing = L10n.string("Releases in 1 day", locale: locale)
        default: timing = L10n.string("Releases in \(Int64(remaining)) days", locale: locale)
        }
        return .init(id: id, date: date, zone: zone.identifier, title: heading, body: "\(subject) — \(timing)",
                     payload: ReleaseNotificationLink(reference: reference).payload, sound: sound)
    }
}

extension PersonalTrackingStore {
    /// Dispatch reads canonical rows directly, with membership and abandonment evaluated in the same read.
    static func notificationCandidates(_ db: Database, today: CivilDate, preferences: PortablePreferences) throws
        -> [ReleaseNotificationCandidate] {
        let upper = today.adding(days: ReleaseNotificationPolicy.horizon) ?? .max
        let rows = try Row.fetchAll(db, sql: """
            SELECT r.event_type, r.event_day, m.id, m.kind, m.title,
                   s.position AS season, s.external_id AS season_ext, e.external_id AS episode_ext,
                   e.position AS episode, CASE WHEN ? THEN NULL ELSE e.title END AS episode_title,
                   (SELECT a.external_id FROM media_aliases a WHERE a.media_id=m.id AND a.source='TMDB' AND a.is_alias=0) AS primary_ext
            FROM release_events r
            JOIN library_membership l ON l.media_id=r.media_id
            JOIN media m ON m.id=r.media_id
            LEFT JOIN seasons s ON s.id=r.season_id AND s.media_id=m.id
            LEFT JOIN episodes e ON e.id=r.episode_id AND e.season_id=s.id
            WHERE r.event_day BETWEEN ? AND ?
              AND ((r.event_type='MOVIE_RELEASE' AND m.kind='MOVIE' AND ?)
                OR (m.kind='SERIES' AND NOT EXISTS (SELECT 1 FROM abandoned_series a WHERE a.media_id=m.id)
                    AND ((r.event_type='SEASON_PREMIERE' AND s.id IS NOT NULL AND ?)
                      OR (r.event_type='EPISODE_AIRING' AND e.id IS NOT NULL AND ?))))
            ORDER BY r.event_day, CASE r.event_type WHEN 'EPISODE_AIRING' THEN 0
                WHEN 'SEASON_PREMIERE' THEN 1 ELSE 2 END,
                release_title_fold(m.title), m.title, CAST(primary_ext AS TEXT), s.position, e.position
            LIMIT ?
            """, arguments: [preferences.hideEpisodeSpoilers, today.epochDay, upper.epochDay,
                             preferences.notifyMovieReleases, preferences.notifySeasonPremieres,
                             preferences.notifyEpisodeAirings, ReleaseNotificationPolicy.candidateLimit])
        return try rows.compactMap { row in
            guard let day = row.civilDate("event_day"), let kind = HomeReleaseEventKind(rawValue: row["event_type"]),
                  let primary: Int64 = row["primary_ext"], let mediaKind = MediaKind(portableName: row["kind"])
            else { return nil }
            let subjectIDs: [Int64]
            let subjectKind: String
            switch kind {
            case .movieRelease:
                subjectKind = "MOVIE"
                subjectIDs = try Int64.fetchAll(db, sql: """
                    SELECT external_id FROM media_aliases WHERE media_id=? AND source='TMDB' ORDER BY is_alias, external_id
                    """, arguments: [row["id"] as Int64])
            case .seasonPremiere:
                subjectKind = "SEASON"
                subjectIDs = [row["season_ext"]]
            case .episodeAiring:
                subjectKind = "EPISODE"
                subjectIDs = [row["episode_ext"]]
            }
            let keys = subjectIDs.map {
                "TMDB.\(subjectKind).\(kind.rawValue).\($0).\(day.epochDay).\(preferences.notificationLeadDays.rawValue)"
            }
            return .init(keys: keys,
                         reference: .init(kind: mediaKind, identifier: try PortableStore.tmdbIdentifier(primary)),
                         day: day, kind: kind, title: try row.requiredText("title").string,
                         season: row["season"], episode: row["episode"],
                         episodeTitle: try row.exactText("episode_title")?.string)
        }
    }

    func notificationDestination(_ link: ReleaseNotificationLink) async throws -> (HomeRoute, Int64)? {
        try await database.read { db in
            let generation = try Int64.fetchOne(db, sql: "SELECT generation FROM restore_state") ?? -1
            guard generation.isMultiple(of: 2),
                  let id = try PortableStore.resolveMedia(db, reference: link.reference),
                  let row = try Row.fetchOne(db, sql: """
                    SELECT m.title FROM media m JOIN library_membership l ON l.media_id=m.id WHERE m.id=?
                    """, arguments: [id.value]) else { return nil }
            return (.title(link.reference, try row.requiredText("title").string), generation)
        }
    }
}

struct ReleaseNotificationChange: Equatable, Sendable {
    let generation: Int64
    let revision: Int64
    let lastCalendarSuccess: String?

    static func fetch(_ db: Database) throws -> Self {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT generation, revision, (SELECT succeeded FROM calendar_refresh) AS calendar_success
            FROM restore_state
            """) else { throw PersistenceError.invalidRecord }
        return .init(generation: row["generation"], revision: row["revision"], lastCalendarSuccess: row["calendar_success"])
    }

    static func titleFoldFunction() -> DatabaseFunction {
        DatabaseFunction("release_title_fold", argumentCount: 1, pure: true) { values in
            guard let bytes = Data.fromDatabaseValue(values[0]),
                  let title = String(data: bytes, encoding: .utf8) else { throw PersistenceError.invalidRecord }
            return CollectionProjectionPolicy.caseFold(ExactText(title))
        }
    }
}

enum ReleaseNotificationLedger {
    enum State: String, Sendable {
        case planned, submitting, accepted, pending, delivered, failed, cancelled, ambiguous
    }

    struct Entry: Sendable {
        let id: String
        let state: State
        let token: String?
        let expires: Double
        let updated: Double
        let catchUp: Bool

        func locked(at now: Double) -> Bool { token != nil && updated <= now && expires > now }
        var suppressesReplay: Bool { state == .delivered || state == .ambiguous || (state == .failed && catchUp) }
    }

    struct Snapshot: Sendable {
        let preferences: PortablePreferences
        let candidates: [ReleaseNotificationCandidate]
        let entries: [String: Entry]
        let aliases: [String: Set<String>]
    }

    // Technical writes use the same transaction/fences without advancing the personal revision.
    static func inspect(_ db: Database, today: CivilDate, includeCandidates: Bool) throws -> Snapshot {
        let preferences = try PortableStore.preferences(db)
        var entries: [String: Entry] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM release_notification_ledger") {
            guard let state = State(rawValue: row["state"]) else { throw PersistenceError.invalidRecord }
            let id: String = row["request_id"]
            entries[id] = Entry(id: id, state: state, token: row["token"],
                                expires: (row["expires"] as Double?) ?? 0, updated: row["updated"], catchUp: row["catch_up"])
        }
        var aliases: [String: Set<String>] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT identity, request_id FROM release_notification_aliases") {
            aliases[row["identity"], default: []].insert(row["request_id"])
        }
        let candidates = includeCandidates
            ? try PersonalTrackingStore.notificationCandidates(db, today: today, preferences: preferences) : []
        return .init(preferences: preferences, candidates: candidates, entries: entries, aliases: aliases)
    }

    static func remember(_ db: Database, id: String, keys: [String]) throws {
        for key in keys {
            try db.execute(sql: """
                INSERT OR IGNORE INTO release_notification_aliases(identity, request_id) VALUES (?, ?)
                """, arguments: [key, id])
        }
    }

    static func claim(_ db: Database, id: String, keys: [String], token: String, now: Double, catchUp: Bool, replacing: Bool = false) throws -> Bool {
        try db.execute(sql: """
            INSERT INTO release_notification_ledger(request_id, state, updated, token, expires, catch_up)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(request_id) DO UPDATE SET state=excluded.state, updated=excluded.updated,
                token=excluded.token, expires=excluded.expires, catch_up=excluded.catch_up
            WHERE (token IS NULL OR expires <= excluded.updated OR updated > excluded.updated)
              AND state NOT IN ('delivered', 'ambiguous', 'submitting')
            """, arguments: [id, replacing ? State.submitting.rawValue : State.planned.rawValue,
                             now, token, now + ReleaseNotificationPolicy.claimDuration, catchUp])
        guard db.changesCount == 1 else { return false }
        try remember(db, id: id, keys: keys)
        return true
    }

    static func complete(_ db: Database, id: String, token: String, state: State, now: Double) throws -> Bool {
        try db.execute(sql: """
            UPDATE release_notification_ledger SET state=?, updated=?, token=NULL, expires=NULL
            WHERE request_id=? AND token=?
            """, arguments: [state.rawValue, now, id, token])
        return db.changesCount == 1
    }

    static func observe(_ db: Database, id: String, state: State, now: Double, observedAt: Double? = nil) throws {
        try db.execute(sql: """
            INSERT INTO release_notification_ledger(request_id, state, updated, catch_up) VALUES (?, ?, ?, 0)
            ON CONFLICT(request_id) DO UPDATE SET state=excluded.state, updated=excluded.updated, token=NULL, expires=NULL
            WHERE (token IS NULL OR expires <= ? OR updated > ?) AND state != excluded.state
              AND (state NOT IN ('delivered', 'ambiguous') OR (state='ambiguous' AND excluded.state='delivered'))
            """, arguments: [id, state.rawValue, now, observedAt ?? now, observedAt ?? now])
    }
}
