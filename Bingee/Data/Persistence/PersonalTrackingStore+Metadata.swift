import Foundation
import GRDB

struct SeasonResponse: Sendable {
    let identity: SeasonIdentity
    var metadata: PortableStore.SeasonMetadata
    var declared: Int32?
    // nil means no episode response. Only [] can establish new empty evidence.
    var episodes: [EpisodeResponse]?
    var retainDate = false
}

struct EpisodeResponse: Sendable {
    let identity: EpisodeIdentity
    var metadata: PortableStore.EpisodeMetadata
    var retainDate = false
}

extension PersonalTrackingStore {
    func essentialDetails(for reference: MediaReference) async throws
        -> (MediaItem.PortableMetadata, [PortableStore.SeasonRecord], [PortableStore.EpisodeRecord])?
    {
        try await database.read { db in
            guard let id = try PortableStore.resolveMedia(db, reference: reference),
                let media = try PortableStore.media(db, id: id)
            else { return nil }
            let seasons = try Int64.fetchAll(
                db, sql: "SELECT external_id FROM seasons WHERE media_id=? ORDER BY position",
                arguments: [id.value]
            ).compactMap {
                try PortableStore.season(db, reference: SeasonReference(identifier: PortableStore.tmdbIdentifier($0)))
            }
            let episodes = try Int64.fetchAll(
                db,
                sql: """
                    SELECT e.external_id FROM episodes e JOIN seasons s ON s.id=e.season_id
                    WHERE s.media_id=? AND e.is_withdrawn=0 ORDER BY s.position,e.position
                    """, arguments: [id.value]
            ).compactMap {
                try PortableStore.episode(db, reference: EpisodeReference(identifier: PortableStore.tmdbIdentifier($0)))
            }
            return (media, seasons, episodes)
        }
    }

