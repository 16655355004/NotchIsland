import SwiftUI

/// Centralized visual design system for NotchIsland:
/// consistent dark-glass surfaces, specular borders, semantic accents, and motion curves.
enum IslandTheme {
    // MARK: - Semantic Colors
    static let green = Color(red: 0.24, green: 0.88, blue: 0.58)
    static let greenBright = Color(red: 0.28, green: 0.92, blue: 0.62)
    static let amber = Color(red: 1.00, green: 0.74, blue: 0.22)
    static let red = Color(red: 1.00, green: 0.35, blue: 0.38)
    static let blue = Color(red: 0.36, green: 0.76, blue: 1.00)
    static let indigo = Color(red: 0.48, green: 0.44, blue: 1.00)
    static let purple = Color(red: 0.68, green: 0.54, blue: 1.00)

    // Google / Gemini 4-color accents
    static let gRed = Color(red: 0.95, green: 0.27, blue: 0.22)
    static let gBlue = Color(red: 0.20, green: 0.54, blue: 1.00)
    static let gGreen = Color(red: 0.16, green: 0.78, blue: 0.40)
    static let gYellow = Color(red: 1.00, green: 0.78, blue: 0.08)

    // Surfaces & Borders
    static let cardFill = Color.white.opacity(0.048)
    static let cardFillElevated = Color.white.opacity(0.075)
    static let rowFill = Color.white.opacity(0.042)
    static let rowHoverFill = Color.white.opacity(0.105)

    /// Subtle top-lit specular glass rim border
    static func specularStroke(tint: Color = .white, topOpacity: Double = 0.14, bottomOpacity: Double = 0.04) -> LinearGradient {
        LinearGradient(
            colors: [tint.opacity(topOpacity), tint.opacity(bottomOpacity)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [indigo.opacity(0.62), blue.opacity(0.50)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static func color(for state: AgySessionState) -> Color {
        switch state {
        case .running: return blue
        case .needsApproval, .warning: return amber
        case .completed: return green
        case .error: return red
        case .canceled, .idle: return Color.white.opacity(0.40)
        }
    }

    static func color(for alert: AgyAlertKind) -> Color {
        switch alert {
        case .success: return green
        case .approval: return amber
        case .error: return red
        }
    }

    static func color(for pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .normal: return green
        case .warning: return amber
        case .critical: return red
        }
    }

    static func color(for quotaPercent: Int) -> Color {
        if quotaPercent >= 50 { return green }
        if quotaPercent >= 20 { return amber }
        return red
    }
}

enum IslandMotion {
    static let tabSwitch: Animation = .spring(response: 0.28, dampingFraction: 0.82)
    static let expandSpring: Animation = .spring(response: 0.34, dampingFraction: 0.79)
    static let collapseSpring: Animation = .spring(response: 0.28, dampingFraction: 0.88)
    static let microFade: Animation = .easeOut(duration: 0.18)
}

struct IslandGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 13
    var tint: Color = .clear
    var borderTint: Color = .white

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            tint == .clear ? IslandTheme.cardFill : tint.opacity(0.11),
                            IslandTheme.cardFill
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(
                            IslandTheme.specularStroke(
                                tint: borderTint,
                                topOpacity: borderTint == .white ? 0.12 : 0.34,
                                bottomOpacity: borderTint == .white ? 0.04 : 0.14
                            ),
                            lineWidth: 0.7
                        )
                )
        )
    }
}

extension View {
    func islandGlassCard(cornerRadius: CGFloat = 13, tint: Color = .clear, borderTint: Color = .white) -> some View {
        modifier(IslandGlassCardModifier(cornerRadius: cornerRadius, tint: tint, borderTint: borderTint))
    }
}
