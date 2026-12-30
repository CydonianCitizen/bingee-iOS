import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Native M3.10 Backup Export & Restore screen reusing `BackupExportService`,
/// `BackupRestoreService`, `BackupPreviewPresenter`, and `BackupFileAccessCoordinator`.
struct BackupRestoreView: View {
    @Environment(\.palette) private var palette
    let exportService: BackupExportService
    let restoreService: BackupRestoreService
    let trackingStore: PersonalTrackingStore
    let automaticBackup: AutomaticBackup
    enum PreviewPresentation {
        case local(onCommitted: (BackupRestoreCommitSummary, Bool) -> Void)
        case parent(onPrepared: (PreparedBackupImportPlan, PortablePreferences.Language) -> Void)
    }

    let previewPresentation: PreviewPresentation

    @Environment(\.locale) private var locale
    @Environment(\.dateFormat) private var dateFormat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentLanguage: PortablePreferences.Language = .english
    @State private var busyTask: Task<Void, Never>?
    @State private var activeProgressLabel: LocalizedStringKey?

    // Export presentation state
    @State private var exportDocument: BackupExportDocument?
    @State private var exportDefaultFilename = "bingee-backup.json"
    @State private var isShowingFileExporter = false
    @State private var shareFileURL: URL?
    @State private var shareStore = BackupTemporaryShareStore()

    // Import & Preview presentation state
    @State private var isShowingFileImporter = false
    @State private var committedResult: (BackupRestoreCommitSummary, Bool)?
    @State private var preparedPlan: PreparedBackupImportPlan?

    // Feedback state
    @State private var errorMessage: String?
    @State private var successMessage: LocalizedStringKey?

    private var isBusy: Bool {
        activeProgressLabel != nil
    }

    static func localPreviewBinding(
        plan: Binding<PreparedBackupImportPlan?>,
        isCommitted: @escaping () -> Bool,
        restoreService: BackupRestoreService
    ) -> Binding<PreparedBackupImportPlan?> {
        Binding(
            get: { plan.wrappedValue },
            set: { newValue in
                if newValue == nil, let current = plan.wrappedValue, !isCommitted() {
                    Task { _ = try? await restoreService.cancelImport(current) }
                }
                plan.wrappedValue = newValue
            }
        )
    }

