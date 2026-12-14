import SwiftUI

enum BingeeStyle {
    static let gap: CGFloat = 16
    static let heading = Font.title.bold()
    static let accent = adaptive(0x7A5B00, 0xFFCC33)
    static let accentForeground = adaptive(0xFFFFFF, 0x141824)
    static let canvas = adaptive(0xF7F7FA, 0x141824)
    static let surface = adaptive(0xFFFFFF, 0x1E2436)
    static let surfaceSecondary = adaptive(0xF1F3F8, 0x262E45)
    static let surfaceBorder = adaptive(0xE1E4EE, 0x313A54)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

/// Offline-safe 2:3 native poster card placeholder (no network fetch in M3.2; accepts `posterURL` for M4 enrichment).
struct MediaPosterView: View {
    let kind: MediaKind
    let title: String
    let posterURL: ExactText?
    var width: CGFloat = 72
    var cornerRadius: CGFloat = 12

    private var monogram: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return String(first).uppercased()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            LinearGradient(
                colors: [
                    BingeeStyle.surfaceSecondary,
                    BingeeStyle.accent.opacity(0.16)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: width >= 64 ? 6 : 3) {
                Image(systemName: kind == .tvSeries ? "tv" : "film")
                    .font(.system(size: max(14, width * 0.28), weight: .semibold))
                    .foregroundStyle(BingeeStyle.accent)
                if width >= 64, !monogram.isEmpty {
                    Text(verbatim: monogram)
                        .font(.system(size: max(12, width * 0.2), weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(shape)
        .overlay(shape.strokeBorder(BingeeStyle.surfaceBorder, lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}

struct PosterPlaceholder: View {
    @ScaledMetric var width = 44
    var body: some View {
        MediaPosterView(kind: .movie, title: "", posterURL: nil, width: width, cornerRadius: 6)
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

extension View {
    /// Applies Liquid Glass on iOS 26+ for floating controls/overlays, with native material fallback on iOS 17/18.
    @ViewBuilder
    func bingeeFloatingGlass<S: InsettableShape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(BingeeStyle.surfaceBorder.opacity(0.75), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        }
    }

    /// Elevated native card surface matching Bingee's light and dark canvas palette.
    func bingeeCardSurface(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(BingeeStyle.surface, in: shape)
            .overlay(shape.strokeBorder(BingeeStyle.surfaceBorder, lineWidth: 0.75))
    }
}
