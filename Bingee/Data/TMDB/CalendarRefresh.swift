import Foundation
import GRDB

struct CalendarResult: Sendable {
    enum Outcome: String, Sendable {
        case success, partial, failure, missingCredentials, empty, skipped, cancelled, obsolete
    }
    var outcome: Outcome
    var titles = 0
    var seasons = 0
    var skipped = 0
    var failures = 0
    var stale = 0
    var needsCredentials = false
    var committed: Bool { titles + seasons > 0 }

    mutating func merge(_ other: Self) {
        titles += other.titles
        seasons += other.seasons
        skipped += other.skipped
        failures += other.failures
        stale += other.stale
        needsCredentials = needsCredentials || other.needsCredentials
    }
}

struct CalendarRun: Sendable {
    let id = UUID().uuidString
    let scope: WriteFence
    let credentials: UInt64

    func check(_ fence: WriteFence, credentialRevision: UInt64) throws {
        guard scope.generation == fence.generation, scope.language == fence.language,
              credentials == credentialRevision else { throw PersistenceError.staleGeneration }
    }

    // One sequential worker per canonical parent. Only a contiguous suffix of this
    // job's own commits may bridge a revision gap. Any outside write breaks it.
    // The proof advances in the metadata transaction, so rollback also undoes it.
    static func admitCommit(_ db: Database, job: String, expected: Int64) throws {
        try db.execute(sql: """
            UPDATE calendar_refresh SET
                base_revision=CASE WHEN last_revision=revision THEN base_revision ELSE revision END,
                last_revision=revision+1
            FROM restore_state
            WHERE calendar_refresh.job=? AND
              (revision=? OR (last_revision=revision AND ? BETWEEN base_revision AND revision))
            """, arguments: [job, expected, expected])
        guard db.changesCount == 1 else { throw PersistenceError.staleRevision }
    }
}

extension PersonalTrackingStore {
    func beginCalendar(_ run: CalendarRun) async throws -> [MediaReference] {
        let start = clock()
        return try await database.writeConditional(expecting: run.scope) { db in
            try db.execute(sql: """
                INSERT INTO calendar_refresh(singleton,attempted,job) VALUES(1,?,?)
                ON CONFLICT(singleton) DO UPDATE SET attempted=excluded.attempted,job=excluded.job,
                    base_revision=NULL,last_revision=NULL
                """, arguments: [start.iso8601, run.id])
            // Abandoned series remain library members. Resolve all aliases once per parent.
            let rows = try Row.fetchAll(db, sql: """
                WITH eligible AS (
                    SELECT media_id FROM library_membership UNION SELECT media_id FROM favorites
                )
                SELECT m.kind, min(CAST(a.external_id AS TEXT)) AS primary_ext
                FROM eligible e JOIN media m ON m.id=e.media_id
                JOIN media_aliases a ON a.media_id=m.id
                GROUP BY m.id ORDER BY m.id
                """)
            let cohort = try rows.map { row in
                guard let kind = MediaKind(portableName: row["kind"]),
                      let id = ExternalIdentifier(provider: .tmdb, literal: row["primary_ext"])
                else { throw PersistenceError.invalidRecord }
                return MediaReference(kind: kind, identifier: id)
            }
            return (cohort, false) // technical state never advances the personal revision
        }
    }