    #if DEBUG
    private var uiTestBackupFileURL: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-bingee-ui-testing"),
              let index = args.firstIndex(of: "-bingee-m34-backup-file"),
              args.indices.contains(index + 1)
        else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }

    private var uiTestExportFileURL: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-bingee-ui-testing"),
              let index = args.firstIndex(of: "-bingee-m35-export-file"),
              args.indices.contains(index + 1)
        else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }
    #endif

    var body: some View {
        Form {
            exportSection
            restoreSection

            if let activeProgressLabel {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(activeProgressLabel)
                            .font(.subheadline)
                        Spacer()
                        Button("Cancel", role: .cancel) {
                            cancelActiveTask()
                        }
                        .accessibilityIdentifier("backup.operation.cancel")
                    }
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }

            if let errorMessage {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(verbatim: errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("backup.error_banner")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }

            if let successMessage {
                Section {
                    Label(successMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(BingeeStyle.accent)
                        .accessibilityIdentifier("backup.success_banner")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }

            // Last, so progress and results stay next to the buttons that start them.
            automaticSection
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("Backup & Restore", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isShowingFileExporter,
            item: exportDocument,
            contentTypes: [.json],
            defaultFilename: exportDefaultFilename
        ) { result in
            shareStore.cleanupAll()
            exportDocument = nil
            switch result {
            case .success:
                errorMessage = nil
                successMessage = "Backup saved to Files."
            case .failure(let error):
                if (error as NSError).code == NSUserCancelledError {
                    successMessage = nil
                } else {
                    errorMessage = L10n.string("Unable to save the backup file.", locale: currentLanguage.locale)
                }
            }
        } onCancellation: {
            shareStore.cleanupAll()
            exportDocument = nil
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                startPrepareImport(from: url, requireSecurityScope: false)
            case .failure:
                errorMessage = L10n.string("Unable to access the selected file.", locale: currentLanguage.locale)
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { cleanupShareFile() } }
        )) {
            if let shareFileURL {
                ActivityShareSheet(activityItems: [shareFileURL]) { completed in
                    cleanupShareFile()
                    if completed {
                        errorMessage = nil
                        successMessage = "Backup shared."
                    }
                }
                .ignoresSafeArea()
            }
        }
        .sheet(
            item: Self.localPreviewBinding(
                plan: $preparedPlan,
                isCommitted: { committedResult != nil },
                restoreService: restoreService
            ),
            onDismiss: {
                if let (summary, warning) = committedResult,
                   case .local(let onCommitted) = previewPresentation {
                    committedResult = nil
                    onCommitted(summary, warning)
                }
            }
        ) { plan in
            BackupRestorePreviewSheet(
                plan: plan,
                language: currentLanguage,
                restoreService: restoreService,
                onCancelled: {
                    preparedPlan = nil
                    successMessage = nil
                },
                onCommitted: { summary, warning in
                    committedResult = (summary, warning)
                    preparedPlan = nil
                }
            )
        }
        .task {
            _ = await automaticBackup.canRecoverEmptyCollection()
            do {
                for try await input in trackingStore.observePreferenceEdits() {
                    currentLanguage = input.value.language
                    // The collection may no longer be empty, for example after a restore.
                    if automaticBackup.foundFile != nil { _ = await automaticBackup.canRecoverEmptyCollection() }
                }
            } catch { return }
        }
        .onDisappear {
            cancelActiveTask()
            shareStore.cleanupAll()
        }
    }

    // MARK: - Export Section

    private var exportSection: some View {
        Section {
                Button {
                    startExportToFiles()
                } label: {
                    Label("Save backup to Files…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("backup.export.files")

                Button {
                    startShareBackup()
                } label: {
                    Label("Share backup…", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("backup.export.share")

                #if DEBUG
                if let testExportURL = uiTestExportFileURL {
                    Button {
                        startExportToURL(testExportURL)
                    } label: {
                        Label("Export test backup", systemImage: "arrow.down.doc")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isBusy)
                    .accessibilityIdentifier("backup.uitest.export_file")
                }
                #endif
        } header: {
            Text("Export backup")
        } footer: {
            Text("Bingee Backup v1 includes your collection, viewing progress, ratings, favorites and personal lists, including empty lists. Preferences and credentials stay on this device.")
        }
        .listRowBackground(palette.navy ? palette.surface : nil)
    }

    // MARK: - Automatic Backup Section

    private var automaticSection: some View {
        Section {
            Toggle("Automatic backup", isOn: Binding {
                automaticBackup.frequency != nil
            } set: {
                setAutomaticBackup($0 ? .weekly : nil)
            })
            .tint(BingeeStyle.accent)
            .accessibilityIdentifier("backup.automatic.toggle")

            if let frequency = automaticBackup.frequency {
                Picker("Frequency", selection: Binding { frequency } set: { setAutomaticBackup($0) }) {
                    Text("Every day").tag(AutomaticBackupFrequency.daily)
                    Text("Every week").tag(AutomaticBackupFrequency.weekly)
                    Text("Every 30 days").tag(AutomaticBackupFrequency.monthly)
                }
                .accessibilityIdentifier("backup.automatic.frequency")
            }

            if let latest = automaticBackup.latest {
                LabeledContent("Latest copy") {
                    Text(verbatim: dateFormat.string(from: latest.day))
                }
                .accessibilityIdentifier("backup.automatic.latest")
            }

            if automaticBackup.failed {
                Label("The automatic copy could not be saved. bingee will retry when you return to the app.",
                      systemImage: "exclamationmark.triangle")
            }
        } header: {
            Text("Automatic backup")
        } footer: {
            Text("bingee saves a copy when you open the app and the chosen time has passed. The latest 5 copies stay in the bingee folder in Files and are included in this device’s iCloud or computer backup. Deleting the app deletes them.")
        }
        .listRowBackground(palette.navy ? palette.surface : nil)
    }

    private func setAutomaticBackup(_ frequency: AutomaticBackupFrequency?) {
        automaticBackup.frequency = frequency
        Task { await automaticBackup.runIfDue() }
    }

    private var restoreSection: some View {
        Section {
            Button {
                errorMessage = nil
                successMessage = nil
                isShowingFileImporter = true
            } label: {
                Label("Restore backup from Files…", systemImage: "doc.badge.arrow.up")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(isBusy)
            .accessibilityIdentifier("backup.import.select_file")

            if let latest = automaticBackup.latest {
                Button {
                    startPrepareImport(from: latest.url, requireSecurityScope: false)
                } label: {
                    Label("Restore latest automatic copy", systemImage: "clock.arrow.circlepath")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("backup.import.automatic")
            } else if let found = automaticBackup.foundFile {
                Button {
                    startPrepareImport(from: found.url, requireSecurityScope: false)
                } label: {
                    Label("Check file found on this device…", systemImage: "doc.text.magnifyingglass")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("backup.import.found_file")
            }

            #if DEBUG
            if let testFileURL = uiTestBackupFileURL {
                Button {
                    errorMessage = nil
                    successMessage = nil
                    startPrepareImport(from: testFileURL, requireSecurityScope: false)
                } label: {
                    Label("Prepare test backup", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(isBusy)
                .accessibilityIdentifier("backup.uitest.load_file")
            }
            #endif
        } header: {
            Text("Restore backup")
        } footer: {
            Text("Only Bingee Backup v1 files are supported. Review the backup before replacing your collection and personal lists. Preferences and credentials stay on this device.")
        }
        .listRowBackground(palette.navy ? palette.surface : nil)
    }

    // MARK: - Actions & Lifecycle

    private func startExportToFiles() {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Preparing Bingee Backup v1…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                let staged = try await shareStore.stageForShare(using: exportService)
                guard !Task.isCancelled else {
                    shareStore.cleanup(fileURL: staged.url)
                    return
                }
                exportDefaultFilename = staged.url.lastPathComponent
                exportDocument = BackupExportDocument(url: staged.url)
                isShowingFileExporter = true
            } catch is CancellationError {
                return
            } catch {
                errorMessage = BackupPreviewPresenter.exportError(error, language: currentLanguage)
            }
        }
    }

    #if DEBUG
    private func startExportToURL(_ destinationURL: URL) {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Preparing Bingee Backup v1…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                _ = try await exportService.exportV4(to: destinationURL)
                guard !Task.isCancelled else { return }
                errorMessage = nil
                successMessage = "Backup exported."
            } catch is CancellationError {
                return
            } catch {
                errorMessage = BackupPreviewPresenter.exportError(error, language: currentLanguage)
            }
        }
    }
    #endif

    private func startShareBackup() {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Preparing backup for sharing…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                let staged = try await shareStore.stageForShare(using: exportService)
                guard !Task.isCancelled else {
                    shareStore.cleanup(fileURL: staged.url)
                    return
                }
                shareFileURL = staged.url
            } catch is CancellationError {
                return
            } catch {
                errorMessage = BackupPreviewPresenter.exportError(error, language: currentLanguage)
            }
        }
    }

    private func startPrepareImport(from url: URL, requireSecurityScope: Bool) {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Reading and validating backup…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                let plan = try await BackupFileAccessCoordinator.prepareImport(
                    from: url,
                    using: restoreService,
                    requireSecurityScope: requireSecurityScope
                )
                guard !Task.isCancelled else {
                    _ = try? await restoreService.cancelImport(plan)
                    return
                }
                switch previewPresentation {
                case .local:
                    preparedPlan = plan
                case .parent(let onPrepared):
                    onPrepared(plan, currentLanguage)
                }
            } catch is CancellationError {
                return
            } catch BackupFileAccessError.securityScopeDenied, BackupFileAccessError.fileProviderUnavailable {
                errorMessage = L10n.string("Unable to access the selected file from its provider.", locale: currentLanguage.locale)
            } catch let failure as BackupRestoreFailure {
                errorMessage = BackupRestoreErrorPresentation.describe(failure, language: currentLanguage)
            } catch {
                errorMessage = L10n.string("Unable to read the selected backup file.", locale: currentLanguage.locale)
            }
        }
    }

    private func cancelActiveTask() {
        busyTask?.cancel()
        busyTask = nil
        activeProgressLabel = nil
    }

    private func cleanupShareFile() {
        if let url = shareFileURL {
            shareStore.cleanup(fileURL: url)
            shareFileURL = nil
        }
    }
}

// MARK: - Immutable Plan Identifiable Conformance

extension PreparedBackupImportPlan: Identifiable {}

// MARK: - Import Preview & Explicit Confirmation Sheet

struct BackupRestorePreviewSheet: View {
    @Environment(\.timeZone) private var timeZone
    @Environment(\.palette) private var palette
    let plan: PreparedBackupImportPlan
    let language: PortablePreferences.Language
    let restoreService: BackupRestoreService
    let onCancelled: () -> Void
    let onCommitted: (BackupRestoreCommitSummary, Bool) -> Void

    @State private var isConfirmingReplace = false
    @State private var isApplying = false
    @State private var applyTask: Task<Void, Never>?
    @State private var errorMessage: String?

    private var presentation: BackupPreviewPresentation {
        BackupPreviewPresenter.present(plan.preview, language: language)
    }

    private var canProceedToConfirm: Bool {
        !isApplying && errorMessage == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Backup summary") {
                    Text("Version \(BackupPreviewPresenter.displayVersion)")
                    DisclosureGroup {
                        Text(verbatim: plan.preview.exportedAt.iso8601)
                            .textSelection(.enabled)
                    } label: {
                        LabeledContent("Exported") {
                            Text(verbatim: BackupPreviewPresenter.localExportTime(
                                plan.preview.exportedAt, locale: language.locale, timeZone: timeZone
                            ))
                            .foregroundStyle(.primary)
                        }
                    }
                    .accessibilityIdentifier("backup.preview.exported")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if !presentation.currentTexts.isEmpty {
                    Section {
                        ForEach(presentation.currentTexts, id: \.self) { text in
                            Text(verbatim: text)
                        }
                    } header: {
                        Text("backup.preview.current")
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                Section("Contents to restore") {
                    countRow(presentation.titleCountText, systemImage: "film.stack")
                    countRow(presentation.seasonCountText, systemImage: "rectangle.stack")
                    countRow(presentation.episodeCountText, systemImage: "play.rectangle")
                    countRow(presentation.libraryCountText, systemImage: "books.vertical")
                    countRow(presentation.favoriteCountText, systemImage: "heart")
                    countRow(presentation.ratingCountText, systemImage: "star")
                    countRow(presentation.movieProgressCountText, systemImage: "checkmark.circle")
                    countRow(presentation.seriesProgressCountText, systemImage: "rosette")
                    countRow(presentation.episodeProgressCountText, systemImage: "list.bullet.rectangle")
                    countRow(presentation.abandonedSeriesCountText, systemImage: "pause.circle")
                    ForEach(presentation.incomingListTexts, id: \.self) { text in
                        countRow(text, systemImage: "list.bullet")
                    }
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityHidden(true)
                        Text(verbatim: presentation.replaceWarning)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("Destructive replacement")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if isApplying {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Restoring backup…")
                                .font(.subheadline)
                            Spacer()
                            Button("Cancel", role: .cancel) {
                                applyTask?.cancel()
                            }
                        }
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                if let errorMessage {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text(verbatim: errorMessage)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("backup.preview.error")
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                Section {
                    Button(role: .destructive) {
                        isConfirmingReplace = true
                    } label: {
                        Text("Restore backup")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .bingeeProminentButtonStyle()
                    .controlSize(.large)
                    .disabled(!canProceedToConfirm)
                    .accessibilityIdentifier(BingeeAccessibilityID.restoreButton)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }
            .scrollContentBackground(palette.navy ? .hidden : .automatic)
            .background(palette.navy ? palette.canvas : Color.clear)
            .navigationTitle("Import preview")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isApplying)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        cancelAndDismiss()
                    }
                    .disabled(isApplying)
                    .accessibilityIdentifier("backup.preview.cancel")
                }
            }
            .confirmationDialog(
                "Replace all portable data?",
                isPresented: $isConfirmingReplace,
                titleVisibility: .visible
            ) {
                Button("Replace all portable data", role: .destructive) {
                    executeConfirmedRestore()
                }
                .accessibilityIdentifier("backup.preview.confirm_replace")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: presentation.replaceWarning)
            }
        }
    }

    private func countRow(_ text: String, systemImage: String) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(BingeeStyle.accent)
        }
    }

    private func cancelAndDismiss() {
        applyTask?.cancel()
        Task {
            _ = try? await restoreService.cancelImport(plan)
            onCancelled()
        }
    }

    private func executeConfirmedRestore() {
        guard canProceedToConfirm else { return }
        isApplying = true

        let confirmation = BackupRestoreConfirmation.confirmReplaceAllPortableData(for: plan)

        applyTask = Task {
            defer { isApplying = false }
            do {
                let outcome = try await restoreService.applyRestore(plan: plan, confirmation: confirmation)
                switch outcome {
                case .committed(let summary):
                    onCommitted(summary, false)
                case .committedWithPostCommitFailure(let summary, _):
                    onCommitted(summary, true)
                case .cancelledBeforeAdmission, .cancelledAfterAdmissionRolledBack:
                    errorMessage = L10n.string("Restore cancelled. Your existing collection was kept unchanged.", locale: language.locale)
                }
            } catch let failure as BackupRestoreFailure {
                errorMessage = BackupRestoreErrorPresentation.describe(failure, language: language)
            } catch is CancellationError {
                errorMessage = L10n.string("Restore cancelled. Your existing collection was kept unchanged.", locale: language.locale)
            } catch {
                errorMessage = L10n.string("Restore failed. Your existing collection was kept unchanged.", locale: language.locale)
            }
        }
    }
}

