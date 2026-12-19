import SwiftUI

// MARK: - M3.09 Native Settings Index

struct SettingsView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    let settingsStore: AppSettingsStore
    let credentialRepository: any CredentialRepository

    @Environment(\.locale) private var locale
    @State private var preferences: PortablePreferences?
    @State private var isTokenConfigured = false

    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section("Preferences") {
                NavigationLink(value: ShellNavigation.Route.settingsAppearance) {
                    settingsRow(
                        title: "Appearance & Language",
                        subtitle: appearanceSubtitle,
                        systemImage: "paintbrush"
                    )
                }
                .accessibilityIdentifier("settings.row.appearance")

                NavigationLink(value: ShellNavigation.Route.settingsNotifications) {
                    settingsRow(
                        title: "Notifications",
                        subtitle: settingsStore.localNotificationsEnabled
                            ? "Enabled in bingee"
                            : "Disabled in bingee",
                        systemImage: "bell"
                    )
                }
                .accessibilityIdentifier("settings.row.notifications")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Data & Portability") {
                NavigationLink(value: ShellNavigation.Route.settingsBackupRestore) {
                    settingsRow(
                        title: "Backup & Restore",
                        subtitle: "Export canonical v3 JSON or restore from Files",
                        systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard"
                    )
                }
                .accessibilityIdentifier("settings.row.backup")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Privacy & TMDB") {
                NavigationLink(value: ShellNavigation.Route.settingsPrivacyCredentials) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Privacy & Credentials", systemImage: "lock.shield")
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(isTokenConfigured ? L10n.settingsTMDBConfigured : L10n.settingsTMDBNotConfigured)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("settings.row.privacy_credentials")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("About") {
                NavigationLink(value: ShellNavigation.Route.settingsAbout) {
                    HStack {
                        Label("About bingee", systemImage: "info.circle")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(verbatim: appVersionLabel)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.row.about")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("settings.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshTokenStatus()
        }
        .task {
            do {
                for try await value in store.observePortablePreferences() {
                    guard !Task.isCancelled else { return }
                    preferences = value
                }
            } catch {
                // Keep UI responsive with defaults if observation fails.
            }
        }
    }

    private var appearanceSubtitle: LocalizedStringKey {
        guard let preferences else { return "Theme, language, spoilers and layouts" }
        switch (preferences.theme, preferences.language) {
        case (.systemDefault, .english): return "System · English"
        case (.systemDefault, .italian): return "System · Italiano"
        case (.light, .english): return "Light · English"
        case (.light, .italian): return "Light · Italiano"
        case (.dark, .english): return settingsStore.navy ? "Dark · English" : "Midnight · English"
        case (.dark, .italian): return settingsStore.navy ? "Dark · Italiano" : "Midnight · Italiano"
        }
    }

    private func settingsRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        systemImage: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.body)
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func refreshTokenStatus() {
        isTokenConfigured = (try? credentialRepository.readToken()) != nil
    }
}

// MARK: - Appearance & Language Settings

