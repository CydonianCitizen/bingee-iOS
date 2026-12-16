import Foundation

/// Builds the app's complete persistence-backed dependency graph.
/// Concurrent startup requests share the same attempt, while a later request can retry after failure.
@MainActor
final class AppContainerFactory {
    typealias Builder = @MainActor () async throws -> AppContainer

    private struct Attempt {
        let id: UUID
        let task: Task<AppContainer, Error>
    }

    private let builder: Builder
    private var currentAttempt: Attempt?

    init(builder: @escaping Builder) {
        self.builder = builder
    }

    func makeContainer() async throws -> AppContainer {
        let attempt: Attempt
        if let currentAttempt {
            attempt = currentAttempt
        } else {
            let id = UUID()
            let builder = self.builder
            let task = Task { @MainActor in
                // Give SwiftUI a chance to draw the startup progress before opening SQLite.
                await Task.yield()
                return try await builder()
            }
            attempt = Attempt(id: id, task: task)
            currentAttempt = attempt
        }

        do {
            let container = try await attempt.task.value
            clearAttempt(id: attempt.id)
            return container
        } catch {
            clearAttempt(id: attempt.id)
            throw error
        }
    }

    private func clearAttempt(id: UUID) {
        guard currentAttempt?.id == id else { return }
        currentAttempt = nil
    }
}

#if DEBUG
@MainActor
final class StartupFailureInjection {
    enum Failure: Error {
        case synthetic
    }

    private let alwaysFail: Bool
    private var failuresRemaining: Int

    init(arguments: [String], isRunningUITests: Bool) {
        alwaysFail = isRunningUITests && arguments.contains("-bingee-startup-fail-persistently")
        failuresRemaining = isRunningUITests && arguments.contains("-bingee-startup-fail-once") ? 1 : 0
    }

    func failIfRequested() throws {
        if alwaysFail || failuresRemaining > 0 {
            if failuresRemaining > 0 { failuresRemaining -= 1 }
            throw Failure.synthetic
        }
    }
}
#endif
