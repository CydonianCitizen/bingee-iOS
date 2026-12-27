import SwiftUI

enum BingeeStyle {
    static let gap: CGFloat = 16
    static let heading = Font.title.bold()

    static let movieAccent = adaptive(0xFF9F0A, 0xFF9F0A)
    static let seriesAccent = adaptive(0x0A84FF, 0x0A84FF)
    static let primary = adaptive(0x885200, 0xFF9F0A)
    static let error = adaptive(0xBA1A1A, 0xFF453A)
    static let surface = adaptive(0xF2F2F7, 0x0B0B0F)
    static let surfaceContainerLow = adaptive(0xFFFFFF, 0x1C1C1E)
    static let surfaceContainer = adaptive(0xE5E5EA, 0x2C2C2E)
    static let outlineVariant = adaptive(0xC7C7CC, 0x2C2C2E)
    static let onSurface = adaptive(0x1C1C1E, 0xF5F5F7)
    static let onSurfaceVariant = adaptive(0x636366, 0x98989D)
    static let primaryContainer = adaptive(0xFF9F0A, 0x482900)
    static let onPrimaryContainer = adaptive(0x2B1700, 0xFFDDBB)
    static let secondaryContainer = adaptive(0xD6E3FF, 0x003064)
    static let onSecondaryContainer = adaptive(0x001B3E, 0xD6E3FF)

    // Brand accent palette (high-contrast amber/gold).
    static let accent = adaptive(0x7A5B00, 0xFFCC33)
    static let accentForeground = adaptive(0xFFFFFF, 0x141824)

    struct Palette {
        let navy: Bool
        var canvas: Color { navy ? Color(red: 11/255, green: 17/255, blue: 32/255) : Color(uiColor: .systemGroupedBackground) }
        var surface: Color { navy ? Color(red: 21/255, green: 31/255, blue: 50/255) : Color(uiColor: .secondarySystemGroupedBackground) }
        var surfaceSecondary: Color { navy ? Color(red: 28/255, green: 41/255, blue: 64/255) : Color(uiColor: .tertiarySystemFill) }
        var surfaceContainerLow: Color { navy ? surface : BingeeStyle.surfaceContainerLow }
        var surfaceContainer: Color { navy ? surfaceSecondary : BingeeStyle.surfaceContainer }
        var outlineVariant: Color {
            navy ? Color(red: 42/255, green: 56/255, blue: 78/255) : BingeeStyle.outlineVariant
        }
    }

    static let surfaceBorder = Color(uiColor: .separator)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension EnvironmentValues {
    @Entry var palette = BingeeStyle.Palette(navy: false)
    @Entry var dateFormat = AppDateFormat.dayMonthYear
}

private struct CardBackground: View {
    @Environment(\.palette) private var palette
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(palette.surface)
    }
}

/// Offline-safe 2:3 poster with a stable placeholder.
struct MediaPosterView: View {
    @Environment(\.palette) private var palette
    let kind: MediaKind
    let title: String
    let posterURL: ExactText?
    var artworkSize: TMDBArtworkSize = .w342
    var width: CGFloat = 72
    var cornerRadius: CGFloat = 12
    var placeholderColor: Color?

    private var monogram: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return String(first).uppercased()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if let placeholderColor {
                placeholderColor
            } else {
                LinearGradient(
                    colors: [
                        palette.surfaceSecondary,
                        BingeeStyle.accent.opacity(0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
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

    /// Grouped content card surface.
    func bingeeCardSurface(cornerRadius: CGFloat = 20) -> some View {
        background {
            CardBackground(cornerRadius: cornerRadius)
        }
    }
}

/// Identity includes the rendered pixel bucket. Changing keys removes the old image synchronously.
struct ArtworkLayer: View {
    let source: ExactText?
    let size: TMDBArtworkSize
    var hidden = false
    var onUnavailable: (() -> Void)?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.size
            if let key = ArtworkRequest(source, size: size,
                                        pixels: Int(ceil(max(bounds.width, bounds.height) * scale)), hidden: hidden) {
                ArtworkContent(key: key, onUnavailable: onUnavailable)
                    .id(key)
                    .frame(width: bounds.width, height: bounds.height)
                    .clipped()
            } else if let onUnavailable {
                Color.clear.onAppear(perform: onUnavailable)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ArtworkContent: View {
    let key: ArtworkRequest
    let onUnavailable: (() -> Void)?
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
            guard !Task.isCancelled else { return }
            image = loaded
            if loaded == nil { onUnavailable?() }
        }
    }
}
