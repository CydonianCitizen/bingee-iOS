import Foundation
import GRDB

struct MetadataStamp: Sendable {
    let fetched: PortableInstant
    let language: PortablePreferences.Language

    func isFresh(at now: PortableInstant, language requested: PortablePreferences.Language) -> Bool {
        guard language == requested, fetched <= now else { return false }
        let seconds = now.epochSeconds - fetched.epochSeconds
        return seconds < 86400 || (seconds == 86400 && now.nanoseconds < fetched.nanoseconds)
    }
}

extension PersonalTrackingStore {
    func metadataStamp(for reference: MediaReference, season: SeasonNumber?) async throws -> MetadataStamp? {
        try await database.read { db in
            guard let media = try PortableStore.resolveMedia(db, reference: reference) else { return nil }
            let row: Row?
            if let season {
                row = try Row.fetchOne(db, sql: """
                    SELECT c.* FROM season_cache_state c JOIN seasons s ON s.id=c.season_id
                    WHERE s.media_id=? AND s.position=?
                    """, arguments: [media.value, season.value])
            } else {
                row = try Row.fetchOne(db, sql: "SELECT * FROM media_details WHERE media_id=?", arguments: [media.value])
            }
            guard let row, let language = PortablePreferences.Language(rawValue: row["language"]),
                  let fetched = PortableInstant(epochSeconds: row["fetched_s"], nanoseconds: row["fetched_ns"])
            else { return nil }
            return MetadataStamp(fetched: fetched, language: language)
        }
    }
}

struct MetadataCacheUpdate: Sendable {
    enum Payload: Sendable {
        case title(ProductionStatus, ExactText?, Int32?, Int32?)
        case season(SeasonNumber)
    }
    let payload: Payload
    let stamp: MetadataStamp
    var calendarJob: String? = nil
    var backgroundOwner: MediaLocalID? = nil
    let validate: @Sendable () throws -> Void

    var isTitle: Bool {
        if case .title = payload { return true }
        return false
    }

    func persist(_ db: Database, parent: MediaLocalID) throws {
        let instant = stamp.fetched
        switch payload {
        case .title(let status, let backdrop, let seasons, let episodes):
            try db.execute(sql: """
                INSERT OR REPLACE INTO media_details
                (media_id,language,fetched_s,fetched_ns,status,backdrop,season_count,episode_count)
                VALUES (?,?,?,?,?,?,?,?)
                """, arguments: [parent.value, stamp.language.rawValue, instant.epochSeconds, instant.nanoseconds,
                                 status.canonicalTMDBName, backdrop?.string, seasons, episodes])
        case .season(let number):
            try db.execute(sql: """
                INSERT OR REPLACE INTO season_cache_state(season_id,language,fetched_s,fetched_ns)
                SELECT id,?,?,? FROM seasons WHERE media_id=? AND position=?
                """, arguments: [stamp.language.rawValue, instant.epochSeconds, instant.nanoseconds, parent.value, number.value])
            guard db.changesCount == 1 else { throw PersistenceError.missingParent }
        }
    }
}