    func calendarSeasons(_ reference: MediaReference, language: PortablePreferences.Language) async throws -> [SeasonNumber] {
        let now = clock()
        let today = try Self.resolveToday(now, timeZone: timeZone()).epochDay
        return try await database.read { db in
            guard let parent = try PortableStore.resolveMedia(db, reference: reference)
            else { throw PersistenceError.missingParent }
            // Read after title reconciliation. Omitted season and episode rows remain in place.
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.position,c.*, (coalesce(s.air_day>=?,0) OR EXISTS(
                    SELECT 1 FROM episodes e WHERE e.season_id=s.id AND (e.air_day IS NULL OR e.air_day>=?)
                )) AS active FROM seasons s LEFT JOIN season_cache_state c ON c.season_id=s.id
                WHERE s.media_id=? ORDER BY s.position
                """, arguments: [today - 7, today, parent.value])
            return rows.compactMap { row in
                if !(row["active"] as Bool), let raw: String = row["language"],
                   let cached = PortablePreferences.Language(rawValue: raw),
                   let fetched = PortableInstant(epochSeconds: row["fetched_s"], nanoseconds: row["fetched_ns"]),
                   MetadataStamp(fetched: fetched, language: cached).isFresh(at: now, language: language) {
                    return nil
                }
                return SeasonNumber(row["position"])
            }
        }
    }
}

extension MetadataRefreshCoordinator {
    func refreshCalendar() async -> CalendarResult {
        guard !calendarBusy else { return CalendarResult(outcome: .skipped, skipped: 1) }
        calendarBusy = true
        defer { calendarBusy = false }
        var result = CalendarResult(outcome: .empty)
        let revision = credentials.credentialRevision
        do {
            try Task.checkCancellation()
            let scope = try await store.database.captureFence(checkLanguage: true)
            let run = CalendarRun(scope: scope, credentials: revision)
            let cohort = try await store.beginCalendar(run)
            guard !cohort.isEmpty else { return result }
            guard try credentials.readCredentialSnapshot().token != nil else {
                return CalendarResult(outcome: .missingCredentials, needsCredentials: true)
            }
            await withTaskGroup(of: CalendarResult.self) { group in
                var pending = cohort.makeIterator()
                for _ in 0..<min(3, cohort.count) {
                    if let title = pending.next() {
                        group.addTask { await self.calendarTitle(title, run: run) }
                    }
                }
                while let item = await group.next() {
                    result.merge(item)
                    guard result.outcome == .empty else { continue }
                    if item.outcome == .obsolete || item.outcome == .cancelled {
                        result.outcome = item.outcome
                        group.cancelAll()
                        continue
                    }
                    if let title = pending.next(), !Task.isCancelled {
                        group.addTask { await self.calendarTitle(title, run: run) }
                    }
                }
            }
            try Task.checkCancellation()
            if result.outcome == .obsolete || result.outcome == .cancelled { return result }
            let committed = result.committed
            let end = store.clock()
            try await store.database.writeConditional(expecting: scope) { [credentials] db in
                guard credentials.credentialRevision == revision else { throw PersistenceError.staleGeneration }
                if committed {
                    try db.execute(sql: "UPDATE calendar_refresh SET succeeded=? WHERE job=?", arguments: [end.iso8601, run.id])
                    guard db.changesCount == 1 else { throw PersistenceError.staleGeneration }
                }
                return ((), false)
            }
            if committed {
                result.outcome = result.failures + result.stale > 0 ? .partial : .success
            } else {
                result.outcome = result.failures > 0 ? .failure : .obsolete
            }
        } catch {
            if Task.isCancelled { result.outcome = .cancelled }
            else if Self.obsolete(error) || credentials.credentialRevision != revision { result.outcome = .obsolete }
            else { result.outcome = .failure; result.failures += 1 }
        }
        return result
    }

    private static func obsolete(_ error: Error) -> Bool {
        guard let cause = error as? PersistenceError else { return false }
        return [.staleGeneration, .staleLanguage, .restoreActive].contains(cause)
    }

    private func calendarTitle(_ title: MediaReference, run: CalendarRun) async -> CalendarResult {
        var result = CalendarResult(outcome: .success)
        func record(_ error: Error) {
            if Task.isCancelled { result.outcome = .cancelled }
            else if Self.obsolete(error) || error is CancellationError || credentials.credentialRevision != run.credentials {
                result.outcome = .obsolete
            } else if error as? PersistenceError == .staleRevision {
                result.stale += 1
            } else {
                result.failures += 1
                if let cause = error as? BingeeError, cause == .unauthorizedToken || cause == .missingCredentials {
                    result.needsCredentials = true
                }
            }
        }
        do {
            try await refresh(title, force: true, calendar: run)
            result.titles = 1
            if title.kind == .tvSeries, let language = run.scope.language {
                for number in try await store.calendarSeasons(title, language: language) {
                    do {
                        try await refresh(title, season: number, force: true, calendar: run)
                        result.seasons += 1
                    } catch {
                        record(error)
                        if result.outcome != .success || result.stale > 0 { break }
                    }
                }
            }
        } catch { record(error) }
        return result
    }
}
