import Foundation
import GRDB
import os

struct CalendarResult: Sendable {
    enum Outcome: String, Sendable {
        case success, partial, failure, missingCredentials, empty, skipped, cancelled, obsolete
    }
    var outcome: Outcome
    var titles = 0
    var seasons = 0
    /// Responses written by this run. A title that an earlier run already downloaded is not one of them.
    var saved = 0
    var skipped = 0
    var failures = 0
    var stale = 0
    var needsCredentials = false
    var temporary = false
    var permanentFailure = false
    var retryAfter: Date?
    var rejectedCredentials = false
    var rateLimited = false
    var committed: Bool { saved > 0 }
    /// Nothing is left that a later attempt could still download.
    var isConclusive: Bool {
        [.success, .partial, .failure].contains(outcome)
            && !temporary && !needsCredentials && !rateLimited && stale == 0 && skipped == 0
    }

    mutating func merge(_ other: Self) {
        titles += other.titles
        seasons += other.seasons
        saved += other.saved
        skipped += other.skipped
        failures += other.failures
        stale += other.stale
        needsCredentials = needsCredentials || other.needsCredentials
        rejectedCredentials = rejectedCredentials || other.rejectedCredentials
        rateLimited = rateLimited || other.rateLimited
        temporary = temporary || other.temporary
        permanentFailure = permanentFailure || other.permanentFailure
        retryAfter = [retryAfter, other.retryAfter].compactMap { $0 }.max()
    }
}

struct CalendarRun: Sendable {
    /// Marks the stored job until every title of a restored backup has been downloaded.
    static let importPrefix = "import:"

    let id: String
    let scope: WriteFence
    let credentials: UInt64
    let background: Bool
    let isImport: Bool
    /// The import itself is being continued, rather than a Home refresh that finds it unfinished.
    let continuesImport: Bool
    let deferred = OSAllocatedUnfairLock(initialState: false)
    private let networkFailures = OSAllocatedUnfairLock(initialState: 0)

    init(scope: WriteFence, credentials: UInt64, background: Bool = false,
         isImport: Bool = false, continuesImport: Bool = false) {
        self.scope = scope
        self.credentials = credentials
        self.background = background
        self.isImport = isImport
        self.continuesImport = continuesImport
        id = (isImport ? Self.importPrefix : "") + UUID().uuidString
    }

    /// A requested refresh reloads every title. An import only downloads what is still missing.
    var skipsDownloaded: Bool { isImport && !background }

    /// A restore clears every stamp, so while its import is unfinished any stamp belongs to it.
    /// A Home refresh still replaces the old ones, in case a title keeps the import unfinished for days.
    func isDownloaded(_ stamp: MetadataStamp, at now: PortableInstant) -> Bool {
        guard skipsDownloaded, let language = scope.language, stamp.language == language else { return false }
        return continuesImport || stamp.isFresh(at: now, language: language)
    }

    /// An import resumes on its own, so without a connection it must not try every remaining title.
    func recordNetwork(failed: Bool) {
        guard skipsDownloaded else { return }
        let count = networkFailures.withLock { count in
            count = failed ? count + 1 : 0
            return count
        }
        if count >= 10 { deferred.withLock { $0 = true } }
    }

    static func reference(_ row: Row) throws -> MediaReference {
        guard let kind = MediaKind(portableName: row["kind"]),
              let id = ExternalIdentifier(provider: .tmdb, literal: row["primary_ext"])
        else { throw PersistenceError.invalidRecord }
        return MediaReference(kind: kind, identifier: id)
    }

    func install(_ db: Database, at start: PortableInstant) throws {
        try db.execute(sql: """
            INSERT INTO calendar_refresh(singleton,attempted,job) VALUES(1,?,?)
            ON CONFLICT(singleton) DO UPDATE SET attempted=excluded.attempted,job=excluded.job,
                base_revision=NULL,last_revision=NULL
            """, arguments: [start.iso8601, id])
    }

