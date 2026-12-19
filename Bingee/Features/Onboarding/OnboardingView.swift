import SwiftUI

struct OnboardingView: View {
    @Environment(\.palette) private var palette
    let container: AppContainer
    let finish: () -> Void
    @State private var isShowingBackupRestore = false

    var body: some View {
        ScrollView {
            VStack(spacing: BingeeStyle.gap) {
                Image("BingeeLogo").renderingMode(.original).resizable().scaledToFit()
                    .frame(height: 112)
                    .accessibilityHidden(true)
                Text(L10n.onboardingTitle).font(BingeeStyle.heading)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.onboardingSubtitle).multilineTextAlignment(.center)
                CredentialEditor(repository: container.credentialRepository, completed: finish)
                    .padding()
                    .bingeeCardSurface(cornerRadius: 20)
                Button {
                    isShowingBackupRestore = true
                } label: {
                    Label("Restore from backup…", systemImage: "doc.badge.arrow.up")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("onboarding.restore_backup")
            }
            .padding(24).frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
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
                onDismiss: { self.result = nil }
            )
        }

    }
}
