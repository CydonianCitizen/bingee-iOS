import Foundation
import GRDB
import Observation

@MainActor
@Observable
final class ReleaseNotificationCoordinator: BackupPostCommitHandling {
    private(set) var permission: ReleaseNotificationPermission?
    private(set) var isRequesting = false
    private(set) var schedulingFailed = false

    private let database: AppDatabase
    private let settings: AppSettingsStore
    private let center: any ReleaseNotificationCenter
    private let clock: @Sendable () -> PortableInstant
    private let timeZone: @Sendable () -> TimeZone
    private var worker: Task<Bool, Never>?
    private var needsPass = false
    private var calendarVersion = 0

    init(database: AppDatabase, settings: AppSettingsStore, center: any ReleaseNotificationCenter,
         clock: @escaping @Sendable () -> PortableInstant, timeZone: @escaping @Sendable () -> TimeZone) {
        self.database = database
        self.settings = settings
        self.center = center
        self.clock = clock
        self.timeZone = timeZone
    }

    func requestAuthorization(provisional: Bool = false) async {
        guard settings.localNotificationsEnabled, !isRequesting else { return }
        isRequesting = true
        defer { isRequesting = false }
        let current = await center.permission()
        permission = current
        guard current.authorization == .undetermined, settings.localNotificationsEnabled else {
            _ = enqueue()
            return
        }
        do {
            try await center.requestAuthorization(provisional: provisional)
            _ = await enqueue().value
        } catch {
            permission = await center.permission()
            schedulingFailed = true
        }
    }

    func calendarChanged() {
        calendarVersion &+= 1
        _ = enqueue()
    }

    func enqueue() -> Task<Bool, Never> {
        needsPass = true
        if let worker { return worker }
        let task = Task {
            var success = true
            while needsPass {
                needsPass = false
                do {
                    try await reconcile()
                    success = true
                } catch {
                    success = false
                }
            }
            schedulingFailed = !success
            worker = nil
            return success
        }
        worker = task
        return task
    }

    func handleCommittedRestore(_ context: BackupPostCommitContext) async throws {
        guard await enqueue().value else { throw ReleaseNotificationError.schedulingIncomplete }
    }

    private struct Pass {
        let fence: WriteFence
        let now: Date
        let today: CivilDate
        let zone: TimeZone
        let calendarVersion: Int
        let enabled: Bool
        let permission: ReleaseNotificationPermission
    }

    private var now: Date {
        let instant = clock()
        return Date(timeIntervalSince1970: Double(instant.epochSeconds) + Double(instant.nanoseconds) / 1e9)
    }

    private func check(_ pass: Pass) async throws {
        let actual = await center.permission()
        permission = actual
        let current = try await database.coordinationState()
        let zone = timeZone()
        guard calendarVersion == pass.calendarVersion, actual == pass.permission, settings.localNotificationsEnabled == pass.enabled,
              zone.identifier == pass.zone.identifier, clock().civilDate(in: zone) == pass.today,
              current.generation == pass.fence.generation, current.revision == pass.fence.revision else {
            // An odd generation belongs to an in-progress restore. Its closing commit or rollback wakes observation.
            if current.generation.isMultiple(of: 2) { needsPass = true }
            throw PersistenceError.staleRevision
        }
    }

