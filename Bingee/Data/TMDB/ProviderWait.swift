import Foundation

/// TMDB asked for no requests before a given instant. The wait covers calendar and Details refreshes.
struct ProviderWait: Equatable, Sendable {
    /// The stored deadline. It also identifies the wait that the user confirmed.
    let deadline: Int64
    let remaining: Duration
    /// The end of the wait on the current device clock.
    let date: Date
    /// Unknown after a relaunch, because only the deadline is stored.
    let cause: BingeeError?

    /// A longer wait may come from a wrong value or a moved clock, so the user may confirm one request.
    var allowsAttempt: Bool { remaining > .seconds(24 * 60 * 60) }

    func isConfirmed(by confirmed: Self?) -> Bool { allowsAttempt && confirmed?.deadline == deadline }

    /// While the app runs, the end is measured from receipt: the device clock may move, this one may not.
    struct State {
        let deadline: Int64
        let ends: ContinuousClock.Instant
        let cause: BingeeError?
    }
}

extension MetadataRefreshCoordinator {
    private var clockSeconds: Double {
        let now = store.clock()
        return Double(now.epochSeconds) + Double(now.nanoseconds) / 1e9
    }

    func activeWait() async throws -> ProviderWait? {
        if !waitLoaded {
            let stored = try await store.database.read { try BackgroundRefreshPlan.storedWait($0) }
            if !waitLoaded {
                waitLoaded = true
                if let stored, stored > wait?.deadline ?? .min {
                    wait = .init(deadline: stored, ends: .now + .seconds(Double(stored) - clockSeconds), cause: nil)
                }
            }
        }
        while let current = wait {
            let remaining = current.ends - .now
            if remaining > .zero {
                return ProviderWait(deadline: current.deadline, remaining: remaining,
                                    date: Date(timeIntervalSince1970: clockSeconds + remaining / .seconds(1)),
                                    cause: current.cause)
            }
            wait = nil
            await saveWait()
        }
        return nil
    }

    /// Called as soon as the answer arrives, so that cancelling the refresh cannot lose the wait.
    func recordWait(_ advice: TMDBRetryAdvice) async {
        guard let earliest = advice.earliest?.timeIntervalSince1970 else { return }
        let ends = ContinuousClock.now + .seconds(earliest - clockSeconds)
        guard ends > wait?.ends ?? .now else { return }
        wait = .init(deadline: Int64(ceil(earliest)), ends: ends, cause: advice.cause)
        // A longer wait stored before a relaunch still counts.
        _ = try? await activeWait()
        await saveWait()
    }

    /// Admits the only request allowed during a wait. Nothing may suspend between reading the wait and this call.
    func takeAttempt(_ confirmed: ProviderWait?, during wait: ProviderWait) -> Bool {
        guard wait.isConfirmed(by: confirmed), !attemptRunning else { return false }
        attemptRunning = true
        return true
    }

    /// TMDB answered the confirmed request. A deadline received in the meantime stays.
    func endWait(_ deadline: Int64) async {
        guard wait?.deadline == deadline else { return }
        wait = nil
        await saveWait()
    }

    // Writes run in order and outlive the refresh that caused them.
    private func saveWait() async {
        let deadline = wait?.deadline
        let now = store.clock().epochSeconds
        let save = Task { [database = store.database, previous = waitSave] in
            await previous?.value
            try? await database.writeConditional { db in
                (try BackgroundRefreshPlan.storeWait(db, until: deadline, now: now), false)
            }
        }
        waitSave = save
        await save.value
    }
}
