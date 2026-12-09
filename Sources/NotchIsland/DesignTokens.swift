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

/// Horizontal ScrollView that translates normal vertical mouse-wheel scrolling into smooth
/// horizontal scrolling while the pointer hovers over it, so mouse users never need Shift+Scroll.
struct WheelFriendlyHorizontalScrollView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
                .background(HorizontalWheelScrollBridge())
        }
    }
}

private struct HorizontalWheelScrollBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> HorizontalWheelHookView {
        HorizontalWheelHookView()
    }

    func updateNSView(_ nsView: HorizontalWheelHookView, context: Context) {}
}

private final class HorizontalWheelHookView: NSView {
    nonisolated(unsafe) private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            removeMonitor()
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self,
                  let window = self.window,
                  window.isVisible,
                  event.window === window,
                  let scrollView = self.enclosingScrollView,
                  let docView = scrollView.documentView else {
                return event
            }

            let ptInScroll = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInScroll) else {
                return event
            }

            let visibleWidth = scrollView.contentView.bounds.width
            let maxX = max(0, docView.bounds.width - visibleWidth)
            guard maxX > 1 else {
                return event
            }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            // Only hijack when user is scrolling vertically (typical mouse wheel); let trackpad horizontal swipes pass through.
            guard abs(dy) > abs(dx), abs(dy) > 0.1 else {
                return event
            }

            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 14.0
            let currentOrigin = scrollView.contentView.bounds.origin
            let nextX = min(maxX, max(0, currentOrigin.x - dy * multiplier))
            if abs(nextX - currentOrigin.x) > 0.1 {
                scrollView.contentView.scroll(to: NSPoint(x: nextX, y: currentOrigin.y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
