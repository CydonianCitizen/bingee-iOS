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

    mutating func request(force: Bool) {
        self.force = force
        attempt = UUID()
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
                state.failure = nil
                state.loading = true
                defer { if !Task.isCancelled { state.loading = false } }
                do {
                    try await coordinator.refresh(reference, season: season, force: force)
                } catch {
                    guard !Task.isCancelled else { return }
                    if error is CancellationError {
                        if !coordinator.credentials.hasStoredToken() { state.failure = .missingCredentials }
                    } else {
                        state.failure = .from(error)
                    }
                }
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
                    NavigationLink("Privacy & Credentials") {
                        PrivacyAndCredentialsView(credentialRepository: coordinator.credentials)
                    }
                }
                if failure != .missingCredentials {
                    Button("Retry") { state.request(force: true) }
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
                Button("Refresh season", systemImage: "arrow.clockwise") { state.request(force: true) }
            }
            RefreshFailure(state: $state)
        }
        .padding(.vertical, 8)
        .modifier(RefreshTask(reference: reference, season: number, state: $state))
    }
}
