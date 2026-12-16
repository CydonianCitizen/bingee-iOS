import SwiftUI

private struct RefreshEnvironmentKey: EnvironmentKey {
    static let defaultValue: MetadataRefreshCoordinator? = nil
}

extension EnvironmentValues {
    var metadataRefresh: MetadataRefreshCoordinator? {
        get { self[RefreshEnvironmentKey.self] }
        set { self[RefreshEnvironmentKey.self] = newValue }
    }
}

struct RefreshPresentation {
    var loading = false
    var failure: SearchErrorKind?
    var force = false
    var attempt = UUID()
    private var activeOperations: Set<UUID> = []

    mutating func request(force: Bool) {
        self.force = force
        attempt = UUID()
    }

    mutating func beginOperation() -> UUID {
        let id = UUID()
        activeOperations.insert(id)
        loading = true
        failure = nil
        return id
    }

    mutating func finishOperation(_ id: UUID, failure: SearchErrorKind?) {
        guard activeOperations.remove(id) != nil else { return }
        self.failure = failure
        loading = !activeOperations.isEmpty
    }
}

/// Runs every Details refresh through the same coordinator flight and keeps the caller
/// suspended until its refresh consumer has completed or been cancelled.
@MainActor
func performMetadataRefresh(
    _ coordinator: MetadataRefreshCoordinator?,
    reference: MediaReference,
    season: SeasonNumber? = nil,
    state: Binding<RefreshPresentation>,
    force: Bool
) async {
    guard let coordinator else { return }
    let operation = state.wrappedValue.beginOperation()
    do {
        try await coordinator.refresh(reference, season: season, force: force)
        state.wrappedValue.finishOperation(operation, failure: nil)
    } catch {
        let failure: SearchErrorKind?
        if error is CancellationError {
            failure = coordinator.credentials.hasStoredToken() ? nil : .missingCredentials
        } else {
            failure = .from(error)
        }
        state.wrappedValue.finishOperation(operation, failure: failure)
    }
}

struct RefreshTask: ViewModifier {
    @Environment(\.metadataRefresh) private var coordinator
    @Environment(\.locale) private var locale
    let reference: MediaReference
    var season: SeasonNumber?
    @Binding var state: RefreshPresentation

    func body(content: Content) -> some View {
        content
            .task {
                guard let coordinator else { return }
                var revision = coordinator.credentials.credentialRevision
                for await next in coordinator.credentials.observeCredentialChanges() {
                    guard !Task.isCancelled else { return }
                    if next != revision {
                        revision = next
                        state.request(force: false)
                    }
                }
            }
            .task(id: [locale.identifier, state.attempt.uuidString]) {
                guard let coordinator else { return }
                let force = state.force
                state.force = false
                await performMetadataRefresh(coordinator, reference: reference, season: season, state: $state, force: force)
            }
    }
}

struct RefreshFailure: View {
    @Environment(\.metadataRefresh) private var coordinator
    @Binding var state: RefreshPresentation

    var body: some View {
        if let failure = state.failure {
            let presentation = SearchErrorPresentation(errorKind: failure)
            VStack(alignment: .leading, spacing: 8) {
                Label(failure == .unknown || failure == .missingData ? "Couldn’t refresh details" : presentation.title,
                      systemImage: presentation.systemImage)
                if failure.offersCredentialSettings, let coordinator {
                    NavigationLink {
                        PrivacyAndCredentialsView(credentialRepository: coordinator.credentials)
                    } label: {
                        Text("Privacy & Credentials").secondaryActionTarget()
                    }
                }
                if failure != .missingCredentials {
                    Button { state.request(force: true) } label: {
                        Text("Retry").secondaryActionTarget()
                    }
                        .accessibilityIdentifier("metadata.retry")
                }
            }
            .font(.subheadline)
        }
    }
}

struct SeasonRefreshView: View {
    let reference: MediaReference
    let number: SeasonNumber
    @State private var state = RefreshPresentation()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.loading {
                ProgressView("Loading episodes…")
            } else if state.failure == nil {
                Button { state.request(force: true) } label: {
                    Label("Refresh season", systemImage: "arrow.clockwise").secondaryActionTarget()
                }
            }
            RefreshFailure(state: $state)
        }
        .padding(.vertical, 8)
        .modifier(RefreshTask(reference: reference, season: number, state: $state))
    }
}