    @discardableResult
    func reconcileMetadata(
        _ media: MediaItem.PortableMetadata, seasons: [SeasonResponse],
        expecting fence: WriteFence, clearReleaseDate: Bool = false, cache: MetadataCacheUpdate? = nil
    ) async throws -> Bool {
        guard fence.language != nil, fence.revision != nil else { throw PersistenceError.invalidRecord }
        let base = try Self.sanitizeLocalMetadata(media)
        let job = cache?.calendarJob
        let scope = WriteFence(generation: fence.generation, language: fence.language, revision: nil)
        return try await database.writeConditional(expecting: job == nil ? fence : scope) { db in
            if let job, let expected = fence.revision {
                try CalendarRun.admitCommit(db, job: job, expected: expected)
            }
            try cache?.validate()
            if let owner = cache?.backgroundOwner {
                try CalendarRun.requireMember(db, owner)
            }
            // A newly supplied alias can sort before the existing primary.
            if cache?.isTitle != true {
                guard try base.aliases.references.contains(where: {
                    try PortableStore.resolveMedia(db, reference: $0) != nil
                }) else { throw PersistenceError.missingParent }
            }
            let (parent, updated) = try Self.ensureMedia(db, metadata: base, clearReleaseDate: clearReleaseDate)
            var changed = updated
            var seasonTargets = Targets()
            var episodeTargets = Targets()
            // Resolve the complete batch before changing any child keys.
            let plan = try seasons.enumerated().map { index, season in
                let key = season.identity
                guard try PortableStore.resolveMedia(db, reference: key.series) == parent,
                    (season.declared ?? 0) >= 0
                else { throw PersistenceError.invalidRecord }
                let id = try seasonTargets.match(
                    db, season: true, parent: parent.value,
                    identifier: key.reference.identifier, position: key.number.value)
                // A partial local patch can fill an existing position. Provider responses use the ID.
                let partial = season.declared.map { Int($0) != season.episodes?.count } ?? false
                let listed = try partial ? Set((season.episodes ?? []).map { try PortableStore.tmdbID($0.identity.reference.identifier) }) : nil
                let children = try (season.episodes ?? []).map { child in
                    guard child.identity.season == key.reference else { throw PersistenceError.invalidRecord }
                    return try episodeTargets.match(
                        db, season: false, parent: id ?? -1 - Int64(index),
                        identifier: child.identity.reference.identifier,
                        position: child.identity.number.value, listed: listed)
                }
                return (id, children, try id.map { try EpisodeLayout(db, season: $0, response: season, targets: children) })
            }
            for (season, (id, children, layout)) in zip(seasons, plan) {
                if try layout?.apply(db) == true { changed = true }
                let key = season.identity
                var m = season.metadata
                m.posterURL = try artwork(m.posterURL)
                let local: SeasonLocalID
                if let id {
                    local = SeasonLocalID(id)
                    try PortableStore.validateText(m.name, m.overview, artwork: m.posterURL)
                    let old = try PortableStore.season(db, reference: key.reference)
                    if season.retainDate { m.airDate = try Row.fetchOne(db, sql: "SELECT air_day FROM seasons WHERE id=?", arguments: [id])?.civilDate("air_day") }
                    if old?.metadata != m || old?.position != key.number {
                        try db.execute(
                            sql: """
                                UPDATE seasons SET external_id=?,position=?,name=?,overview=?,poster_url=?,air_day=? WHERE id=?
                                """,
                            arguments: [
                                try PortableStore.tmdbID(key.reference.identifier), key.number.value,
                                m.name?.utf8Bytes, m.overview?.utf8Bytes, m.posterURL?.utf8Bytes, m.airDate?.epochDay,
                                id,
                            ])
                        changed = true
                    }
                } else {
                    local = try PortableStore.insertSeason(db, identity: key, metadata: m, coverage: nil)
                    changed = true
                }
                guard let prior = try PortableStore.coverage(db, season: local) else {
                    throw PersistenceError.invalidRecord
                }
                let count = season.declared ?? prior.declared?.declaredEpisodeCount
                let empty =
                    count == 0 && prior.storedEpisodeCount == 0
                    && (season.episodes?.isEmpty ?? (prior.declared?.isKnownEmpty == true))
                let coverage = count.flatMap { SeasonCoverage(declaredEpisodeCount: $0, isKnownEmpty: empty) }
                if prior.declared != coverage {
                    if cache?.isTitle == true {
                        try db.execute(sql: "DELETE FROM season_cache_state WHERE season_id=?", arguments: [local.value])
                    }
                    try PortableStore.setCoverage(db, season: local, coverage: coverage)
                    changed = true
                }
                for (child, target) in zip(season.episodes ?? [], children) {
                    var e = child.metadata
                    e.stillURL = try artwork(e.stillURL)
                    let identity = child.identity
                    if let target {
                        try PortableStore.validateText(e.title, e.overview, artwork: e.stillURL)
                        let old = try PortableStore.episode(db, reference: identity.reference)
                        if child.retainDate { e.airDate = try Row.fetchOne(db, sql: "SELECT air_day FROM episodes WHERE id=?", arguments: [target])?.civilDate("air_day") }
                        if old?.metadata == e && old?.position == identity.number { continue }
                        try db.execute(
                            sql: """
                                UPDATE episodes SET external_id=?,position=?,title=?,overview=?,air_day=?,runtime_minutes=?,still_url=?
                                WHERE id=?
                                """,
                            arguments: [
                                try PortableStore.tmdbID(identity.reference.identifier), identity.number.value,
                                e.title.utf8Bytes, e.overview?.utf8Bytes, e.airDate?.epochDay, e.runtime?.value,
                                e.stillURL?.utf8Bytes, target,
                            ])
                    } else {
                        _ = try PortableStore.insertEpisode(db, identity: identity, metadata: e)
                    }
                    changed = true
                }
            }
            if changed, base.aliases.primary.kind == .tvSeries {
                try db.execute(sql: "DELETE FROM release_events WHERE media_id=?", arguments: [parent.value])
                try db.execute(
                    sql: """
                        INSERT INTO release_events(media_id,season_id,episode_id,event_type,event_day)
                        SELECT media_id,id,NULL,'SEASON_PREMIERE',air_day FROM seasons WHERE media_id=? AND air_day IS NOT NULL
                        UNION ALL SELECT s.media_id,s.id,e.id,'EPISODE_AIRING',e.air_day FROM seasons s JOIN episodes e
                          ON e.season_id=s.id WHERE s.media_id=? AND e.is_withdrawn=0 AND e.air_day IS NOT NULL
                        """, arguments: [parent.value, parent.value])
            }
            if let cache {
                try cache.persist(db, parent: parent)
                if cache.backgroundOwner != nil, let job {
                    try db.execute(sql: "UPDATE calendar_refresh SET succeeded=? WHERE job=?",
                                   arguments: [cache.stamp.fetched.iso8601, job])
                }
                try cache.validate()
                changed = true
            }
            return (changed, changed)
        }
    }
}

private func artwork(_ text: ExactText?) throws -> ExactText? {
    switch TMDBArtworkPolicy.evaluate(text) {
    case .absent, .strippedUnsupported: return nil
    case .retained(let url): return url
    case .oversized: throw PersistenceError.invalidRecord
    }
}

