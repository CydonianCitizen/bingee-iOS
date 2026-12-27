import SwiftUI

struct OnboardingView: View {
    @Environment(\.palette) private var palette
    let container: AppContainer
    let finish: () -> Void
    @State private var isShowingBackupRestore = false

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 10) {
                        Image("BingeeLogo").renderingMode(.original).resizable().scaledToFit()
                            .frame(height: 80)
                            .accessibilityHidden(true)
                            .padding(.bottom, 6)
                        Text(L10n.onboardingTitle)
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(L10n.onboardingSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 16)

                    Spacer(minLength: 8)
                    CredentialEditor(repository: container.credentialRepository, completed: finish)
                    Button {
                        isShowingBackupRestore = true
                    } label: {
                        Label("Restore from backup…", systemImage: "doc.badge.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("onboarding.restore_backup")
                }
                .padding(20)
                .frame(maxWidth: 480, minHeight: viewport.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(palette.canvas)
        .sheet(isPresented: $isShowingBackupRestore) {
            OnboardingBackupRestoreFlow(container: container, onFinish: finish) {
                isShowingBackupRestore = false
            }
        }
    }
}

private struct OnboardingBackupRestoreFlow: View {
    private struct Result: Identifiable {
        let id = UUID()
        let summary: BackupRestoreCommitSummary
        let notificationWarning: Bool
    }

    let container: AppContainer
    let onFinish: () -> Void
    let onClose: () -> Void

    @State private var result: Result?

    var body: some View {
        NavigationStack {
            BackupRestoreView(
                exportService: container.backupExportService,
                restoreService: container.backupRestoreService,
                trackingStore: container.tracking,
                automaticBackup: container.automaticBackup,
                previewPresentation: .local(onCommitted: { summary, notificationWarning in
                    result = Result(summary: summary, notificationWarning: notificationWarning)
                })
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onClose)
                        .accessibilityIdentifier("onboarding.restore.done")
                }
            }
        }
        .sheet(item: $result, onDismiss: onFinish) { result in
            BackupRestoreResultSheet(
                summary: result.summary,
                notificationWarning: result.notificationWarning,
                coordinator: container.metadataRefresh,
                onDismiss: { self.result = nil }
            )
        }

    }
}
