import SwiftUI

enum BingeeStyle {
    static let gap: CGFloat = 16
    static let heading = Font.title.bold()
    static let accent = adaptive(0x7A5B00, 0xFFCC33)
    static let canvas = adaptive(0xF7F7FA, 0x141824)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct PosterPlaceholder: View {
    @ScaledMetric var width = 44
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            .overlay(Image(systemName: "film").foregroundStyle(.secondary))
            .frame(width: width, height: width * 1.5)
            .accessibilityHidden(true)
    }
}

struct StatusMessage: View {
    let error: LocalizedStringKey?
    var body: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.primary).symbolRenderingMode(.multicolor)
                .accessibilityElement(children: .combine)
        } else {
            ProgressView("Loading…")
        }
    }
}
