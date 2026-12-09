import SwiftUI

struct SettingsView: View {
    let credentialRepository: any CredentialRepository

    var body: some View {
        Form {
            Section("TMDB") {
                if credentialRepository.hasStoredToken() {
                    Label(L10n.settingsTMDBConfigured, systemImage: "checkmark.shield")
                        .foregroundStyle(.green)
                } else {
                    Label(L10n.settingsTMDBNotConfigured, systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(L10n.settingsTitle)
    }
}
