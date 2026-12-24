import AppKit
import SwiftUI

enum Metrics {
    static let popoverW: CGFloat = 520
    static let popoverH: CGFloat = 470
    static let tabBarH: CGFloat = 47
    static let pad: CGFloat = 12
    static let headerH: CGFloat = 26
    static let cardW: CGFloat = 118
    static let cardH: CGFloat = 114
    static let cardRadius: CGFloat = 10
}

// MARK: - Vorssaint-inspired surface & metric color tokens

enum PanelMetricColor {
    static func green(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.00, green: 0.44, blue: 0.18) : .green
    }
    static func cyan(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.00, green: 0.43, blue: 0.54) : .cyan
    }
    static func mint(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.00, green: 0.44, blue: 0.40) : .mint
    }
    static func yellow(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.56, green: 0.36, blue: 0.00) : .yellow
    }
    static func red(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.68, green: 0.08, blue: 0.10) : .red
    }
    static func orange(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.68, green: 0.30, blue: 0.00) : .orange
    }
    static func pink(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.68, green: 0.06, blue: 0.34) : .pink
    }
}

enum PanelSurface {
    static func baseFill(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color.white.opacity(0.68) : Color.black.opacity(0.42)
    }

    static func cardFill(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color.white.opacity(0.42) : Color.white.opacity(0.075)
    }

    static func controlFill(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color.black.opacity(0.055) : Color.white.opacity(0.085)
    }

    static func border(for scheme: ColorScheme) -> Color {
        let raised = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return scheme == .light
            ? Color.black.opacity(raised ? 0.24 : 0.09)
            : Color.white.opacity(raised ? 0.28 : 0.11)
    }

    static func raisedFill(for scheme: ColorScheme) -> Color {
        scheme == .light ? Color.white.opacity(0.88) : Color.white.opacity(0.14)
    }

    static func raisedBorder(for scheme: ColorScheme) -> Color {
        let raised = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return scheme == .light
            ? Color.black.opacity(raised ? 0.22 : 0.07)
            : Color.white.opacity(raised ? 0.32 : 0.16)
    }
}

/// Colour tokens shared across Kirby views.
enum Ink {
    static let primary = Color.primary
    static let secondary = Color.secondary
    static let tertiary = Color.primary.opacity(0.38)
    static let hairline = Color.primary.opacity(0.08)
    static let card = Color.primary.opacity(0.06)
    static let red = Color(red: 1.0, green: 0.38, blue: 0.36)
    static let cyan = Color(red: 0.20, green: 0.72, blue: 0.96)
}

func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
    .system(size: size, weight: weight, design: .rounded)
}

func sectionTitle(_ text: String) -> some View {
    Text(text.uppercased())
        .font(.system(size: 10, weight: .semibold))
        .kerning(0.5)
        .foregroundStyle(.secondary)
}

private struct PanelCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var padded = true

    func body(content: Content) -> some View {
        content
            .padding(padded ? 10 : 0)
            .background(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(PanelSurface.cardFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
            )
    }
}

extension View {
    /// Vorssaint's rounded card container (`cornerRadius: 10`, subtle translucent fill, crisp `0.7pt` hairline border).
    func panelCard(padded: Bool = true) -> some View {
        modifier(PanelCardModifier(padded: padded))
    }

    /// Unified card surface matching Vorssaint's `panelCard`.
    func cardSurface() -> some View {
        modifier(PanelCardModifier(padded: false))
    }
}

/// Small count / status capsule.
struct Chip: View {
    let text: String
    var fg: Color = Ink.secondary
    var bg: Color = Color.primary.opacity(0.09)
    var body: some View {
        Text(text).font(rounded(10)).monospacedDigit().foregroundStyle(fg)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 6.5).frame(height: 16)
            .background(bg, in: Capsule())
    }
}

/// Compact icon-only action button used across all Kirby tabs (tooltip + VoiceOver label included).
struct IconActionButton: View {
    let symbol: String
    let help: String
    var active: Bool = false
    var tint: Color? = nil
    var size: CGFloat = 24
    var iconSize: CGFloat = 11
    var disabled: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hover = false

    var body: some View {
        let fg: Color = {
            if let tint { return active ? tint : tint.opacity(0.85) }
            if active { return Color.accentColor }
            return hover ? Ink.primary : Ink.secondary
        }()
        let bg: Color = {
            if active {
                return (tint ?? Color.accentColor).opacity(colorScheme == .light ? 0.14 : 0.22)
            }
            if hover { return PanelSurface.controlFill(for: colorScheme) }
            return Color.clear
        }()
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(fg)
                .frame(width: size, height: size)
                .background(bg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