private struct Targets {
    var references = Set<Int64>()
    var positions = [Int64: Set<Int32>]()
    var rows = Set<Int64>()

    mutating func match(
        _ db: Database, season: Bool, parent: Int64,
        identifier: ExternalIdentifier, position: Int32, listed: Set<Int64>? = nil
    ) throws -> Int64? {
        let external = try PortableStore.tmdbID(identifier)
        guard references.insert(external).inserted, positions[parent, default: []].insert(position).inserted
        else { throw PersistenceError.invalidRecord }
        let table = season ? "seasons" : "episodes"
        let owner = season ? "media_id" : "season_id"
        let eligible = season ? "" : " AND is_withdrawn=0"
        var matches = try Row.fetchAll(
            db,
            sql: """
                SELECT id, \(owner) AS owner, external_id FROM \(table)
                WHERE (source='TMDB' AND external_id=?) OR (\(owner)=? AND position=?\(eligible))
                """, arguments: [external, parent, position])
        if !season {
            let known = matches.filter { $0["external_id"] == external }
            matches = known.isEmpty ? matches.filter { listed?.contains($0["external_id"]) == false } : known
        }
        guard let row = matches.first else { return nil }
        let id: Int64 = row["id"]
        guard matches.count == 1, row["owner"] as Int64 == parent, rows.insert(id).inserted
        else { throw PersistenceError.invalidRecord }
        return id
    }
}

/// Position changes that must precede the per-episode updates of one stored season.
private struct EpisodeLayout {
    private static let withdrawnPosition: Int32 = 10_000
    private var removed: [Int64] = []
    private var relocated: [(id: Int64, position: Int32, withdrawn: Bool)] = []

    init(_ db: Database, season: Int64, response: SeasonResponse, targets: [Int64?]) throws {
        guard let episodes = response.episodes else { return }
        let isComplete: Bool
        if let declared = response.declared {
            // Local partial patches update only the episodes they name.
            guard !episodes.isEmpty else { return }
            isComplete = Int(declared) == episodes.count
        } else {
            // A season fetch has no count of its own. Check the title in this same transaction.
            let expected = try Int.fetchOne(db, sql: """
                SELECT coalesce(declared_count,
                    (SELECT count(*) FROM episodes WHERE season_id=seasons.id AND is_withdrawn=0))
                FROM seasons WHERE id=?
                """, arguments: [season])
            guard episodes.count >= (expected ?? 0) else { throw BingeeError.invalidRemoteResponse }
            isComplete = true
        }
        var destination: [Int64: Int32] = [:]
        for (episode, target) in zip(episodes, targets) {
            if let target { destination[target] = episode.identity.number.value }
        }
        let claimed = Set(episodes.map(\.identity.number.value))
        let rows = try Row.fetchAll(db, sql: """
            SELECT e.id, e.position, e.is_withdrawn, ev.episode_id IS NOT NULL AS watched
            FROM episodes e LEFT JOIN episode_viewing ev ON ev.episode_id=e.id
            WHERE e.season_id=? ORDER BY e.position
            """, arguments: [season])
        // Both provider and imported positions may use the entire positive Int32 range.
        let occupied = claimed.union(rows.map { $0["position"] as Int32 })
        var free = Int64(Self.withdrawnPosition)
        func nextPosition() throws -> Int32 {
            while let candidate = Int32(exactly: free) {
                free += 1
                if !occupied.contains(candidate) { return candidate }
            }
            throw PersistenceError.invalidRecord
        }
        for row in rows {
            let id: Int64 = row["id"]
            let position: Int32 = row["position"]
            let withdrawn: Bool = row["is_withdrawn"]
            if let target = destination[id] {
                if target != position || withdrawn { relocated.append((id, try nextPosition(), false)) }
            } else if isComplete, !(row["watched"] as Bool) {
                removed.append(id)
            } else if isComplete {
                if !withdrawn || claimed.contains(position) {
                    relocated.append((id, try nextPosition(), true))
                }
            } else if claimed.contains(position) {
                throw PersistenceError.invalidRecord
            }
        }
    }

    func apply(_ db: Database) throws -> Bool {
        for id in removed { try db.execute(sql: "DELETE FROM episodes WHERE id=?", arguments: [id]) }
        for (id, position, withdrawn) in relocated {
            try db.execute(sql: "UPDATE episodes SET position=?, is_withdrawn=? WHERE id=?",
                           arguments: [position, withdrawn, id])
        }
        return !(removed.isEmpty && relocated.isEmpty)
    }
}