struct AppearanceSettingsView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    @Bindable var settingsStore: AppSettingsStore

    @Environment(\.locale) private var locale
    @State private var preferences: PortablePreferences?
    @State private var isMutating = false
    @State private var errorMessage: LocalizedStringKey?

    var body: some View {
        Form {
            if let preferences {
                Section {
                    Picker("Theme", selection: themeBinding(preferences)) {
                        Text("System").tag(Appearance.systemDefault)
                        Text("Light").tag(Appearance.light)
                        Text("Midnight").tag(Appearance.midnight)
                        Text("Dark").tag(Appearance.navy)
                    }
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.appearance.theme")

                    Picker("Language", selection: languageBinding(preferences)) {
                        Text("English").tag(PortablePreferences.Language.english)
                        Text("Italiano").tag(PortablePreferences.Language.italian)
                    }
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.appearance.language")

                    Toggle("Hide episode spoilers", isOn: spoilerBinding(preferences))
                        .tint(BingeeStyle.accent)
                        .disabled(isMutating)
                        .accessibilityIdentifier("settings.appearance.spoilers")
                } header: {
                    Text("Portable preferences")
                } footer: {
                    Text("Midnight and Dark both back up as Dark. The navy palette stays on this device.")
                    Text("Theme, language, spoiler protection, and the six collection layout modes are saved in SQLite and included in portable backups.")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                Section {
                    TextSizeSlider(settings: settingsStore)
                } header: {
                    Text("Accessibility (this device)")
                } footer: {
                    Text("Follows iOS Dynamic Type by default. Text size stays on this device and is never exported in portable backups.")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                Section {
                    displayModePicker("Watched Movies", preference: .watchedMovies, modes: preferences.displayModes)
                    displayModePicker("Watched TV Series", preference: .watchedTvSeries, modes: preferences.displayModes)
                    displayModePicker("Watch Later Movies", preference: .watchLaterMovies, modes: preferences.displayModes)
                    displayModePicker("Watch Later TV Series", preference: .watchLaterTvSeries, modes: preferences.displayModes)
                    displayModePicker("Favorite Movies", preference: .favoritesMovies, modes: preferences.displayModes)
                    displayModePicker("Favorite TV Series", preference: .favoritesTvSeries, modes: preferences.displayModes)
                } header: {
                    Text("Collection layouts")
                } footer: {
                    Text("Each of these six list/grid settings is stored independently and preserved across portable backup restore.")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            } else {
                Section {
                    StatusMessage(error: nil)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }

            if let errorMessage {
                Section {
                    StatusMessage(error: errorMessage)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("Appearance & Language", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                for try await value in store.observePortablePreferences() {
                    guard !Task.isCancelled else { return }
                    preferences = value
                }
            } catch {
                if !Task.isCancelled {
                    errorMessage = "Unable to load preferences."
                }
            }
        }
    }

    private enum Appearance {
        case systemDefault, light, midnight, navy
    }

    private func themeBinding(_ current: PortablePreferences) -> Binding<Appearance> {
        Binding {
            switch current.theme {
            case .systemDefault: .systemDefault
            case .light: .light
            case .dark: settingsStore.navy ? .navy : .midnight
            }
        } set: { choice in
            let theme: PortablePreferences.Theme = switch choice {
            case .systemDefault: .systemDefault
            case .light: .light
            case .midnight, .navy: .dark
            }
            mutate {
                if theme != current.theme { _ = try await store.setTheme(theme) }
                if theme == .dark { settingsStore.navy = choice == .navy }
            }
        }
    }

    private func languageBinding(_ current: PortablePreferences) -> Binding<PortablePreferences.Language> {
        Binding(
            get: { current.language },
            set: { newValue in
                guard newValue != current.language else { return }
                mutate { _ = try await store.setLanguage(newValue) }
            }
        )
    }

    private func spoilerBinding(_ current: PortablePreferences) -> Binding<Bool> {
        Binding(
            get: { current.hideEpisodeSpoilers },
            set: { newValue in
                guard newValue != current.hideEpisodeSpoilers else { return }
                mutate { _ = try await store.setHideEpisodeSpoilers(newValue) }
            }
        )
    }

    private func displayModePicker(
        _ title: LocalizedStringKey,
        preference: PortablePreferences.CollectionDisplayPreference,
        modes: PortablePreferences.DisplayModes
    ) -> some View {
        Picker(
            title,
            selection: Binding<PortablePreferences.DisplayMode>(
                get: { modes[preference] },
                set: { newMode in
                    guard newMode != modes[preference] else { return }
                    mutate { _ = try await store.setCollectionDisplayMode(newMode, for: preference) }
                }
            )
        ) {
            Text("List").tag(PortablePreferences.DisplayMode.list)
            Text("Grid").tag(PortablePreferences.DisplayMode.grid)
        }
        .disabled(isMutating)
        .accessibilityIdentifier("settings.appearance.display.\(preference.rawValue)")
    }

    private func mutate(_ work: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            isMutating = true
            defer { isMutating = false }
            do {
                try await work()
            } catch {
                if !Task.isCancelled {
                    errorMessage = PersonalTrackingErrorPresentation.message(for: error)
                }
            }
        }
    }
}

private struct TextSizeSlider: View {
    let settings: AppSettingsStore
    @State private var draft: AppTextSizePreference?
    @State private var dragging = false
    private let steps: [AppTextSizePreference] = [.compact, .system, .standard, .large, .extraLarge, .accessibility]

    private var size: AppTextSizePreference { draft ?? settings.textSizePreference }

    private var position: Binding<Double> {
        Binding {
            Double(steps.firstIndex(of: size) ?? 1)
        } set: { value in
            let next = steps[Int(value.rounded())]
            if dragging { draft = next }
            else if next != settings.textSizePreference { settings.textSizePreference = next }
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("Text size")
            Text(size.localizedTitle)
                .dynamicTypeSize(size.dynamicTypeSizeOverride ?? systemSize)
                .fixedSize(horizontal: false, vertical: true)
            Slider(value: position, in: 0...Double(steps.count - 1), step: 1) {
                Text("Text size")
            } minimumValueLabel: {
                Text(verbatim: "A").font(.caption).accessibilityHidden(true)
            } maximumValueLabel: {
                Text(verbatim: "A").font(.title).accessibilityHidden(true)
            } onEditingChanged: { editing in
                dragging = editing
                if !editing {
                    if let draft, draft != settings.textSizePreference { settings.textSizePreference = draft }
                    draft = nil
                }
            }
            .accessibilityValue(Text(size.localizedTitle))
            .accessibilityIdentifier("settings.appearance.text_size")
        }
    }

    @Environment(\.systemTextSize) private var systemSize
}

// MARK: - Notification Preferences (Configuration Only · Delivery in M6)

struct NotificationSettingsView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    @Bindable var settingsStore: AppSettingsStore
    let notifications: ReleaseNotificationCoordinator

    @Environment(\.openURL) private var openURL

    @Environment(\.locale) private var locale
    @State private var preferences: PortablePreferences?
    @State private var isMutating = false
    @State private var errorMessage: LocalizedStringKey?

    var body: some View {
        Form {
            Section {
                Toggle("Enable release notifications on this device", isOn: $settingsStore.localNotificationsEnabled)
                    .tint(BingeeStyle.accent)
                    .accessibilityIdentifier("settings.notifications.local_enable")
            } header: {
                Text("This device")
            } footer: {
                Text("This switch stays on this device. Release notifications also need iOS permission. Focus and Scheduled Summary can affect when you see them.")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("iOS authorization") {
                Label(authorizationMessage, systemImage: "bell")
                    .accessibilityIdentifier("settings.notifications.authorization")
                if notifications.permission?.authorization == .undetermined {
                    Button("Allow notifications") {
                        Task { await notifications.requestAuthorization() }
                    }
                    .accessibilityIdentifier("settings.notifications.allow")
                    .disabled(!settingsStore.localNotificationsEnabled || notifications.isRequesting)
                    Button("Try quiet notifications") {
                        Task { await notifications.requestAuthorization(provisional: true) }
                    }
                    .accessibilityIdentifier("settings.notifications.provisional")
                    .disabled(!settingsStore.localNotificationsEnabled || notifications.isRequesting)
                } else if notifications.permission?.authorization == .denied,
                          let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Button("Open iOS Notification Settings") { openURL(url) }
                        .accessibilityIdentifier("settings.notifications.open_settings")
                }
                if notifications.schedulingFailed {
                    Label("Release notifications could not be updated. bingee will retry when you return to the app.",
                          systemImage: "exclamationmark.triangle")
                }
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            if let preferences {
                Section {
                    Toggle("Movie releases", isOn: Binding(
                        get: { preferences.notifyMovieReleases },
                        set: { value in
                            mutate { _ = try await store.setNotificationPreferences(movieReleases: value) }
                        }
                    ))
                    .tint(BingeeStyle.accent)
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.notifications.movies")

                    Toggle("Season premieres", isOn: Binding(
                        get: { preferences.notifySeasonPremieres },
                        set: { value in
                            mutate { _ = try await store.setNotificationPreferences(seasonPremieres: value) }
                        }
                    ))
                    .tint(BingeeStyle.accent)
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.notifications.seasons")

                    Toggle("Episode airings", isOn: Binding(
                        get: { preferences.notifyEpisodeAirings },
                        set: { value in
                            mutate { _ = try await store.setNotificationPreferences(episodeAirings: value) }
                        }
                    ))
                    .tint(BingeeStyle.accent)
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.notifications.episodes")

                    Picker("Lead time", selection: Binding(
                        get: { preferences.notificationLeadDays },
                        set: { value in
                            mutate { _ = try await store.setNotificationPreferences(leadDays: value) }
                        }
                    )) {
                        Text("Same day (0 days)").tag(PortablePreferences.NotificationLeadDays.sameDay)
                        Text("1 day before").tag(PortablePreferences.NotificationLeadDays.one)
                        Text("3 days before").tag(PortablePreferences.NotificationLeadDays.three)
                        Text("7 days before").tag(PortablePreferences.NotificationLeadDays.seven)
                    }
                    .disabled(isMutating)
                    .accessibilityIdentifier("settings.notifications.lead_days")
                } header: {
                    Text("Portable categories & lead time")
                } footer: {
                    Text("Category and lead-time choices travel with portable backups.")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            } else {
                Section {
                    StatusMessage(error: nil)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }

            if let errorMessage {
                Section {
                    StatusMessage(error: errorMessage)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("Notifications", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                for try await value in store.observePortablePreferences() {
                    guard !Task.isCancelled else { return }
                    preferences = value
                }
            } catch {
                if !Task.isCancelled {
                    errorMessage = "Unable to load preferences."
                }
            }
        }
    }

    private var authorizationMessage: LocalizedStringKey {
        switch notifications.permission?.authorization {
        case .undetermined: "Choose whether iOS can send release alerts."
        case .denied: "iOS notifications are off for bingee."
        case .authorized: "iOS allows release notifications."
        case .provisional: "iOS allows quiet delivery to Notification Center."
        case .unavailable: "iOS notification authorization is unavailable."
        case nil: "Checking iOS notification authorization…"
        }
    }

    private func mutate(_ work: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            isMutating = true
            defer { isMutating = false }
            do {
                try await work()
            } catch {
                if !Task.isCancelled {
                    errorMessage = PersonalTrackingErrorPresentation.message(for: error)
                }
            }
        }
    }
}

// MARK: - Privacy & TMDB Credentials

struct PrivacyAndCredentialsView: View {
    @Environment(\.palette) private var palette
    let credentialRepository: any CredentialRepository
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            Section("TMDB Credentials") {
                CredentialEditor(repository: credentialRepository)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Local Storage & Privacy") {
                privacyRow(
                    title: "Offline-first local storage",
                    detail: "Your collection, watch progress, personal ratings, favorites, and portable preferences are stored locally on this device in an app-private SQLite database.",
                    systemImage: "internaldrive"
                )
                privacyRow(
                    title: "No accounts or tracking",
                    detail: "bingee has no account system, proprietary cloud sync, analytics, or advertising SDKs.",
                    systemImage: "hand.raised.shield"
                )
                privacyRow(
                    title: "Keychain isolation",
                    detail: "Your TMDB API Read Access Token is stored exclusively in the iOS Keychain on this device and is never included in portable backups.",
                    systemImage: "key.fill"
                )
                privacyRow(
                    title: "Network usage",
                    detail: "Your collection works offline. Token validation, online search and metadata updates connect to TMDB.",
                    systemImage: "network"
                )
            }
            .listRowBackground(palette.navy ? palette.surface : nil)
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("Privacy & Credentials", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func privacyRow(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        systemImage: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(BingeeStyle.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - About & Attribution

/// Facts shown by About. Version and build come from the bundle only; links are the approved set.
enum AboutInfo {
    /// Approved official links. There is no approved privacy URL, website, App Store listing or
    /// update channel (D-05 pending), so none is listed.
    static let officialLinks: [(title: String, url: URL)] = [
        ("TMDB website", URL(string: "https://www.themoviedb.org")!),
        ("TMDB API terms of use", URL(string: "https://www.themoviedb.org/documentation/api/terms-of-use")!),
        ("bingee on GitHub", URL(string: "https://github.com/CydonianCitizen/bingee-ios")!),
    ]

    static func value(_ key: String, bundle: Bundle = .main) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }
}

struct AboutSettingsView: View {
    @Environment(\.palette) private var palette
    @Environment(\.locale) private var locale
    private var versionText: String { AboutInfo.value("CFBundleShortVersionString") ?? L10n.string("Unavailable", locale: locale) }
    private var buildText: String { AboutInfo.value("CFBundleVersion") ?? L10n.string("Unavailable", locale: locale) }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image("BingeeLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 80, height: 80)
                        .accessibilityHidden(true)

                    Text(L10n.appName)
                        .font(.title2.bold())

                    Text("Offline-first personal movie and TV series tracker")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)

                LabeledContent("Version", value: versionText)
                LabeledContent("Build", value: buildText)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("TMDB Attribution") {
                VStack(alignment: .leading, spacing: 6) {
                    Image("TMDBLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 120, maxHeight: 24)
                        .accessibilityHidden(true)
                    Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Metadata and approved artwork URLs follow TMDB API terms when online metadata features are enabled.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                }
                .padding(.vertical, 2)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Links") {
                ForEach(AboutInfo.officialLinks, id: \.url) { link in
                    Link(destination: link.url) {
                        Label(LocalizedStringKey(link.title), systemImage: "arrow.up.right.square")
                    }
                }
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Third-Party Notices") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "GRDB.swift 7.12.0")
                        .font(.subheadline.weight(.semibold))
                    Text("MIT License · Copyright © Gwendal Roué. Provides local SQLite persistence and reactive observation.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Reference materials & licensing status")
                        .font(.subheadline.weight(.semibold))
                    Text("Reference specifications and assets from the Android Bingee project are licensed under Apache 2.0.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Privacy") {
                Text("bingee does not collect analytics. Online catalog features send search terms and catalog identifiers to TMDB when configured.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("All personal tracking data stays locally on your device. Backups are exported and imported only when you explicitly choose a file in Files or the system share sheet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("About bingee", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared TMDB Credential Editor (Reused by Onboarding & Privacy/Credentials)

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
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            } else {
                Button {
                    begin(.save)
                } label: {
                    Text(stored ? LocalizedStringKey("Validate and replace") : "Validate and save")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .controlSize(.large)
                if stored {
                    Button("Revalidate saved token") { begin(.check) }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
            }
            if let completed, operation == nil {
                Button(action: completed) {
                    Text(L10n.onboardingContinueOffline)
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .controlSize(.large)
                .accessibilityIdentifier("onboarding.continue_offline")
            }
            if stored {
                Button("Remove token", role: .destructive) { confirming = true }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .confirmationDialog("Remove the saved token?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Remove token", role: .destructive) { begin(.remove) }
                    } message: { Text("Your local collection and history will stay on this device.") }
            }
        }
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
        case .missingCredentials: "Add a TMDB API Read Access Token first."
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
