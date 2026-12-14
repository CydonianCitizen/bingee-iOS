import SwiftUI

struct SettingsView: View {
    private enum TokenStatus: Sendable {
        case loading
        case configured
        case notConfigured
        case error(String)
    }

    let credentialRepository: any CredentialRepository
    @State private var tokenStatus: TokenStatus = .loading

    var body: some View {
        Form {
            Section("TMDB") {
                switch tokenStatus {
                case .loading:
                    ProgressView()
                case .configured:
                    Label(L10n.settingsTMDBConfigured, systemImage: "checkmark.shield")
                        .foregroundStyle(.green)
                case .notConfigured:
                    Label(L10n.settingsTMDBNotConfigured, systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                case .error(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle(L10n.settingsTitle)
        .task {
            let repository = credentialRepository
            let status: TokenStatus = await Task.detached(priority: .userInitiated) {
                do {
                    return try repository.readToken() != nil ? .configured : .notConfigured
                } catch {
                    return .error(String(describing: error))
                }
            }.value
            tokenStatus = status
        }
    }
}
