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
    var wait: ProviderWait?
    var force = false
    var confirmed: ProviderWait?
    var attempt = UUID()
    private var activeOperations: Set<UUID> = []

    mutating func request(force: Bool, confirming wait: ProviderWait? = nil) {
        self.force = force
        confirmed = wait
        attempt = UUID()
    }

    mutating func beginOperation() -> UUID {
        let id = UUID()
        activeOperations.insert(id)
        loading = true
        failure = nil
        wait = nil
        return id
    }

    mutating func finishOperation(_ id: UUID, failure: SearchErrorKind?, wait: ProviderWait? = nil) {
        guard activeOperations.remove(id) != nil else { return }
        self.failure = failure
        self.wait = wait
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
    force: Bool,
    confirming wait: ProviderWait? = nil
) async {
    guard let coordinator else { return }
    let operation = state.wrappedValue.beginOperation()
    do {
        try await coordinator.refresh(reference, season: season, force: force, confirming: wait)
        state.wrappedValue.finishOperation(operation, failure: nil)
    } catch {
        let failure: SearchErrorKind?
        if error is CancellationError {
            failure = coordinator.credentials.hasStoredToken() ? nil : .missingCredentials
        } else {
            failure = .from(error)
        }
        // A wait explains both a refused request and one that was never sent.
        let isWaiting = failure == .rateLimited || failure == .remoteServiceFailure
        let wait = isWaiting ? try? await coordinator.activeWait() : nil
        state.wrappedValue.finishOperation(operation, failure: failure, wait: wait)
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
                let force = state.force, confirmed = state.confirmed
                state.force = false
                state.confirmed = nil
                await performMetadataRefresh(coordinator, reference: reference, season: season, state: $state,
                                             force: force, confirming: confirmed)
            }
    }
}

struct RefreshFailure: View {
    @Environment(\.metadataRefresh) private var coordinator
    @Binding var state: RefreshPresentation

    var body: some View {
        if let wait = state.wait {
            VStack(alignment: .leading, spacing: 8) {
                ProviderWaitNotice(wait: wait) { state.request(force: true, confirming: wait) }
                if !wait.allowsAttempt { retry }
            }
            .font(.subheadline)
        } else if let failure = state.failure {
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
                if failure != .missingCredentials { retry }
            }
            .font(.subheadline)
        }
    }

    private var retry: some View {
        Button { state.request(force: true) } label: {
            Text("Retry").secondaryActionTarget()
        }
        .accessibilityIdentifier("metadata.retry")
    }
}

/// Says when TMDB accepts requests again. Only a wait longer than a day offers one confirmed request.
struct ProviderWaitNotice: View {
    @Environment(\.locale) private var locale
    @Environment(\.dateFormat) private var dateFormat
    let wait: ProviderWait
    let attempt: () -> Void
    @State private var isConfirming = false

    var body: some View {
        // On iOS 18 the alert may never open, and the button stays dead, unless the body reads its state.
        let _ = isConfirming
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("provider.wait")
            if wait.allowsAttempt {
                Button { isConfirming = true } label: {
                    Text("Try once now…").secondaryActionTarget()
                }
                .accessibilityIdentifier("provider.wait.attempt")
                .alert("Try before the wait ends?", isPresented: $isConfirming) {
                    Button("Try once", action: attempt)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("bingee sends a single request. If TMDB doesn’t accept it, the wait continues.")
                }
            }
        }
    }

    private var message: LocalizedStringKey {
        switch wait.cause {
        case .rateLimited: "TMDB is limiting requests. Next possible attempt: \(when)."
        case .remoteServiceFailure: "TMDB is temporarily unavailable. Next possible attempt: \(when)."
        default: "TMDB asked bingee to wait. Next possible attempt: \(when)."
        }
    }

    private var when: String {
        // Rounded up, so that the minute shown is never too early.
        let minute = Int64((wait.date.timeIntervalSince1970 / 60).rounded(.up)) * 60
        let date = Date(timeIntervalSince1970: TimeInterval(minute))
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        guard !Calendar.current.isDateInToday(date),
              let day = PortableInstant(epochSeconds: minute, nanoseconds: 0)?.civilDate(in: .current) else { return time }
        return "\(dateFormat.string(from: day)), \(time)"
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