    private func reconcile() async throws {
        let permission = await center.permission()
        self.permission = permission
        let fence = try await database.captureFence(checkLanguage: true, checkRevision: true)
        let zone = TimeZone(identifier: timeZone().identifier) ?? timeZone()
        guard let today = clock().civilDate(in: zone) else { throw ReleaseNotificationError.invalidTrigger }
        let pass = Pass(fence: fence, now: now, today: today, zone: zone,
                        calendarVersion: calendarVersion, enabled: settings.localNotificationsEnabled, permission: permission)
        let pending = await center.pending().filter { $0.id.hasPrefix(ReleaseNotificationRequest.prefix) }
        let delivered = await center.delivered().filter { $0.key.hasPrefix(ReleaseNotificationRequest.prefix) }
        try await check(pass)

        let stamp = pass.now.timeIntervalSince1970
        let pendingByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        let snapshot = try await database.writeConditional(expecting: fence) { db in
            try db.execute(sql: """
                DELETE FROM release_notification_ledger
                WHERE updated < ? AND (token IS NULL OR expires <= ?)
                """, arguments: [stamp - ReleaseNotificationPolicy.retention, stamp])
            let initial = try ReleaseNotificationLedger.inspect(db, today: today, includeCandidates: false)
            for (id, date) in delivered where date.timeIntervalSince1970 >= stamp - ReleaseNotificationPolicy.retention {
                try ReleaseNotificationLedger.observe(db, id: id, state: .delivered, now: date.timeIntervalSince1970, observedAt: stamp)
            }
            for item in pending where delivered[item.id] == nil {
                let fireDate = item.request?.date ?? .distantPast
                let state: ReleaseNotificationLedger.State = fireDate > pass.now ? .pending : .ambiguous
                try ReleaseNotificationLedger.observe(db, id: item.id, state: state, now: stamp)
            }
            for entry in initial.entries.values where pendingByID[entry.id] == nil && delivered[entry.id] == nil {
                switch entry.state {
                case .accepted, .pending, .submitting:
                    try ReleaseNotificationLedger.observe(db, id: entry.id, state: .ambiguous, now: stamp)
                default: break
                }
            }
            let snapshot = try ReleaseNotificationLedger.inspect(db, today: today,
                        includeCandidates: pass.enabled && permission.authorization.permitsScheduling)
            for candidate in snapshot.candidates where candidate.keys.count > 1 {
                let known = Set(candidate.keys.flatMap { key in
                    snapshot.aliases[key] ?? []
                }).union(candidate.keys.compactMap { key in
                    let id = ReleaseNotificationRequest.prefix + key
                    return snapshot.entries[id] == nil ? nil : id
                })
                for id in known {
                    try ReleaseNotificationLedger.remember(db, id: id, keys: candidate.keys)
                }
            }
            return (snapshot, false)
        }

        let desired = desiredRequests(snapshot, pending: pendingByID, pass: pass)
        let desiredIDs = Set(desired.map { $0.request.id })
        let obsolete = pending.filter { !desiredIDs.contains($0.id) }
        if !obsolete.isEmpty {
            try await check(pass)
            center.remove(obsolete.map(\.id))
            let remaining = Set(await center.pending().map(\.id))
            let visible = await center.delivered()
            let cancellationTime = now
            // Record the OS result even if the personal state changed while removal was in flight.
            try await database.writeConditional { db in
                for item in obsolete where !remaining.contains(item.id) {
                    let state: ReleaseNotificationLedger.State
                    if visible[item.id] != nil {
                        state = .delivered
                    } else if let date = item.request?.date, date > cancellationTime {
                        state = .cancelled
                    } else {
                        state = .ambiguous
                    }
                    try ReleaseNotificationLedger.observe(db, id: item.id, state: state,
                                                         now: cancellationTime.timeIntervalSince1970)
                }
                return ((), false)
            }
            try await check(pass)
            if obsolete.contains(where: { remaining.contains($0.id) }) {
                throw ReleaseNotificationError.schedulingIncomplete
            }
        }

        var failed = false
        for plan in desired {
            let item = pendingByID[plan.request.id]
            if item?.request == plan.request {
                try await database.writeConditional(expecting: fence) { db in
                    try ReleaseNotificationLedger.remember(db, id: plan.request.id, keys: plan.keys)
                    return ((), false)
                }
                continue
            }
            if snapshot.entries[plan.request.id]?.locked(at: stamp) == true {
                failed = true
                continue
            }
            if !(try await submit(plan, replacing: item != nil, pass: pass)) { failed = true }
        }
        if failed { throw ReleaseNotificationError.schedulingIncomplete }
    }

    private struct Plan: Sendable {
        let request: ReleaseNotificationRequest
        let keys: [String]
        let catchUp: Bool
        let rank: Int
    }

