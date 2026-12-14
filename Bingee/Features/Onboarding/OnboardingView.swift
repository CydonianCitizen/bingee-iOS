import SwiftUI

struct OnboardingView: View {
    let repository: any CredentialRepository
    let finish: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: BingeeStyle.gap) {
                Image("BingeeLogo").renderingMode(.original).resizable().scaledToFit()
                    .frame(height: 112)
                    .accessibilityHidden(true)
                Text(L10n.onboardingTitle).font(BingeeStyle.heading)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.onboardingSubtitle).multilineTextAlignment(.center)
                CredentialEditor(repository: repository, completed: finish)
                    .padding().background(.background, in: RoundedRectangle(cornerRadius: 20))
            }
            .padding(24).frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(BingeeStyle.canvas)
    }
}
