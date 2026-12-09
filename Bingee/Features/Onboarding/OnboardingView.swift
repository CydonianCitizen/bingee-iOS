import SwiftUI

struct OnboardingView: View {
    let onContinueOffline: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "film.stack")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(L10n.onboardingTitle)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text(L10n.onboardingSubtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal)

            Spacer()

            Button(action: onContinueOffline) {
                Text(L10n.onboardingContinueOffline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("onboarding.continue_offline")
            .padding(.horizontal)
        }
        .padding(.vertical, 32)
    }
}