    private func desiredRequests(_ snapshot: ReleaseNotificationLedger.Snapshot,
                                 pending: [String: PendingReleaseNotification], pass: Pass) -> [Plan] {
        let lead = Int64(snapshot.preferences.notificationLeadDays.rawValue)
        var used = Set<String>()
        var plans: [Plan] = []
        for (rank, candidate) in snapshot.candidates.enumerated() {
            guard let primary = candidate.keys.first else { continue }
            let defaultID = ReleaseNotificationRequest.prefix + primary
            let known = Set(candidate.keys.flatMap { snapshot.aliases[$0] ?? [] })
                .union(candidate.keys.map { ReleaseNotificationRequest.prefix + $0 })
            let history = known.compactMap { snapshot.entries[$0] }
            if history.contains(where: \.suppressesReplay) { continue }
            let pendingID = known.sorted().first { pending[$0]?.request != nil }
            let id = pendingID ?? history.map(\.id).min() ?? defaultID
            guard used.insert(id).inserted,
                  let timing = ReleaseNotificationPolicy.plan(day: candidate.day, lead: lead, today: pass.today,
                      now: pass.now, zone: pass.zone, pending: pending[id]?.request)
            else { continue }
            if pendingID == nil, timing.catchUp,
               history.contains(where: { $0.catchUp && $0.state == .cancelled }) { continue }
            let request = candidate.request(id: id, date: timing.date, zone: pass.zone, remaining: timing.remaining,
                                            language: snapshot.preferences.language, sound: pass.permission.sound)
            plans.append(.init(request: request, keys: candidate.keys, catchUp: timing.catchUp, rank: rank))
        }
        return Array(plans.sorted { ($0.request.date, $0.rank) < ($1.request.date, $1.rank) }
            .prefix(ReleaseNotificationPolicy.pendingLimit))
    }

    private func submit(_ plan: Plan, replacing: Bool, pass: Pass) async throws -> Bool {
        let id = plan.request.id
        let token = UUID().uuidString
        try await check(pass)
        let stamp = now.timeIntervalSince1970
        let claimed = try await database.writeConditional(expecting: pass.fence) { db in
            let claimed = try ReleaseNotificationLedger.claim(db, id: id, keys: plan.keys, token: token,
                                                               now: stamp, catchUp: plan.catchUp, replacing: replacing)
            return (claimed, false)
        }
        guard claimed else { return false }
        do {
            try await check(pass)
            let submittingAt = now.timeIntervalSince1970
            let started = try await database.writeConditional(expecting: pass.fence) { db in
                try db.execute(sql: """
                    UPDATE release_notification_ledger SET state='submitting'
                    WHERE request_id=? AND token=? AND expires>?
                    """, arguments: [id, token, submittingAt])
                return (db.changesCount == 1, false)
            }
            guard started else { return false }
            if replacing {
                let latestPending = await center.pending().first { $0.id == id }
                let delivered = await center.delivered()
                if delivered[id] != nil || (latestPending?.request?.date ?? .distantPast) <= now {
                    center.remove([id])
                    try await finish(id: id, token: token, state: delivered[id] == nil ? .ambiguous : .delivered)
                    return true
                }
            }
            try await check(pass)
        } catch {
            try await finish(id: id, token: token, state: replacing ? .pending : .cancelled)
            throw error
        }
        guard plan.request.date > now else {
            try await finish(id: id, token: token, state: replacing ? .pending : .cancelled)
            return false
        }
        do {
            try await center.add(plan.request)
        } catch {
            try await finish(id: id, token: token, state: replacing ? .accepted : .failed)
            return false
        }
        do {
            try await check(pass)
        } catch {
            center.remove([id])
            let pending = await center.pending()
            let delivered = await center.delivered()
            let state: ReleaseNotificationLedger.State
            if delivered[id] != nil {
                state = .delivered
            } else if !pending.contains(where: { $0.id == id }), plan.request.date > now {
                state = .cancelled
            } else {
                state = .ambiguous
            }
            try await finish(id: id, token: token, state: state)
            throw error
        }
        try await finish(id: id, token: token, state: .accepted)
        return true
    }

    private func finish(id: String, token: String, state: ReleaseNotificationLedger.State) async throws {
        // Acknowledge OS evidence by token even if the personal revision advanced. No portable rows are touched.
        let stamp = now.timeIntervalSince1970
        let completed = try await database.writeConditional(expecting: nil) { db in
            (try ReleaseNotificationLedger.complete(db, id: id, token: token, state: state, now: stamp), false)
        }
        guard completed else { throw ReleaseNotificationError.schedulingIncomplete }
    }
}
