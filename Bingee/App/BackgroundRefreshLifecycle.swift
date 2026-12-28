import BackgroundTasks
import Foundation
import os
import UIKit

/// Lets work started on screen continue for the short time the system grants after leaving the app.
@MainActor
func withBackgroundTime<Value: Sendable>(_ operation: () async -> Value) async -> Value {
    var identifier = UIBackgroundTaskIdentifier.invalid
    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
    identifier = UIApplication.shared.beginBackgroundTask(withName: "TMDB import") { end() }
    defer { end() }
    return await operation()
}

@MainActor
protocol CalendarBackgroundScheduler {
    func register(_ launch: @escaping @MainActor (any CalendarBackgroundTask) -> Void) -> Bool
    func pendingDate() async -> Date?
    func submit(earliest: Date) throws
}

@MainActor
protocol CalendarBackgroundTask {
    func onExpiration(_ handler: (@Sendable () -> Void)?)
    func complete(success: Bool)
}

extension BGAppRefreshTask: CalendarBackgroundTask {
    func onExpiration(_ handler: (@Sendable () -> Void)?) { expirationHandler = handler }
    func complete(success: Bool) { setTaskCompleted(success: success) }
}

struct AppleCalendarBackgroundScheduler: CalendarBackgroundScheduler {
    static func identifier(for bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> String {
        "\(bundleIdentifier ?? "com.cydoniancitizen.bingee").calendar-refresh"
    }
    static var identifier: String { identifier() }
    private static var registration: Bool?

    func register(_ launch: @escaping @MainActor (any CalendarBackgroundTask) -> Void) -> Bool {
        if let registered = Self.registration { return registered }
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let refresh = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                launch(refresh)
            }
        }
        Self.registration = registered
        return registered
    }

    func pendingDate() async -> Date? {
        await BGTaskScheduler.shared.pendingTaskRequests().first {
            $0.identifier == Self.identifier
        }.map { $0.earliestBeginDate ?? .distantPast }
    }

    func submit(earliest: Date) throws {
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = earliest
        try BGTaskScheduler.shared.submit(request)
    }
}

@MainActor
final class BackgroundRefreshLifecycle {
    private struct PendingLaunch {
        let task: any CalendarBackgroundTask
        let execution: CalendarTaskExecution
    }

    private var coordinator: MetadataRefreshCoordinator?
    private let scheduler: any CalendarBackgroundScheduler
    private var notifications: ReleaseNotificationCoordinator?
    private let logger = Logger(subsystem: "com.cydoniancitizen.bingee", category: "CalendarRefresh")
    private var registered = false
    private var didRegister = false
    private var foreground: Task<Void, Never>?
    private var scheduling = false
    private var scheduleAgain = false
    private var awaitingStartup = true
    private var waitingForContainer: [PendingLaunch] = []
    /// A cold background launch may never connect a scene, so the launch itself opens the database.
    var openContainer: (() -> Void)?

    init(coordinator: MetadataRefreshCoordinator?, scheduler: any CalendarBackgroundScheduler,
         notifications: ReleaseNotificationCoordinator? = nil) {
        self.coordinator = coordinator
        self.scheduler = scheduler
        self.notifications = notifications
    }

    func register() {
        guard !didRegister else { return }
        didRegister = true
        registered = scheduler.register { [self] task in launch(task) }
        if !registered { logger.notice("Calendar refresh handler could not be registered") }
    }

    func attach(coordinator: MetadataRefreshCoordinator?, notifications: ReleaseNotificationCoordinator?) {
        self.coordinator = coordinator
        self.notifications = notifications
        awaitingStartup = false
        guard coordinator != nil else { startupFailed(); return }
        let pending = waitingForContainer
        waitingForContainer.removeAll()
        for launch in pending {
            run(launch.task, execution: launch.execution)
        }
    }

    func startupFailed() {
        awaitingStartup = false
        let pending = waitingForContainer
        waitingForContainer.removeAll()
        for launch in pending {
            launch.task.onExpiration(nil)
            launch.task.complete(success: false)
            _ = launch.execution.finish(success: false)
        }
    }

