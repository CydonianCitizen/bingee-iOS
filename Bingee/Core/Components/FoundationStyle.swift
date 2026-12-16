import SwiftUI

enum BingeeStyle {
    static let gap: CGFloat = 16
    static let heading = Font.title.bold()

    // Brand accent palette (high-contrast amber/gold); all structural surfaces use Apple semantic colors.
    static let accent = adaptive(0x7A5B00, 0xFFCC33)
    static let accentForeground = adaptive(0xFFFFFF, 0x141824)

    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let surfaceSecondary = Color(uiColor: .tertiarySystemFill)
    static let surfaceBorder = Color(uiColor: .separator)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

/// Offline-safe 2:3 poster with a stable placeholder.
struct MediaPosterView: View {
    let kind: MediaKind
    let title: String
    let posterURL: ExactText?
    var artworkSize: TMDBArtworkSize = .w342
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
        .overlay { ArtworkLayer(source: posterURL, size: artworkSize) }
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

/// Groups sibling Liquid Glass controls inside `GlassEffectContainer` on iOS 26+
/// while preserving native layout on iOS 17/18.
struct AdaptiveGlassContainer<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    /// Gives a secondary native control label a minimum 44 × 44 pt target with a rectangular hit shape.
    /// The minimum frame remains flexible so localized labels can wrap at larger text sizes.
    func secondaryActionTarget() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// Applies official Apple Liquid Glass on iOS 26+ for genuinely application-specific floating controls,
    /// falling back to native `.regularMaterial` on iOS 17/18 without emulating Liquid Glass.
    @ViewBuilder
    func bingeeFloatingGlass<S: InsettableShape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }

    /// Applies Apple's native prominent button style (`.glassProminent` on iOS 26+, `.borderedProminent` on iOS 17/18).
    @ViewBuilder
    func bingeeProminentButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    /// Applies Apple's native secondary button style (`.glass` on iOS 26+, `.bordered` on iOS 17/18).
    @ViewBuilder
    func bingeeSecondaryButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    /// Native grouped content card surface using Apple's semantic `.secondarySystemGroupedBackground`.
    func bingeeCardSurface(cornerRadius: CGFloat = 20) -> some View {
        self.background(
            BingeeStyle.surface,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }
}

/// Identity includes the rendered pixel bucket. Changing keys removes the old image synchronously.
struct ArtworkLayer: View {
    let source: ExactText?
    let size: TMDBArtworkSize
    var hidden = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.size
            if let key = ArtworkRequest(source, size: size,
                                        pixels: Int(ceil(max(bounds.width, bounds.height) * scale)), hidden: hidden) {
                ArtworkContent(key: key)
                    .id(key)
                    .frame(width: bounds.width, height: bounds.height)
                    .clipped()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ArtworkContent: View {
    let key: ArtworkRequest
    @State private var image: CGImage?

    var body: some View {
        Color.clear.overlay {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
        }
        .task(id: key) {
            guard image == nil else { return }
            let loaded = await ArtworkService.shared.image(key)
            if !Task.isCancelled { image = loaded }
        }
    }
}
