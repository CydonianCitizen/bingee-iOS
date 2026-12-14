import SwiftUI

struct SettingsView: View {
    let credentialRepository: any CredentialRepository

    var body: some View {
        Form {
            Section("TMDB") {
                CredentialEditor(repository: credentialRepository)
            }
        }
        .scrollContentBackground(.hidden)
        .background(BingeeStyle.canvas)
        .navigationTitle(L10n.settingsTitle)
    }
}

struct CredentialEditor: View {
    let repository: any CredentialRepository
    var completed: (() -> Void)?
    @State private var input = ""
    @State private var stored = false
    @State private var verified = false
    @State private var error: LocalizedStringKey?
    @State private var confirming = false
    @State private var operation: Operation?
    @FocusState private var editing: Bool
    @AccessibilityFocusState private var announceError: Bool

    private enum Action { case check, save, remove }
    private struct Operation: Equatable {
        let action: Action
        let id = UUID()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BingeeStyle.gap) {
            if completed == nil || stored {
                Label(stored ? L10n.settingsTMDBConfigured : L10n.settingsTMDBNotConfigured,
                      systemImage: stored ? "lock.shield" : "wifi.slash")
            }
            Text("Use the API Read Access Token from your TMDB API settings. The legacy API key won’t work.")
                .font(.subheadline).foregroundStyle(.primary)
            SecureField("TMDB API Read Access Token", text: $input)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder).privacySensitive()
                .focused($editing).submitLabel(.done).onSubmit { editing = false }
                .frame(minHeight: 44)
                .accessibilityIdentifier("token.field")
                .disabled(operation != nil)
                .onChange(of: input) { if !input.isEmpty { error = nil; verified = false } }
            if let error {
                StatusMessage(error: error).accessibilityFocused($announceError)
            }
            if verified {
                Label("Token verified", systemImage: "checkmark.shield")
            }
            if operation != nil {
                ProgressView("Contacting Keychain or TMDB…")
                Button("Cancel", role: .cancel) { operation = nil; readStatus() }
                    .frame(minHeight: 44)
            } else {
                Button {
                    begin(.save)
                } label: {
                    Text(stored ? LocalizedStringKey("Validate and replace") : "Validate and save")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .foregroundStyle(BingeeStyle.canvas)
                if stored {
                    Button("Revalidate saved token") { begin(.check) }
                        .frame(minHeight: 44)
                }
            }
            if let completed, operation == nil {
                Button(action: completed) {
                    Text(L10n.onboardingContinueOffline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("onboarding.continue_offline")
            }
            if stored {
                Button("Remove token", role: .destructive) { confirming = true }
                    .frame(minHeight: 44)
                    .confirmationDialog("Remove the saved token?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Remove token", role: .destructive) { begin(.remove) }
                    } message: { Text("Your local library and history will stay on this device.") }
            }
        }
        .buttonStyle(.borderless)
        .onAppear { readStatus() }
        .onDisappear { operation = nil; input = "" }
        .task(id: operation) { [request = operation] in
            guard let request, operation == request, !Task.isCancelled else { return }
            defer { if operation == request { operation = nil } }
            do {
                switch request.action {
                case .save: try await repository.saveValidatedToken(input)
                case .check: try await repository.revalidate()
                case .remove: try repository.clearToken()
                }
                guard operation == request, !Task.isCancelled else { return }
                input = ""
                stored = request.action != .remove
                verified = stored
                if stored { completed?() }
            } catch is CancellationError {
                if operation == request { readStatus() }
            } catch {
                guard operation == request, !Task.isCancelled else { return }
                readStatus()
                self.error = Self.message(error)
                announceError = true
            }
        }
    }

    private func readStatus() {
        do { stored = try repository.readToken() != nil }
        catch { self.error = Self.message(error) }
    }

    private func begin(_ action: Action) {
        editing = false
        error = nil
        verified = false
        operation = Operation(action: action)
    }

    static func message(_ error: Error) -> LocalizedStringKey {
        switch error as? BingeeError {
        case .invalidTokenFormat: "Check the token format. Paste all three parts, including the dots."
        case .unauthorizedToken: "TMDB rejected this token."
        case .networkUnavailable: "Unable to connect. Check your connection and try again."
        case .rateLimited: "Too many requests. Try again later."
        case .remoteServiceFailure: "TMDB is temporarily unavailable."
        case .invalidRemoteResponse: "TMDB sent an invalid response."
        case .missingData: "TMDB couldn’t find the authentication service."
        case .keychainFailure: "Unable to access Keychain."
        default: "Unable to verify the token. Try again later."
        }
    }
}