    func sceneActivated() {
        guard foreground == nil, let coordinator else { return }
        foreground = Task {
            defer { foreground = nil }
            if (try? await coordinator.hasInterruptedImport()) == true {
                _ = await withBackgroundTime { await coordinator.refreshCalendar(importing: true) }
            }
            let now = coordinator.store.clock().epochSeconds
            if let due = try? await nextDue(), due <= now {
                _ = await coordinator.refreshCalendar(background: true)
            }
            await schedule()
        }
    }

    func schedule(launching: Bool = false) async {
        guard registered, let coordinator else { return }
        if scheduling {
            scheduleAgain = true
            return
        }
        scheduling = true
        defer { scheduling = false }
        repeat {
            scheduleAgain = false
            do {
                guard let due = try await nextDue() else { return }
                let now = coordinator.store.clock().epochSeconds
                // Foreground normally handles already-due work. Leave the system a future opportunity.
                let earliest = Date(timeIntervalSince1970: TimeInterval(due == 0 && !launching ? now + BackgroundRefreshPlan.interval
                                                                       : max(now + 1800, due)))
                if let pending = await scheduler.pendingDate(),
                   pending <= earliest, pending.timeIntervalSince1970 >= TimeInterval(due) {
                    continue
                }
                // Submission with the same identifier replaces the previous request.
                try scheduler.submit(earliest: earliest)
            } catch {
                logger.notice("Calendar refresh request could not be scheduled")
            }
        } while scheduleAgain
    }

    private func nextDue() async throws -> Int64? {
        guard let coordinator else { return nil }
        return try await coordinator.store.database.read { try BackgroundRefreshPlan.nextDue($0) }
    }

    private func launch(_ task: any CalendarBackgroundTask) {
        logger.notice("Calendar background refresh delivered")
        let execution = CalendarTaskExecution()
        task.onExpiration { [weak self] in
            execution.expire()
            Task { @MainActor in
                guard let self, let index = self.waitingForContainer.firstIndex(where: { $0.execution === execution }) else { return }
                let pending = self.waitingForContainer.remove(at: index)
                pending.task.onExpiration(nil)
                pending.task.complete(success: execution.finish(success: false))
            }
        }
        guard coordinator != nil else {
            guard awaitingStartup else {
                task.onExpiration(nil)
                task.complete(success: false)
                return
            }
            waitingForContainer.append(PendingLaunch(task: task, execution: execution))
            openContainer?()
            return
        }
        run(task, execution: execution)
    }

    private func run(_ task: any CalendarBackgroundTask, execution: CalendarTaskExecution) {
        let worker = Task {
            // Install a future request even if the process is interrupted during refresh.
            await schedule(launching: true)
            let result = await coordinator?.refreshCalendar(background: true)
            if !Task.isCancelled { await schedule() }
            if !Task.isCancelled, result?.committed == true, let notifications {
                // A background launch may have no active scene. Reconcile before releasing its execution time.
                _ = await notifications.enqueue().value
            }
            let success = result.map { [.success, .partial, .empty, .skipped].contains($0.outcome) } ?? false
            let completion = execution.finish(success: success)
            let outcome = result?.outcome.rawValue ?? "unavailable"
            logger.notice("Calendar background refresh completed, outcome \(outcome, privacy: .public), success \(completion)")
            task.complete(success: completion)
            task.onExpiration(nil)
        }
        execution.start(worker)
    }
}

private final class CalendarTaskExecution: Sendable {
    private enum State: Sendable {
        case waiting, running(Task<Void, Never>), expired, finished
    }
    private let state = OSAllocatedUnfairLock(initialState: State.waiting)

    func start(_ worker: Task<Void, Never>) {
        state.withLock {
            if case .waiting = $0 { $0 = .running(worker) }
            else if case .expired = $0 { worker.cancel() }
        }
    }

    func expire() {
        let worker = state.withLock { state -> Task<Void, Never>? in
            switch state {
            case .waiting: state = .expired; return nil
            case .running(let worker): state = .expired; return worker
            case .expired, .finished: return nil
            }
        }
        worker?.cancel()
    }

    func finish(success: Bool) -> Bool {
        state.withLock {
            let expired = if case .expired = $0 { true } else { false }
            $0 = .finished
            return success && !expired
        }
    }
}