    static func requireMember(_ db: Database, _ owner: MediaLocalID?) throws {
        guard let owner, try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM library_membership WHERE media_id=?)
            """, arguments: [owner.value]) == true else { throw CalendarSkip.ineligible }
    }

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
            try run.install(db, at: start)
            // Abandoned series remain library members. Resolve the primary reference once per parent.
            let rows = try Row.fetchAll(db, sql: """
                WITH eligible AS (
                    SELECT media_id FROM library_membership UNION SELECT media_id FROM favorites
                )
                SELECT m.kind, CAST(a.external_id AS TEXT) AS primary_ext
                FROM eligible e JOIN media m ON m.id=e.media_id
                JOIN media_aliases a ON a.media_id=m.id AND a.is_alias=0
                ORDER BY m.id
                """)
            // Nothing is left to download, so an unfinished import ends here.
            if rows.isEmpty {
                try db.execute(sql: "UPDATE calendar_refresh SET job=? WHERE job=?", arguments: [UUID().uuidString, run.id])
            }
            return (try rows.map(CalendarRun.reference), false)
        }
    }

    func calendarSeasons(_ reference: MediaReference, run: CalendarRun,
                         validate: @escaping @Sendable () throws -> Void) async throws -> [SeasonNumber] {
        let now = clock()
        let today = try Self.resolveToday(now, timeZone: timeZone()).epochDay
        guard let language = run.scope.language else { throw PersistenceError.invalidRecord }
        let candidates: @Sendable (Database) throws -> (MediaLocalID, [CalendarSeason]) = { db in
            let owner = try PortableStore.resolveMedia(db, reference: reference)
            if run.background { try CalendarRun.requireMember(db, owner) }
            guard let owner else { throw PersistenceError.missingParent }
            // Read after title reconciliation, including unmatched cached rows.
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.position,c.*, (coalesce(s.air_day>=?,0) OR EXISTS(
                    SELECT 1 FROM episodes e WHERE e.season_id=s.id AND e.is_withdrawn=0 AND (e.air_day IS NULL OR e.air_day>=?)
                )) AS active FROM seasons s LEFT JOIN season_cache_state c ON c.season_id=s.id
                WHERE s.media_id=? ORDER BY s.position
                """, arguments: [today - 7, today, owner.value])
            return (owner, rows.compactMap { row in
                let active: Bool = row["active"]
                let seconds: Int64? = row["fetched_s"]
                if !active || run.skipsDownloaded, let seconds, let raw: String = row["language"],
                   let cached = PortablePreferences.Language(rawValue: raw),
                   let fetched = PortableInstant(epochSeconds: seconds, nanoseconds: row["fetched_ns"]),
                   case let stamp = MetadataStamp(fetched: fetched, language: cached),
                   run.isDownloaded(stamp, at: now) || (!active && stamp.isFresh(at: now, language: language)) {
                    return nil
                }
                return SeasonNumber(row["position"]).map {
                    CalendarSeason(number: $0, active: active, unfetched: seconds == nil)
                }
            })
        }
        guard run.background else {
            return try await database.read { try candidates($0).1.map(\.number) }
        }
        try Task.checkCancellation()
        return try await database.writeConditional(expecting: run.scope) { db in
            try validate()
            let (owner, seasons) = try candidates(db)
            let cursor = try Int32.fetchOne(db, sql: "SELECT season_cursor FROM background_refresh_titles WHERE media_id=?",
                                           arguments: [owner.value])
            let batch = BackgroundRefreshPlan.seasonBatch(seasons, cursor: cursor)
            if let first = batch.first, let last = batch.last {
                try db.execute(sql: "UPDATE background_refresh_titles SET season_first=?,season_cursor=? WHERE media_id=?",
                               arguments: [first.value, last.value, owner.value])
            }
            return (batch, false)
        }
    }
}

struct CalendarSeason: Sendable {
    let number: SeasonNumber
    let active: Bool
    let unfetched: Bool
}

enum CalendarSkip: Error { case ineligible, sharedWork }

extension MetadataRefreshCoordinator {
    /// TMDB documents a ceiling near 40 requests per second, shared by every device behind one IP address.
    static let calendarRequestInterval: Duration = .milliseconds(34)
    private static let longestRateLimitWait: Duration = .seconds(30)

    private func calendarTurn() async throws {
        while true {
            try Task.checkCancellation()
            if calendarPausedUntil > .now {
                try await Task.sleep(until: calendarPausedUntil, clock: .continuous)
                continue
            }
            let turn = max(.now, nextCalendarRequest)
            nextCalendarRequest = turn + Self.calendarRequestInterval
            try await Task.sleep(until: turn, clock: .continuous)
            if calendarPausedUntil <= .now { return }
        }
    }

    // A requested refresh waits out a rate limit. A background run stops and records the cooldown instead.
    private func calendarFetch(_ title: MediaReference, season: SeasonNumber? = nil, run: CalendarRun) async throws {
        var attempt = 1
        while true {
            try await calendarTurn()
            do {
                try await refresh(title, season: season, force: true, calendar: run)
                run.recordNetwork(failed: false)
                return
            } catch {
                if error as? BingeeError == .networkUnavailable { run.recordNetwork(failed: true) }
                guard !run.background, attempt < 3, let wait = rateLimitWait(error, attempt: attempt) else { throw error }
                calendarPausedUntil = max(calendarPausedUntil, .now + wait)
                attempt += 1
            }
        }
    }

