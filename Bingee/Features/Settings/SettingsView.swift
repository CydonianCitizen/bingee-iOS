import SwiftUI

// MARK: - M3.09 Native Settings Index

struct SettingsView: View {
    let updates: AppUpdateChecker
    @Environment(\.palette) private var palette
    @Environment(\.locale) private var locale

    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section("Preferences") {
                NavigationLink(value: ShellNavigation.Route.settingsAppearance) {
                    settingsRow("Appearance & Language", systemImage: "paintbrush")
                }
                .accessibilityIdentifier("settings.row.appearance")

                NavigationLink(value: ShellNavigation.Route.settingsNotifications) {
                    settingsRow("Notifications", systemImage: "bell")
                }
                .accessibilityIdentifier("settings.row.notifications")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Data & Portability") {
                NavigationLink(value: ShellNavigation.Route.settingsBackupRestore) {
                    settingsRow("Backup & Restore", systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
                }
                .accessibilityIdentifier("settings.row.backup")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("Privacy & TMDB") {
                NavigationLink(value: ShellNavigation.Route.settingsPrivacyCredentials) {
                    settingsRow("Privacy & Credentials", systemImage: "lock.shield")
                }
                .accessibilityIdentifier("settings.row.privacy_credentials")
            }
            .listRowBackground(palette.navy ? palette.surface : nil)

            Section("About") {
                NavigationLink(value: ShellNavigation.Route.settingsAbout) {
                    HStack {
                        settingsRow("About bingee", systemImage: "info.circle")
                        Spacer()
                        Text(verbatim: appVersionLabel)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.row.about")

                AppUpdateRows(updates: updates)
            }
            .listRowBackground(palette.navy ? palette.surface : nil)
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("settings.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func settingsRow(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .foregroundStyle(.primary)
    }
}

/// Contacts GitHub only when tapped. iOS cannot install the new version from here, so its release page opens instead.
private struct AppUpdateRows: View {
    let updates: AppUpdateChecker
    @State private var request: UUID?
    @State private var result: Result<AppUpdateChecker.Outcome, BingeeError>?
    @AccessibilityFocusState private var announceResult: Bool

    var body: some View {
        Button { request = UUID() } label: {
            HStack {
                Label("Check for updates", systemImage: "arrow.down.circle")
                    .foregroundStyle(.primary)
                Spacer()
                if request != nil { ProgressView() }
            }
        }
        .disabled(request != nil)
        .accessibilityIdentifier("settings.row.updates")
        .task(id: request) {
            guard request != nil else { return }
            do {
                result = .success(try await updates.check())
            } catch let error as BingeeError {
                result = .failure(error)
            } catch {
                // Cancelled because the row left the screen: the check starts again when it returns.
                return
            }
            request = nil
            announceResult = true
        }

        if let result {
            let message = message(for: result)
            Label(message.text, systemImage: message.symbol)
                .foregroundStyle(.primary)
                // One element with the message only, without the name of the symbol.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(message.text)
                .accessibilityFocused($announceResult)
                .accessibilityIdentifier("settings.updates.result")
            if case .success(.available) = result {
                Link(destination: AppUpdateChecker.releasePage) {
                    Label("View on GitHub", systemImage: "arrow.up.right.square")
                }
                .accessibilityIdentifier("settings.updates.open")
            }
        }
    }

    private func message(
        for result: Result<AppUpdateChecker.Outcome, BingeeError>
    ) -> (text: LocalizedStringKey, symbol: String) {
        switch result {
        case .success(.current):
            ("bingee is up to date.", "checkmark.circle")
        case .success(.available(let version)):
            ("Version \(version.description) is available.", "sparkles")
        case .success(.nothingPublished):
            ("No version has been published on GitHub yet.", "info.circle")
        case .failure(.networkUnavailable):
            ("Couldn’t reach GitHub. Check your connection and try again.", "exclamationmark.triangle")
        case .failure(.rateLimited):
            ("GitHub is limiting requests. Try again later.", "exclamationmark.triangle")
        case .failure:
            ("GitHub sent an answer that bingee can’t read. Try again later.", "exclamationmark.triangle")
        }
    }
}

// MARK: - Appearance & Language Settings

@MainActor
final class PreferenceWrites {
    typealias State = FencedValue<PortablePreferences>
    private(set) var tail: Task<State?, Never>?

    func enqueue(
        _ displayed: State,
        error: Binding<LocalizedStringKey?>,
        work: @escaping @MainActor (WriteFence) async throws -> PortablePreferences
    ) {
        let previous = tail
        tail = Task {
            var base = displayed
            // Only our own successful writes can advance a pending edit's revision.
            if let committed = await previous?.value, committed.generation == displayed.generation,
               displayed.precedes(committed) {
                base = committed
            }
            do {
                let updated = try await work(base.fence)
                error.wrappedValue = nil
                return State(value: updated, generation: base.generation,
                             revision: base.revision + (updated == base.value ? 0 : 1))
            } catch let failure {
                error.wrappedValue = PersonalTrackingErrorPresentation.message(for: failure)
                return nil
            }
        }
    }

    func binding<Value>(
        _ displayed: State,
        error: Binding<LocalizedStringKey?>,
        get: @escaping (PortablePreferences) -> Value,
        write: @escaping @MainActor (Value, WriteFence) async throws -> PortablePreferences
    ) -> Binding<Value> {
        Binding(
            get: { get(displayed.value) },
            set: { value in
                self.enqueue(displayed, error: error) { fence in
                    try await write(value, fence)
                }
            }
        )
    }
}

struct AppearanceSettingsView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    @Bindable var settingsStore: AppSettingsStore

    @Environment(\.locale) private var locale
    @State private var displayed: PreferenceWrites.State?
    @State private var writes = PreferenceWrites()
    @State private var errorMessage: LocalizedStringKey?

    var body: some View {
        Form {
            if let displayed {
                Section {
                    Picker("Theme", selection: themeBinding(displayed)) {
                        Text("System").tag(Appearance.systemDefault)
                        Text("Light").tag(Appearance.light)
                        Text("Midnight").tag(Appearance.midnight)
                        Text("Dark").tag(Appearance.navy)
                    }
                    .accessibilityIdentifier("settings.appearance.theme")

                    Picker("Language", selection: languageBinding(displayed)) {
                        Text("English").tag(PortablePreferences.Language.english)
                        Text("Italiano").tag(PortablePreferences.Language.italian)
                    }
                    .accessibilityIdentifier("settings.appearance.language")

                    Picker("Date format", selection: $settingsStore.dateFormat) {
                        ForEach(AppDateFormat.allCases, id: \.self) { format in
                            Text(verbatim: format.pattern).tag(format)
                        }
                    }
                    .accessibilityIdentifier("settings.appearance.date_format")

                    Toggle("Hide episode spoilers", isOn: spoilerBinding(displayed))
                        .tint(BingeeStyle.accent)
                        .accessibilityIdentifier("settings.appearance.spoilers")
                } header: {
                    Text("Local preferences")
                } footer: {
                    Text("Midnight and Dark both back up as Dark. The navy palette stays on this device.")
                    Text("Theme, language, spoiler protection and collection layouts stay on this device when you restore a backup.")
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
                    displayModePicker("Watched Movies", preference: .watchedMovies, displayed: displayed)
                    displayModePicker("Watched TV Series", preference: .watchedTvSeries, displayed: displayed)
                    displayModePicker("Watch Later Movies", preference: .watchLaterMovies, displayed: displayed)
                    displayModePicker("Watch Later TV Series", preference: .watchLaterTvSeries, displayed: displayed)
                    displayModePicker("Favorite Movies", preference: .favoritesMovies, displayed: displayed)
                    displayModePicker("Favorite TV Series", preference: .favoritesTvSeries, displayed: displayed)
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
                for try await value in store.observePreferenceEdits() {
                    guard !Task.isCancelled else { return }
                    displayed = value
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

    private func themeBinding(_ displayed: PreferenceWrites.State) -> Binding<Appearance> {
        Binding {
            switch displayed.value.theme {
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
            writes.enqueue(displayed, error: $errorMessage) { fence in
                let result = try await store.setTheme(theme, expecting: fence)
                if theme == .dark { settingsStore.navy = choice == .navy }
                return result
            }
        }
    }

    private func languageBinding(_ displayed: PreferenceWrites.State) -> Binding<PortablePreferences.Language> {
        writes.binding(displayed, error: $errorMessage, get: \.language) {
            try await store.setLanguage($0, expecting: $1)
        }
    }

    private func spoilerBinding(_ displayed: PreferenceWrites.State) -> Binding<Bool> {
        writes.binding(displayed, error: $errorMessage, get: \.hideEpisodeSpoilers) {
            try await store.setHideEpisodeSpoilers($0, expecting: $1)
        }
    }

    private func displayModePicker(
        _ title: LocalizedStringKey,
        preference: PortablePreferences.CollectionDisplayPreference,
        displayed: PreferenceWrites.State
    ) -> some View {
        Picker(
            title,
            selection: writes.binding(displayed, error: $errorMessage, get: { $0.displayModes[preference] }) { newMode, fence in
                try await store.updatePortablePreferences(expecting: fence) {
                    $0.updating(displayModes: $0.displayModes.updating(preference, to: newMode))
                }
            }
        ) {
            Text("List").tag(PortablePreferences.DisplayMode.list)
            Text("Grid").tag(PortablePreferences.DisplayMode.grid)
        }
        .accessibilityIdentifier("settings.appearance.display.\(preference.rawValue)")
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
    @State private var displayed: PreferenceWrites.State?
    @State private var writes = PreferenceWrites()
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

            if let displayed {
                Section {
                    Toggle("Movie releases", isOn: writes.binding(displayed, error: $errorMessage, get: \.notifyMovieReleases) {
                        try await store.setNotificationPreferences(movieReleases: $0, expecting: $1)
                    })
                    .tint(BingeeStyle.accent)
                    .accessibilityIdentifier("settings.notifications.movies")

                    Toggle("Season premieres", isOn: writes.binding(displayed, error: $errorMessage, get: \.notifySeasonPremieres) {
                        try await store.setNotificationPreferences(seasonPremieres: $0, expecting: $1)
                    })
                    .tint(BingeeStyle.accent)
                    .accessibilityIdentifier("settings.notifications.seasons")

                    Toggle("Episode airings", isOn: writes.binding(displayed, error: $errorMessage, get: \.notifyEpisodeAirings) {
                        try await store.setNotificationPreferences(episodeAirings: $0, expecting: $1)
                    })
                    .tint(BingeeStyle.accent)
                    .accessibilityIdentifier("settings.notifications.episodes")

                    Picker("Lead time", selection: writes.binding(displayed, error: $errorMessage, get: \.notificationLeadDays) {
                        try await store.setNotificationPreferences(leadDays: $0, expecting: $1)
                    }) {
                        Text("Same day (0 days)").tag(PortablePreferences.NotificationLeadDays.sameDay)
                        Text("1 day before").tag(PortablePreferences.NotificationLeadDays.one)
                        Text("3 days before").tag(PortablePreferences.NotificationLeadDays.three)
                        Text("7 days before").tag(PortablePreferences.NotificationLeadDays.seven)
                    }
                    .accessibilityIdentifier("settings.notifications.lead_days")
                } header: {
                    Text("Portable categories & lead time")
                } footer: {
                    Text("Categories and reminder times stay on this device.")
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
                for try await value in store.observePreferenceEdits() {
                    guard !Task.isCancelled else { return }
                    displayed = value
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

}

// MARK: - Privacy & TMDB Credentials

struct PrivacyAndCredentialsView: View {
    @Environment(\.palette) private var palette
    let credentialRepository: any CredentialRepository
    @Environment(\.locale) private var locale

    var body: some View {
        CredentialEditor(repository: credentialRepository)
            .scrollContentBackground(palette.navy ? .hidden : .automatic)
            .background(palette.navy ? palette.canvas : Color.clear)
            .navigationTitle(L10n.string("Privacy & Credentials", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LocalPrivacySection: View {
    var body: some View {
        Section("Local Storage & Privacy") {
            privacyRow(
                title: "Offline-first local storage",
                detail: "The local database is excluded from device backups. Turn on automatic backup, or save a Bingee Backup v1 file in Files before deleting the app or changing devices.",
                systemImage: "internaldrive"
            )
            privacyRow(
                title: "No accounts or tracking",
                detail: "bingee has no account system, proprietary cloud sync, analytics, or advertising SDKs.",
                systemImage: "hand.raised"
            )
            privacyRow(
                title: "Keychain isolation",
                detail: "Your TMDB API Read Access Token is stored exclusively in the iOS Keychain on this device and is never included in portable backups.",
                systemImage: "key.fill"
            )
            privacyRow(
                title: "Network usage",
                detail: "Your collection works offline. Token validation, online search and metadata updates connect to TMDB. Checking for app updates connects to GitHub, only when you ask.",
                systemImage: "network"
            )
        }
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
    /// Approved official links. There is no approved privacy URL, website or App Store listing (D-05 pending),
    /// so none is listed. The update check has its own fixed page in `AppUpdateChecker` (D-12).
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

/// Onboarding embeds the editor in its own scroll view; Privacy & Credentials shows it as a native `Form`.
struct CredentialEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let repository: any CredentialRepository
    var completed: (() -> Void)?
    @State private var input = ""
    @State private var stored = false
    @State private var verified = false
    @State private var error: LocalizedStringKey?
    @State private var confirming = false
    @State private var operation: Operation?
    @State private var lastAction = Action.check
    @FocusState private var editing: Bool
    @AccessibilityFocusState private var announceError: Bool

    private enum Action { case check, save, remove }
    private struct Operation: Equatable {
        let action: Action
        let id = UUID()
    }

    private static let tokenPage = URL(string: "https://www.themoviedb.org/settings/api")!

    var body: some View {
        Group {
            if let completed {
                onboardingEditor(completed)
            } else {
                settingsForm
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

    // MARK: Onboarding

    private func onboardingEditor(_ completed: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: BingeeStyle.gap) {
            onboardingTokenPanel
            Spacer(minLength: 8)
            if operation != nil {
                ProgressView("Contacting Keychain or TMDB…")
                Button("Cancel", role: .cancel, action: cancel)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            } else {
                saveButton
                    .tint(BingeeStyle.movieAccent)
                    .foregroundStyle(Color.black)
                Button(action: completed) {
                    Text(L10n.onboardingContinueOffline)
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .controlSize(.large)
                .accessibilityIdentifier("onboarding.continue_offline")
                if stored {
                    Group {
                        Button("Revalidate saved token") { begin(.check) }
                        removeButton
                    }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }

    private var onboardingTokenPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { connectionTitle; Spacer(); tokenLink }
                VStack(alignment: .leading) { connectionTitle; tokenLink }
            }
            .padding(.horizontal, 16)
            tokenField
                .padding(.leading, 18)
                .padding(.trailing, 10)
                .frame(minHeight: 56)
                .bingeeCardSurface(cornerRadius: 28)
            Group {
                if let error {
                    StatusMessage(error: error)
                        .font(.subheadline)
                        .accessibilityFocused($announceError)
                }
                Text("Use the API Read Access Token from your TMDB API settings. The legacy API key won’t work.")
                if stored {
                    Label { Text(L10n.settingsTMDBConfigured) } icon: { statusIcon }
                } else {
                    Text("A token is optional. You can use your collection offline.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var connectionTitle: some View {
        Text("TMDB Connection").font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    private var tokenLink: some View {
        Link(destination: Self.tokenPage) {
            HStack(spacing: 4) {
                Text("Get a TMDB token").multilineTextAlignment(.leading)
                Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
    }

    // MARK: Privacy & Credentials

    private var settingsForm: some View {
        Form {
            Section("TMDB Credentials") {
                statusRow
                if let error, lastAction != .save { errorRow(error) }
                if operation != nil, lastAction != .save {
                    progressRow
                } else if stored {
                    Button { begin(.check) } label: {
                        Label("Revalidate saved token", systemImage: "arrow.clockwise")
                    }
                    .disabled(operation != nil)
                }
            }
            .listRowBackground(rowBackground)

            Section {
                tokenField
                if let error, lastAction == .save { errorRow(error) }
                if operation != nil, lastAction == .save { progressRow }
                Link(destination: Self.tokenPage) {
                    Label("Get a TMDB token", systemImage: "arrow.up.right.square")
                }
            } footer: {
                Text("Use the API Read Access Token from your TMDB API settings. The legacy API key won’t work.")
            }
            .listRowBackground(rowBackground)

            // A connected account only needs the prominent action once there is a token to replace it with.
            if operation == nil, !stored || !input.isEmpty {
                Section {
                    saveButton
                        .tint(BingeeStyle.accent)
                        .foregroundStyle(BingeeStyle.accentForeground)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if stored {
                Section { removeButton.disabled(operation != nil) }
                    .listRowBackground(rowBackground)
            }

            LocalPrivacySection()
                .listRowBackground(rowBackground)
        }
    }

    private var rowBackground: Color? { palette.navy ? palette.surface : nil }

    private var statusRow: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(stored ? L10n.settingsTMDBConfigured : L10n.settingsTMDBNotConfigured)
                if verified {
                    Text("Token verified").font(.footnote).foregroundStyle(.secondary)
                } else if !stored {
                    Text("A token is optional. You can use your collection offline.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            statusIcon
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("token.status")
    }

    private var statusIcon: some View {
        Image(systemName: stored ? "checkmark.shield.fill" : "wifi.slash")
            .foregroundStyle(stored ? Color.green : Color.secondary)
    }

    private var progressRow: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("Contacting Keychain or TMDB…")
            Spacer(minLength: 8)
            Button("Cancel", role: .cancel, action: cancel).buttonStyle(.borderless)
        }
    }

    private func errorRow(_ error: LocalizedStringKey) -> some View {
        StatusMessage(error: error).accessibilityFocused($announceError)
    }

    // MARK: Shared controls

    private var tokenField: some View {
        HStack(spacing: 12) {
            Image(systemName: "key.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                .frame(minWidth: 24)
            SecureField("TMDB API Read Access Token", text: $input, prompt: Text("API Read Access Token"))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive()
                .focused($editing).submitLabel(.done).onSubmit { editing = false }
                .frame(minHeight: 44)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                .accessibilityIdentifier("token.field")
                .onChange(of: input) { if !input.isEmpty { error = nil; verified = false } }
            if input.isEmpty {
                if dynamicTypeSize.isAccessibilitySize {
                    pasteButton.labelStyle(.iconOnly)
                } else {
                    pasteButton.labelStyle(.titleOnly)
                }
            } else {
                Button("Clear", systemImage: "xmark.circle.fill") { input = ""; error = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .secondaryActionTarget()
                    .accessibilityIdentifier("token.clear")
            }
        }
        .disabled(operation != nil)
    }

    /// The system paste control reads the clipboard without a permission alert.
    private var pasteButton: some View {
        PasteButton(payloadType: String.self) { input = $0.first ?? "" }
            .buttonBorderShape(.capsule)
    }

    private var saveButton: some View {
        Button {
            begin(.save)
        } label: {
            Text(stored ? LocalizedStringKey("Validate and replace") : "Validate and save")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
        }
        .bingeeProminentButtonStyle()
        .controlSize(.large)
    }

    private var removeButton: some View {
        Button("Remove token", role: .destructive) { confirming = true }
            .confirmationDialog("Remove the saved token?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Remove token", role: .destructive) { begin(.remove) }
            } message: { Text("Your local collection and history will stay on this device.") }
    }

    private func cancel() {
        operation = nil
        readStatus()
    }

    private func readStatus() {
        do { stored = try repository.readToken() != nil }
        catch { self.error = Self.message(error) }
    }

    private func begin(_ action: Action) {
        editing = false
        error = nil
        verified = false
        lastAction = action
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