// MARK: - Restore Result Sheet (Presented on RootTabView after Navigation Reset)

struct BackupRestoreResultSheet: View {
    @Environment(\.palette) private var palette
    let summary: BackupRestoreCommitSummary
    let notificationWarning: Bool
    let coordinator: MetadataRefreshCoordinator
    let onDismiss: () -> Void

    var body: some View {
        let presentation = BackupPreviewPresenter.present(
            BackupImportPreview(
                sourceVersion: summary.sourceVersion,
                exportedAt: summary.exportedAt,
                counts: summary.counts,
                favoriteCount: summary.favoriteCount,
                preferences: summary.preferences,
                incoming: summary.contents
            ),
            language: summary.preferences.language
        )

        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(BingeeStyle.accent)
                            .accessibilityHidden(true)
                        Text("Backup restored")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text("Your collection and personal lists are available offline. Your preferences and credentials were preserved.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if notificationWarning {
                    Section {
                        Label("Release notifications could not be updated. bingee will retry when you return to the app.",
                              systemImage: "bell.slash")
                            .accessibilityIdentifier("backup.result.notifications_warning")
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                if summary.contents.hasRefreshableTitles {
                    RestoredMetadataSection(coordinator: coordinator)
                        .listRowBackground(palette.navy ? palette.surface : nil)
                }

                Section("Restored snapshot") {
                    LabeledContent("Source format", value: "v\(BackupPreviewPresenter.displayVersion)")
                    LabeledContent("Titles", value: presentation.titleCountText)
                    LabeledContent("Collection", value: presentation.libraryCountText)
                    LabeledContent("Favorites", value: presentation.favoriteCountText)
                    LabeledContent("Ratings", value: presentation.ratingCountText)
                    LabeledContent("Episodes watched", value: presentation.episodeProgressCountText)
                    if let lists = presentation.incomingListTexts.first {
                        LabeledContent("Personal lists", value: lists)
                            .accessibilityIdentifier("backup.result.lists")
                    }
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                Section {
                    Button {
                        onDismiss()
                    } label: {
                        Text("Done")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .bingeeProminentButtonStyle()
                    .tint(BingeeStyle.accent)
                    .foregroundStyle(BingeeStyle.accentForeground)
                    .controlSize(.large)
                    .accessibilityIdentifier("backup.result.done_bottom")
                }
                .listRowBackground(palette.navy ? palette.surface : nil)
            }
            .scrollContentBackground(palette.navy ? .hidden : .automatic)
            .background(palette.navy ? palette.canvas : Color.clear)
            .navigationTitle(Text("Restore complete"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDismiss()
                    }
                    .accessibilityIdentifier("backup.result.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// JSON v4 carries personal data only, so posters and episode counts must come back from TMDB.
/// Until then a finished series cannot be told from one still in progress.
private struct RestoredMetadataSection: View {
    let coordinator: MetadataRefreshCoordinator
    @State private var hasToken = false
    @State private var isUpdating = false
    @State private var completed = 0
    @State private var total = 0
    @State private var result: CalendarResult?

    var body: some View {
        Section {
            if isUpdating {
                ProgressView(value: Double(completed), total: Double(max(total, 1))) {
                    Text("Updating from TMDB…")
                } currentValueLabel: {
                    if total > 0 { Text("\(completed) of \(total) titles").monospacedDigit() }
                }
                .accessibilityIdentifier("backup.result.updating")
            } else if result?.outcome == .success {
                Label("Collection and favorites updated.", systemImage: "checkmark.circle")
                    .accessibilityIdentifier("backup.result.updated")
            } else if result?.outcome == .empty {
                Text("No titles in your collection or favorites to update.")
                    .accessibilityIdentifier("backup.result.empty")
            } else {
                if result?.outcome == .skipped {
                    Text("Update skipped. You can try again later.")
                        .accessibilityIdentifier("backup.result.skipped")
                } else if let wait = result?.wait {
                    ProviderWaitNotice(wait: wait) { update(confirming: wait) }
                        .buttonStyle(.borderless)
                } else if result != nil {
                    Text("Some titles could not be updated. Try again now or refresh Home later.")
                        .accessibilityIdentifier("backup.result.update_failed")
                }
                if hasToken, result?.wait?.allowsAttempt != true {
                    Button("Update from TMDB") { update() }
                        .accessibilityIdentifier("backup.result.update")
                }
                if !hasToken || result?.needsCredentials == true {
                    NavigationLink("Connect TMDB") {
                        PrivacyAndCredentialsView(credentialRepository: coordinator.credentials)
                    }
                    .accessibilityIdentifier("backup.result.connect")
                }
            }
        } header: {
            Text("Posters and episodes")
        } footer: {
            Text("TMDB updates posters and episodes for your collection and favorites. Until then, finished series may appear under Watching. You can close this screen during the update.")
        }
        .task {
            for await _ in coordinator.credentials.observeCredentialChanges() {
                hasToken = coordinator.credentials.hasStoredToken()
            }
        }
    }

    // Unstructured on purpose: closing the sheet must not stop the update.
    private func update(confirming wait: ProviderWait? = nil) {
        isUpdating = true
        Task {
            result = await withBackgroundTime {
                await coordinator.refreshCalendar(importing: true, confirming: wait) { completed = $0; total = $1 }
            }
            isUpdating = false
        }
    }
}

// MARK: - Localized Restore Error Mapping

enum BackupRestoreErrorPresentation {
    static func describe(
        _ failure: BackupRestoreFailure,
        language: PortablePreferences.Language
    ) -> String {
        switch failure {
        case .inputRejected(let backupFailure):
            return BackupPreviewPresenter.describeFailure(backupFailure, language: language)
        case .stalePlan, .planAlreadyConsumed, .planCancelled, .unknownPlan, .planFailedPreviously:
            return BackupPreviewPresenter.describeStalePlan(language: language)
        case .restoreAlreadyInProgress:
            return L10n.string("A restore is already in progress.", locale: language.locale)
        case .confirmationInvalid:
            return L10n.string("Confirmation did not match the prepared backup plan. Please select the file again.", locale: language.locale)
        case .wrongDatabase, .storageFailureBeforeCommit, .transactionRolledBack, .transactionRolledBackExitCleanupFailed:
            return L10n.string("Restore failed and was rolled back. Your existing collection was kept unchanged.", locale: language.locale)
        }
    }
}

// MARK: - Native UIKit Share Sheet Bridge
// Uses Apple's native `UIActivityViewController` instead of `ShareLink` so canonical v4 export runs
// asynchronously on user demand and the owned temporary file is deterministically cleaned up on completion.

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let onComplete: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            onComplete(completed)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
