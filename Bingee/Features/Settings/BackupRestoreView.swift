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
    enum PreviewPresentation {
        case local(onCommitted: (BackupRestoreCommitSummary, Bool) -> Void)
        case parent(onPrepared: (PreparedBackupImportPlan, PortablePreferences.Language) -> Void)
    }

    let previewPresentation: PreviewPresentation

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentLanguage: PortablePreferences.Language = .english
    @State private var eligibilityState: EligibilityState = .loading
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

    private enum EligibilityState: Equatable {
        case loading
        case ready(BackupExportEligibility)
        case failed(String)
    }

    private var isBusy: Bool {
        activeProgressLabel != nil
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
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle(L10n.string("Backup & Restore", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isShowingFileExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: exportDefaultFilename
        ) { result in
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
        .sheet(item: $preparedPlan, onDismiss: {
            if let (summary, warning) = committedResult,
               case .local(let onCommitted) = previewPresentation {
                committedResult = nil
                onCommitted(summary, warning)
                return
            }
            // If user swiped down to dismiss without confirming, cancel the unused plan cleanly.
            if let plan = preparedPlan {
                Task { _ = try? await restoreService.cancelImport(plan) }
            }
        }) { plan in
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
            await observePreferencesAndEligibility()
        }
        .onDisappear {
            cancelActiveTask()
            shareStore.cleanupAll()
        }
    }

    // MARK: - Export Section

    private var exportSection: some View {
        Section {
            switch eligibilityState {
            case .loading:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Checking export eligibility…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Button("Retry check") {
                        Task { await refreshEligibility() }
                    }
                    .accessibilityIdentifier("backup.eligibility.retry")
                }

            case .ready(let eligibility):
                if eligibility.isExportable {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Ready to export canonical v3 backup", systemImage: "checkmark.shield.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BingeeStyle.accent)
                        if let bytes = eligibility.estimatedEncodedBytes {
                            let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                            Text("Estimated size: \(formatted)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("backup.export.eligible")
                } else {
                    if eligibility.isImportOnly {
                        blockerNotice(
                            title: "Export blocked · Import-only data",
                            subtitle: "Canonical v3 cannot represent the following imported facts without loss:",
                            systemImage: "exclamationmark.octagon.fill",
                            tint: .orange,
                            reasons: eligibility.importOnlyReasons,
                            identifier: "backup.export.blocked_structural"
                        )
                    }
                    if eligibility.isTemporarilyBlocked {
                        blockerNotice(
                            title: "Export temporarily paused · Clock safety",
                            subtitle: "Your device clock precedes the safe UTC+14 export cutoff for recorded watched dates:",
                            systemImage: "clock.badge.exclamationmark",
                            tint: .secondary,
                            reasons: eligibility.temporaryReasons,
                            identifier: "backup.export.blocked_clock"
                        )
                        Button("Retry check") {
                            Task { await refreshEligibility() }
                        }
                        .accessibilityIdentifier("backup.eligibility.retry")
                    }
                }

                Button {
                    startExportToFiles()
                } label: {
                    Label("Save backup to Files…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(!eligibility.isExportable || isBusy)
                .accessibilityIdentifier("backup.export.files")

                Button {
                    startShareBackup()
                } label: {
                    Label("Share backup…", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(!eligibility.isExportable || isBusy)
                .accessibilityIdentifier("backup.export.share")

                #if DEBUG
                if let testExportURL = uiTestExportFileURL {
                    Button {
                        startExportToURL(testExportURL)
                    } label: {
                        Label("Export test backup", systemImage: "arrow.down.doc")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(!eligibility.isExportable || isBusy)
                    .accessibilityIdentifier("backup.uitest.export_file")
                }
                #endif
            }
        } header: {
            Text("Export backup")
        } footer: {
            Text("Exports a single consistent canonical v3 JSON snapshot of your collection, watch progress, ratings, favorites, and portable preferences. Your TMDB token and device-local settings are never exported.")
        }
        .listRowBackground(palette.navy ? palette.surface : nil)
    }

    private func blockerNotice(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        systemImage: String,
        tint: Color,
        reasons: [BackupExportBlockingReason],
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                let text = BackupPreviewPresenter.describeBlockingReason(reason, language: currentLanguage)
                HStack(alignment: .top, spacing: 6) {
                    Text(verbatim: "•")
                    Text(verbatim: text)
                }
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Restore Section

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
            Text("Reads and validates v1, v2, or v3 bingee JSON backups completely before asking for confirmation. Restoring replaces portable data atomically while keeping your Keychain credentials and device-local settings intact.")
        }
        .listRowBackground(palette.navy ? palette.surface : nil)
    }

    // MARK: - Actions & Lifecycle

    private func observePreferencesAndEligibility() async {
        await refreshEligibility()
        do {
            for try await prefs in trackingStore.observePortablePreferences() {
                guard !Task.isCancelled else { return }
                currentLanguage = prefs.language
                await refreshEligibility()
            }
        } catch {
            // Retain last eligibility state.
        }
    }

    private func refreshEligibility() async {
        do {
            let eligibility = try await exportService.evaluateExportEligibility()
            guard !Task.isCancelled else { return }
            eligibilityState = .ready(eligibility)
        } catch is CancellationError {
            return
        } catch BackupOperationalExportError.cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            eligibilityState = .failed(
                L10n.string("Unable to check export eligibility right now.", locale: currentLanguage.locale)
            )
        }
    }

    private func startExportToFiles() {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Preparing canonical v3 backup…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                let result = try await exportService.exportCanonicalV3()
                guard !Task.isCancelled else { return }
                exportDefaultFilename = BackupFileAccessCoordinator.defaultExportFileName(exportedAt: result.exportedAt)
                exportDocument = BackupExportDocument(canonicalV3Data: result.data)
                isShowingFileExporter = true
            } catch BackupOperationalExportError.blocked(let eligibility) {
                eligibilityState = .ready(eligibility)
                errorMessage = L10n.string("Export is currently blocked. Review the eligibility details above.", locale: currentLanguage.locale)
            } catch BackupOperationalExportError.cancelled {
                return
            } catch is CancellationError {
                return
            } catch {
                errorMessage = L10n.string("Unable to export backup.", locale: currentLanguage.locale)
            }
        }
    }

    #if DEBUG
    private func startExportToURL(_ destinationURL: URL) {
        cancelActiveTask()
        errorMessage = nil
        successMessage = nil
        activeProgressLabel = "Preparing canonical v3 backup…"

        busyTask = Task {
            defer {
                if !Task.isCancelled { activeProgressLabel = nil }
            }
            do {
                _ = try await exportService.exportCanonicalV3(to: destinationURL)
                guard !Task.isCancelled else { return }
                errorMessage = nil
                successMessage = "Backup exported."
            } catch BackupOperationalExportError.blocked(let eligibility) {
                eligibilityState = .ready(eligibility)
                errorMessage = L10n.string("Export is currently blocked. Review the eligibility details above.", locale: currentLanguage.locale)
            } catch BackupOperationalExportError.cancelled {
                return
            } catch is CancellationError {
                return
            } catch {
                errorMessage = L10n.string("Unable to export backup.", locale: currentLanguage.locale)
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
            } catch BackupOperationalExportError.blocked(let eligibility) {
                eligibilityState = .ready(eligibility)
                errorMessage = L10n.string("Export is currently blocked. Review the eligibility details above.", locale: currentLanguage.locale)
            } catch BackupOperationalExportError.cancelled {
                return
            } catch is CancellationError {
                return
            } catch {
                errorMessage = L10n.string("Unable to prepare backup for sharing.", locale: currentLanguage.locale)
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
    @Environment(\.palette) private var palette
    let plan: PreparedBackupImportPlan
    let language: PortablePreferences.Language
    let restoreService: BackupRestoreService
    let onCancelled: () -> Void
    let onCommitted: (BackupRestoreCommitSummary, Bool) -> Void

    @State private var importOnlyAcknowledged = false
    @State private var isConfirmingReplace = false
    @State private var isApplying = false
    @State private var applyTask: Task<Void, Never>?
    @State private var errorMessage: String?

    private var presentation: BackupPreviewPresentation {
        BackupPreviewPresenter.present(plan.preview, language: language)
    }

    private var canProceedToConfirm: Bool {
        if isApplying { return false }
        if plan.requiresImportOnlyConfirmation && !importOnlyAcknowledged {
            return false
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Backup summary") {
                    LabeledContent("Format version", value: "v\(plan.preview.sourceVersion.rawValue)")
                    LabeledContent("Exported", value: plan.preview.exportedAt.iso8601)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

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
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if !presentation.normalizationDescriptions.isEmpty {
                    Section("Normalizations") {
                        ForEach(Array(presentation.normalizationDescriptions.enumerated()), id: \.offset) { _, line in
                            Label {
                                Text(verbatim: line)
                                    .font(.footnote)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "wand.and.stars")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                if let importOnlyWarning = presentation.importOnlyWarning {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Import-only backup", systemImage: "exclamationmark.octagon.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(verbatim: importOnlyWarning)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(presentation.blockingReasonDescriptions.enumerated()), id: \.offset) { _, reason in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(verbatim: "•")
                                    Text(verbatim: reason)
                                }
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)

                        Toggle(isOn: $importOnlyAcknowledged) {
                            Text("I understand this backup is import-only and canonical v3 export will remain blocked until resolved.")
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .tint(BingeeStyle.accent)
                        .disabled(isApplying)
                        .accessibilityIdentifier("backup.preview.import_only_toggle")
                    } header: {
                        Text("Import-only restrictions")
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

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
        errorMessage = nil
        isApplying = true

        let confirmation: BackupRestoreConfirmation
        if plan.requiresImportOnlyConfirmation {
            confirmation = .confirmReplaceAllPortableDataAllowingImportOnly(
                for: plan,
                acknowledgingReasons: plan.preview.exportEligibility.importOnlyReasons
            )
        } else {
            confirmation = .confirmReplaceAllPortableData(for: plan)
        }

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
    let onDismiss: () -> Void

    var body: some View {
        let presentation = BackupPreviewPresenter.present(
            BackupImportPreview(
                sourceVersion: summary.sourceVersion,
                exportedAt: summary.exportedAt,
                counts: summary.counts,
                favoriteCount: summary.favoriteCount,
                preferences: summary.preferences,
                normalizations: BackupNormalizationSummary(),
                exportEligibility: summary.exportEligibility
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
                        Text("Your portable collection and preferences are now active offline. Keychain credentials and device-local settings were preserved.")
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

                Section("Restored snapshot") {
                    LabeledContent("Source format", value: "v\(summary.sourceVersion.rawValue)")
                    LabeledContent("Titles", value: presentation.titleCountText)
                    LabeledContent("Collection", value: presentation.libraryCountText)
                    LabeledContent("Favorites", value: presentation.favoriteCountText)
                    LabeledContent("Ratings", value: presentation.ratingCountText)
                    LabeledContent("Episodes watched", value: presentation.episodeProgressCountText)
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if summary.exportEligibility.isImportOnly {
                    Section {
                        Label("This restored backup contains import-only facts. Canonical v3 export will stay blocked until resolved.", systemImage: "exclamationmark.octagon")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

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
// Uses Apple's native `UIActivityViewController` instead of `ShareLink` so canonical v3 export runs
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
