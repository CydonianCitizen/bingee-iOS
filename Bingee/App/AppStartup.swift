import Foundation
import Observation

/// Opens the database for either the first scene or a background launch that has no scene.
@MainActor
@Observable
final class AppStartup {
    enum State {
        case starting
        case ready(AppContainer)
        #if DEBUG
        case preparing(AppContainer)
        #endif
        case incompatible
        case failed
    }

    private(set) var state = State.starting
    private(set) var isOpening = false
    @ObservationIgnored let backgroundRefresh: BackgroundRefreshLifecycle?
    @ObservationIgnored private let factory: AppContainerFactory
    @ObservationIgnored private let automaticRefresh: Bool
    @ObservationIgnored private let needsPreparation: Bool
    @ObservationIgnored private var didSweep = false
    @ObservationIgnored private var didBegin = false

    init(factory: AppContainerFactory, backgroundRefresh: BackgroundRefreshLifecycle?,
         automaticRefresh: Bool = true, needsPreparation: Bool = false) {
        self.factory = factory
        self.backgroundRefresh = backgroundRefresh
        self.automaticRefresh = automaticRefresh
        self.needsPreparation = needsPreparation
        backgroundRefresh?.openContainer = { [weak self] in self?.begin(inBackground: true) }
    }

    func beginIfNeeded() {
        if !didBegin { begin() }
    }

    func begin(inBackground: Bool = false) {
        guard !isOpening else { return }
        isOpening = true
        didBegin = true
        state = .starting
        Task {
            defer { isOpening = false }
            if !didSweep {
                didSweep = true
                await BackupTemporaryShareStore.sweepExpired()
            }
            do {
                let container = try await factory.makeContainer()
                #if DEBUG
                if needsPreparation {
                    state = .preparing(container)
                    return
                }
                #endif
                publish(container)
            } catch PersistenceError.incompatibleDatabaseSchema {
                fail(.incompatible)
            } catch {
                fail(.failed)
                // Nobody saw a background failure. The first scene gets its own attempt.
                if inBackground { didBegin = false }
            }
        }
    }

    func publish(_ container: AppContainer) {
        backgroundRefresh?.attach(
            coordinator: automaticRefresh ? container.metadataRefresh : nil,
            notifications: container.releaseNotifications
        )
        state = .ready(container)
    }

    func fail(_ failure: State = .failed) {
        backgroundRefresh?.startupFailed()
        state = failure
    }

    func showOpening() { state = .starting }
}
