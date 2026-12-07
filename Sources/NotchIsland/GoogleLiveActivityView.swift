import SwiftUI

/// Smooth 4-pointed Gemini sparkle star shape with softly rounded tips.
struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        let cy = rect.midY
        // Control pull controls how sharp/concave the 4-point sparkle curves inward
        let pull: CGFloat = 0.085

        var path = Path()
        // Start at top tip
        path.move(to: CGPoint(x: cx, y: rect.minY))
        // Top -> Right
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: cy),
            control1: CGPoint(x: cx + w * pull, y: cy - h * pull),
            control2: CGPoint(x: cx + w * pull, y: cy - h * pull)
        )
        // Right -> Bottom
        path.addCurve(
            to: CGPoint(x: cx, y: rect.maxY),
            control1: CGPoint(x: cx + w * pull, y: cy + h * pull),
            control2: CGPoint(x: cx + w * pull, y: cy + h * pull)
        )
        // Bottom -> Left
        path.addCurve(
            to: CGPoint(x: rect.minX, y: cy),
            control1: CGPoint(x: cx - w * pull, y: cy + h * pull),
            control2: CGPoint(x: cx - w * pull, y: cy + h * pull)
        )
        // Left -> Top
        path.addCurve(
            to: CGPoint(x: cx, y: rect.minY),
            control1: CGPoint(x: cx - w * pull, y: cy - h * pull),
            control2: CGPoint(x: cx - w * pull, y: cy - h * pull)
        )
        path.closeSubpath()
        return path
    }
}

/// 4-Color Gemini Sparkle Logo matching the smooth Red (top) / Blue (right) / Green (bottom) / Yellow (left) gradient.
struct GeminiSparkleLogoView: View {
    let phase: Double
    let size: CGFloat
    var animated: Bool = true

    private let gRed = Color(red: 0.95, green: 0.27, blue: 0.22)    // Top
    private let gBlue = Color(red: 0.18, green: 0.51, blue: 1.00)   // Right
    private let gGreen = Color(red: 0.14, green: 0.74, blue: 0.34)  // Bottom
    private let gYellow = Color(red: 1.00, green: 0.77, blue: 0.04) // Left

    var body: some View {
        let pulse = animated ? (1.0 + 0.06 * sin(phase * 2.8)) : 1.0
        let glowOpacity = animated ? (0.30 + 0.20 * (0.5 + 0.5 * sin(phase * 2.8))) : 0.22

        ZStack {
            // Soft luminous 4-color ambient aura
            GeminiSparkleShape()
                .fill(
                    AngularGradient(
                        colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                        center: .center,
                        angle: .radians(animated ? phase * 0.9 : 0)
                    )
                )
                .frame(width: size + 4, height: size + 4)
                .blur(radius: 4.5)
                .opacity(glowOpacity)

            // Main crisp 4-color Gemini sparkle with smooth blended corners
            ZStack {
                // Base vivid right-biased Google Blue body
                gBlue

                // Top Red bloom
                RadialGradient(
                    colors: [gRed, gRed.opacity(0.65), .clear],
                    center: UnitPoint(x: 0.48, y: 0.05),
                    startRadius: 0,
                    endRadius: size * 0.62
                )

                // Left Golden Yellow bloom
                RadialGradient(
                    colors: [gYellow, gYellow.opacity(0.65), .clear],
                    center: UnitPoint(x: 0.05, y: 0.50),
                    startRadius: 0,
                    endRadius: size * 0.58
                )

                // Bottom Emerald Green bloom
                RadialGradient(
                    colors: [gGreen, gGreen.opacity(0.60), .clear],
                    center: UnitPoint(x: 0.50, y: 0.96),
                    startRadius: 0,
                    endRadius: size * 0.58
                )

                // Right vivid Blue bloom to keep the right wing crisp
                RadialGradient(
                    colors: [gBlue, gBlue.opacity(0.5), .clear],
                    center: UnitPoint(x: 0.92, y: 0.50),
                    startRadius: 0,
                    endRadius: size * 0.55
                )
            }
            .frame(width: size, height: size)
            .clipShape(GeminiSparkleShape())
        }
        .scaleEffect(pulse)
    }
}

/// Animated 4-color Google thinking wave bars (right notch ear)
struct GoogleWaveBarsView: View {
    let phase: Double
    let isNeedsApproval: Bool

    private let colors: [Color] = [
        Color(red: 0.18, green: 0.51, blue: 1.00), // Blue
        Color(red: 0.95, green: 0.27, blue: 0.22), // Red
        Color(red: 1.00, green: 0.77, blue: 0.04), // Yellow
        Color(red: 0.14, green: 0.74, blue: 0.34)  // Green
    ]

    var body: some View {
        if isNeedsApproval {
            let pulse = 0.65 + 0.35 * (0.5 + 0.5 * sin(phase * 4.2))
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.76, blue: 0.22))
                .opacity(pulse)
        } else {
            HStack(spacing: 2.8) {
                ForEach(0..<4, id: \.self) { idx in
                    let wave = 0.5 + 0.5 * sin(phase * 4.2 - Double(idx) * 0.85)
                    let barHeight = 4.5 + wave * 9.5
                    Capsule()
                        .fill(colors[idx])
                        .frame(width: 2.8, height: barHeight)
                        .shadow(color: colors[idx].opacity(0.65), radius: 2.5)
                }
            }
            .frame(height: 15, alignment: .center)
        }
    }
}

/// Compact Live Activity Notch Ears flanking the physical MacBook camera notch while Antigravity or Focus Timer is active.
struct GoogleNotchLiveActivityView: View {
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let isAgyActive: Bool
    let isNeedsApproval: Bool
    let timerText: String?
    let timerPaused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: isAgyActive ? (1.0 / 30.0) : 0.5)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate

            HStack(spacing: 0) {
                // Left ear: 4-color Gemini sparkle logo (if AGY active) OR glowing timer icon
                HStack {
                    if isAgyActive {
                        GeminiSparkleLogoView(phase: phase, size: 17, animated: true)
                    } else {
                        Image(systemName: timerPaused ? "pause.circle.fill" : "timer")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(timerPaused ? Color(red: 1.0, green: 0.76, blue: 0.25) : Color(red: 0.34, green: 0.86, blue: 1.0))
                            .shadow(color: (timerPaused ? Color(red: 1.0, green: 0.76, blue: 0.25) : Color(red: 0.34, green: 0.86, blue: 1.0)).opacity(0.6), radius: 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.leading, 10)

                // Center physical notch cutout
                Spacer()
                    .frame(width: notchWidth)

                // Right ear: AGY live wave bars OR Focus Timer live MM:SS countdown
                HStack {
                    if isAgyActive {
                        GoogleWaveBarsView(phase: phase, isNeedsApproval: isNeedsApproval)
                    } else if let timerText {
                        Text(timerText)
                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(timerPaused ? Color(red: 1.0, green: 0.78, blue: 0.32) : Color.white.opacity(0.92))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.trailing, 10)
            }
            .frame(height: max(notchHeight, 34))
        }
    }
}
