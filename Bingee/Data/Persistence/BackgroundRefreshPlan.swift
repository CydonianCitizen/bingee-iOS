import Foundation
import GRDB

struct BackgroundRefreshPlan: Sendable {
    static let interval: Int64 = 24 * 60 * 60
    static let maxAttempts = 3

    let titles: [MediaReference]
    let attempt: Int

    private struct Schedule: Sendable {
        let regular: Int64
        let retry: Int64?
        let attempts: Int
        let notBefore: Int64?

        init?(_ db: Database) throws {
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM background_refresh_schedule") else { return nil }
            regular = row["regular_due"]
            retry = row["retry_due"]
            attempts = row["attempts"]
            notBefore = row["not_before"]
        }

        var due: Int64 { max(min(regular, retry ?? regular), notBefore ?? .min) }
    }

    static func nextDue(_ db: Database) throws -> Int64? {
        guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM library_membership)") == true else { return nil }
        return try Schedule(db)?.due ?? 0
    }

    static func claim(_ db: Database, run: CalendarRun, now: PortableInstant) throws -> Self? {
        let seconds = now.epochSeconds
        let schedule = try Schedule(db)
        guard (schedule?.due ?? .min) <= seconds else { return nil }
        let rows = try Row.fetchAll(db, sql: """
            SELECT m.id, m.kind,
                   coalesce(min(CASE WHEN a.is_alias=0 THEN CAST(a.external_id AS TEXT) END),
                            min(CAST(a.external_id AS TEXT))) AS primary_ext,
                   d.language, d.fetched_s, d.fetched_ns
            FROM library_membership l JOIN media m ON m.id=l.media_id
            JOIN media_aliases a ON a.media_id=m.id AND a.source='TMDB'
            LEFT JOIN media_details d ON d.media_id=m.id
            LEFT JOIN background_refresh_titles b ON b.media_id=m.id
            GROUP BY m.id
            ORDER BY b.attempted_s, b.attempted_ns,
                     CASE WHEN d.language=? AND (d.fetched_s,d.fetched_ns)<=(?,?) THEN d.fetched_s END,
                     CASE WHEN d.language=? AND (d.fetched_s,d.fetched_ns)<=(?,?) THEN d.fetched_ns END,
                     primary_ext, m.kind
            LIMIT 20
            """, arguments: [run.scope.language?.rawValue, seconds, now.nanoseconds,
                             run.scope.language?.rawValue, seconds, now.nanoseconds])

        guard !rows.isEmpty else { return Self(titles: [], attempt: 1) }
        let attempt = if let schedule, schedule.regular > seconds { schedule.attempts + 1 } else { 1 }
        let regular = if let schedule, schedule.regular > seconds { schedule.regular } else { seconds + interval }
        // Arm recovery before remote work. Finalization disarms it for terminal outcomes.
        let retry = recoveryDate(after: seconds, attempt: attempt)
        try db.execute(sql: """
            INSERT OR REPLACE INTO background_refresh_schedule VALUES(1,?,?,?,NULL)
            """, arguments: [regular, retry, attempt])
        let titles = try rows.map { row in
            try db.execute(sql: """
                INSERT INTO background_refresh_titles(media_id,attempted_s,attempted_ns) VALUES(?,?,?)
                ON CONFLICT(media_id) DO UPDATE SET attempted_s=excluded.attempted_s,attempted_ns=excluded.attempted_ns
                """, arguments: [row["id"] as Int64, seconds, now.nanoseconds])
            return try CalendarRun.reference(row)
        }
        try run.install(db, at: now)
        return Self(titles: titles, attempt: attempt)
    }

    static func finish(_ db: Database, result: CalendarResult, attempt: Int, now: PortableInstant) throws {
        let retry = result.outcome == .failure && result.temporary && !result.permanentFailure && !result.needsCredentials
            ? recoveryDate(after: now.epochSeconds, attempt: attempt) : nil
        let notBefore = result.retryAfter.map { Int64(ceil($0.timeIntervalSince1970)) }
        try db.execute(sql: "UPDATE background_refresh_schedule SET retry_due=?,not_before=?",
                       arguments: [retry, notBefore])
    }

    static func recordCooldown(_ db: Database, until date: Date) throws {
        let seconds = Int64(ceil(date.timeIntervalSince1970))
        try db.execute(sql: "UPDATE background_refresh_schedule SET not_before=max(coalesce(not_before,?),?)",
                       arguments: [seconds, seconds])
    }

    private static func recoveryDate(after seconds: Int64, attempt: Int) -> Int64? {
        attempt < maxAttempts ? seconds + (1800 << (attempt - 1)) : nil
    }

    static func seasonBatch(_ candidates: [CalendarSeason], cursor: Int32?) -> [SeasonNumber] {
        let priority = candidates.last(where: \.active) ?? candidates.last(where: \.unfetched)
        let rotating = candidates.map(\.number).filter { $0 != priority?.number }
        let start = cursor.flatMap { position in rotating.firstIndex { $0.value > position } } ?? 0
        let designated = priority.map { [$0.number] } ?? []
        return designated + Array((rotating.dropFirst(start) + rotating.prefix(start)).prefix(2 - designated.count))
    }
}
