import Foundation
import Testing
@testable import Bingee

@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
struct StartupRecoveryF2Tests {
    private enum InjectedFailure: Error, Equatable {
        case startup
    }

    @Test func transientFactoryFailureCanBeRetried() async throws {
        var attempts = 0
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let factory = AppContainerFactory {
            attempts += 1
            if attempts == 1 { throw InjectedFailure.startup }
            return try makeContainer(defaults: defaults)
        }

        await #expect(throws: InjectedFailure.startup) {
            _ = try await factory.makeContainer()
        }
        let container = try await factory.makeContainer()
        defer { try? container.database.close() }

        #expect(attempts == 2)
        #expect(!container.settingsStore.hasCompletedOnboarding)
    }

    @Test func persistentFailureCanBeRetriedAsANewAttempt() async {
        var attempts = 0
        let factory = AppContainerFactory {
            attempts += 1
            throw InjectedFailure.startup
        }

        for _ in 0..<2 {
            await #expect(throws: InjectedFailure.startup) {
                _ = try await factory.makeContainer()
            }
        }

        #expect(attempts == 2)
    }

    @Test func simultaneousRequestsShareOneCompleteContainer() async throws {
        let gate = StartupAttemptGate()
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var attempts = 0
        let factory = AppContainerFactory {
            attempts += 1
            await gate.pauseUntilReleased()
            return try makeContainer(defaults: defaults)
        }

        let first = Task { try await factory.makeContainer() }
        await gate.waitUntilEntered()
        let second = Task { try await factory.makeContainer() }
        await Task.yield()
        gate.release()

        let firstContainer = try await first.value
        let secondContainer = try await second.value
        defer { try? firstContainer.database.close() }
        #expect(attempts == 1)
        #expect(firstContainer === secondContainer)
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "com.cydoniancitizen.bingee.tests.startup.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func makeContainer(defaults: UserDefaults) throws -> AppContainer {
        try AppContainer(
            inMemory: true,
            defaults: defaults,
            notificationCenter: FixtureReleaseNotificationCenter(.denied)
        )
    }
}

@MainActor
private final class StartupAttemptGate {
    private var entered = false
    private var entryContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func pauseUntilReleased() async {
        entered = true
        entryContinuation?.resume()
        entryContinuation = nil
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { entryContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}