    private func rateLimitWait(_ error: Error, attempt: Int) -> Duration? {
        let advice = error as? TMDBRetryAdvice
        guard (advice?.cause ?? error as? BingeeError) == .rateLimited else { return nil }
        guard let earliest = advice?.earliest else { return .seconds(attempt * 2) }
        let now = store.clock()
        let seconds = earliest.timeIntervalSince1970 - Double(now.epochSeconds) - Double(now.nanoseconds) / 1e9
        let wait = Duration.seconds(max(1, seconds))
        return wait <= Self.longestRateLimitWait ? wait : nil
    }

    /// True after a restored backup's download stopped early, including when the app was closed.
    func hasInterruptedImport() async throws -> Bool {
        guard !calendarBusy else { return false }
        return try await storedImport()
    }

    private func storedImport() async throws -> Bool {
        try await store.database.read { db in
            try String.fetchOne(db, sql: "SELECT job FROM calendar_refresh")?.hasPrefix(CalendarRun.importPrefix) == true
        }
    }

    func refreshCalendar(
        background: Bool = false, importing: Bool = false,
        progress: (@MainActor @Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async -> CalendarResult {
        guard !calendarBusy else { return CalendarResult(outcome: .skipped, skipped: 1) }
        calendarBusy = true
        defer { calendarBusy = false }
        var result = CalendarResult(outcome: .empty)
        let revision = credentials.credentialRevision
        do {
            try Task.checkCancellation()
            let scope = try await store.database.captureFence(checkLanguage: true)
            let interrupted = try await storedImport()
            let run = CalendarRun(scope: scope, credentials: revision, background: background,
                                  isImport: importing || interrupted, continuesImport: importing)
            let plan: BackgroundRefreshPlan?
            let cohort: [MediaReference]
            var credentialError: (any Error)?
            if background {
                // Capture credential availability up front, but record a due run even when unavailable.
                do {
                    if try credentials.readCredentialSnapshot().token == nil { credentialError = BingeeError.missingCredentials }
                } catch { credentialError = error }
                let now = store.clock()
                plan = try await store.database.writeConditional(expecting: scope) { [credentials] db in
                    guard credentials.credentialRevision == revision else { throw PersistenceError.staleGeneration }
                    return (try BackgroundRefreshPlan.claim(db, run: run, now: now), false)
                }
                guard let plan else { return CalendarResult(outcome: .skipped, skipped: 1) }
                cohort = plan.titles
                guard !cohort.isEmpty else { return result }
            } else {
                plan = nil
                cohort = try await store.beginCalendar(run)
            }
            if !background {
                guard !cohort.isEmpty else { return result }
                guard try credentials.readCredentialSnapshot().token != nil else {
                    return CalendarResult(outcome: .missingCredentials, needsCredentials: true)
                }
            }
            if !cohort.isEmpty, let credentialError {
                result.outcome = .missingCredentials
                result.needsCredentials = true
                if case BingeeError.keychainFailure = credentialError {
                    result.outcome = .failure
                    result.failures = 1
                    result.needsCredentials = false
                    result.temporary = true
                }
            }
            await withTaskGroup(of: CalendarResult.self) { group in
                var pending = cohort.makeIterator()
                var completed = 0
                await progress?(0, cohort.count)
                for _ in 0..<(credentialError == nil ? min(3, cohort.count) : 0) {
                    if let title = pending.next() {
                        _ = group.addTaskUnlessCancelled { await self.calendarTitle(title, run: run) }
                    }
                }
                while let item = await group.next() {
                    result.merge(item)
                    completed += 1
                    await progress?(completed, cohort.count)
                    guard result.outcome == .empty else { continue }
                    if item.outcome == .obsolete || item.outcome == .cancelled {
                        result.outcome = item.outcome
                        group.cancelAll()
                        continue
                    }
                    if !run.deferred.withLock({ $0 }),
                       let title = pending.next(), !Task.isCancelled {
                        _ = group.addTaskUnlessCancelled { await self.calendarTitle(title, run: run) }
                    }
                }
            }
            if Task.isCancelled { result.outcome = .cancelled }
            if result.outcome == .obsolete || result.outcome == .cancelled {
                if background, let retryAfter = result.retryAfter {
                    try await store.database.writeConditional(expecting: scope) { [credentials] db in
                        guard credentials.credentialRevision == revision else { throw PersistenceError.staleGeneration }
                        try BackgroundRefreshPlan.recordCooldown(db, until: retryAfter)
                        return ((), false)
                    }
                }
                return result
            }
            if result.outcome == .empty, !cohort.isEmpty {
                if result.committed {
                    result.outcome = result.failures + result.stale + (background ? result.skipped : 0) > 0 ? .partial : .success
                } else if result.failures > 0 {
                    result.outcome = .failure
                } else if result.stale > 0 {
                    result.outcome = .obsolete
                } else {
                    // Everything was already here: the import is complete even though nothing new arrived.
                    result.outcome = result.titles == cohort.count && result.skipped == 0 ? .success : .skipped
                }
            }
            let finished = result
            let end = store.clock()
            try await store.database.writeConditional(expecting: scope) { [credentials] db in
                guard credentials.credentialRevision == revision else { throw PersistenceError.staleGeneration }
                if let plan {
                    try BackgroundRefreshPlan.finish(db, result: finished, attempt: plan.attempt, now: end)
                } else if finished.committed {
                    try db.execute(sql: "UPDATE calendar_refresh SET succeeded=? WHERE job=?", arguments: [end.iso8601, run.id])
                    guard db.changesCount == 1 else { throw PersistenceError.staleGeneration }
                }
                if run.skipsDownloaded, finished.isConclusive {
                    try db.execute(sql: "UPDATE calendar_refresh SET job=? WHERE job=?", arguments: [UUID().uuidString, run.id])
                }
                return ((), false)
            }
        } catch {
            if Task.isCancelled { result.outcome = .cancelled }
            else if Self.obsolete(error) || credentials.credentialRevision != revision { result.outcome = .obsolete }
            else {
                result.outcome = .failure
                result.failures += 1
                result.temporary = result.temporary || error is DatabaseError
            }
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
            if error is CalendarSkip { result.skipped += 1 }
            else if Task.isCancelled { result.outcome = .cancelled }
            else if Self.obsolete(error) || error is CancellationError || credentials.credentialRevision != run.credentials {
                result.outcome = .obsolete
            } else if error as? PersistenceError == .staleRevision {
                result.stale += 1
            } else {
                result.failures += 1
                let cause = error as? BingeeError
                result.rejectedCredentials = result.rejectedCredentials || cause == .unauthorizedToken
                result.needsCredentials = result.needsCredentials || cause == .unauthorizedToken || cause == .missingCredentials
                let advice = error as? TMDBRetryAdvice
                if let advice {
                    result.rateLimited = result.rateLimited || advice.cause == .rateLimited
                    result.retryAfter = [result.retryAfter, advice.earliest].compactMap { $0 }.max()
                }
                result.rateLimited = result.rateLimited || cause == .rateLimited
                if result.rateLimited || (run.background && (result.needsCredentials || result.retryAfter != nil)) {
                    run.deferred.withLock { $0 = true }
                }
                let transient = advice != nil || cause == .rateLimited || cause == .networkUnavailable
                    || cause == .remoteServiceFailure || error is DatabaseError
                result.temporary = result.temporary || transient
                result.permanentFailure = result.permanentFailure || !transient
            }
        }
        if run.deferred.withLock({ $0 }) {
            return CalendarResult(outcome: .skipped, skipped: 1)
        }
        do {
            let stamp = run.skipsDownloaded ? try await store.metadataStamp(for: title, season: nil) : nil
            if stamp.map({ run.isDownloaded($0, at: store.clock()) }) != true {
                try await calendarFetch(title, run: run)
                result.saved += 1
            }
            result.titles = 1
        } catch { record(error) }

        // Automatic refresh can still use cached summaries after a failed title request.
        guard title.kind == .tvSeries, result.outcome == .success, result.stale == 0,
              result.titles > 0 || (run.background && result.failures > 0) else { return result }
        do {
            if run.deferred.withLock({ $0 }) {
                result.skipped += 1
                return result
            }
            let seasons = try await store.calendarSeasons(title, run: run) { [credentials] in
                guard credentials.credentialRevision == run.credentials else { throw PersistenceError.staleGeneration }
            }
            for number in seasons {
                if run.deferred.withLock({ $0 }) {
                    result.skipped += 1
                    break
                }
                do {
                    try await calendarFetch(title, season: number, run: run)
                    result.seasons += 1
                    result.saved += 1
                } catch {
                    record(error)
                    if result.outcome != .success || result.stale > 0 { break }
                }
            }
        } catch { record(error) }
        return result
    }
}
