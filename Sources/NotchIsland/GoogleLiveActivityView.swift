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
        let localPhase = phase.truncatingRemainder(dividingBy: 3600.0)
        let pulse = animated ? (1.0 + 0.06 * sin(localPhase * 2.8)) : 1.0
        let glowOpacity = animated ? (0.30 + 0.20 * (0.5 + 0.5 * sin(localPhase * 2.8))) : 0.22
        let spinDegrees = animated ? (localPhase * 52.0).truncatingRemainder(dividingBy: 360.0) : 0.0

        ZStack {
            // Soft luminous 4-color ambient aura
            GeminiSparkleShape()
                .fill(
                    AngularGradient(
                        colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                        center: .center
                    )
                )
                .rotationEffect(.degrees(spinDegrees))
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

/// Luminous circular progress ring with visual effects for the right notch ear.
/// - When AGY has steps: shows a glowing 4-color circular progress ring with tip spark + crisp `done/total` step count.
/// - When AGY has no steps: shows an orbiting 4-color luminous comet progress circle with breathing aura & core pulse.
/// - When waiting for approval: shows a pulsing amber radar circle with raised-hand badge.
struct AgyProgressRingView: View {
    let phase: Double
    let isNeedsApproval: Bool
    let doneSteps: Int
    let totalSteps: Int
    let hasInProgressStep: Bool

    private let gBlue = Color(red: 0.22, green: 0.56, blue: 1.00)
    private let gRed = Color(red: 0.96, green: 0.30, blue: 0.25)
    private let gYellow = Color(red: 1.00, green: 0.78, blue: 0.12)
    private let gGreen = Color(red: 0.18, green: 0.82, blue: 0.44)
    private let amber = Color(red: 1.00, green: 0.76, blue: 0.22)

    var body: some View {
        if isNeedsApproval {
            approvalPulseRing
        } else if totalSteps > 0 {
            stepProgressRing
        } else {
            indeterminateProgressRing
        }
    }

    // MARK: - Mode 1: Waiting for user approval (Amber radar circle)
    private var approvalPulseRing: some View {
        let t = phase.truncatingRemainder(dividingBy: 3600.0)
        let wave = (t * 0.9).truncatingRemainder(dividingBy: 1.0)
        let pulseScale = 0.92 + 0.38 * wave
        let pulseOpacity = max(0, 1.0 - wave) * 0.55
        let iconBreath = 0.78 + 0.22 * (0.5 + 0.5 * sin(t * 4.0))

        return ZStack {
            Circle()
                .stroke(amber.opacity(pulseOpacity), lineWidth: 1.6)
                .frame(width: 21, height: 21)
                .scaleEffect(pulseScale)

            Circle()
                .fill(amber.opacity(0.16))
                .frame(width: 21, height: 21)

            Circle()
                .stroke(amber.opacity(0.85), lineWidth: 1.8)
                .frame(width: 21, height: 21)
                .shadow(color: amber.opacity(0.65), radius: 3.5)

            Image(systemName: "hand.raised.fill")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(amber)
                .opacity(iconBreath)
        }
        .frame(width: 24, height: 24)
    }

    // MARK: - Mode 2: Determinate Step Progress Circle + Step Counter (e.g. 2/5)
    private var stepProgressRing: some View {
        let t = phase.truncatingRemainder(dividingBy: 3600.0)
        let clampedTotal = max(1, totalSteps)
        let clampedDone = min(max(0, doneSteps), clampedTotal)
        let ringSize: CGFloat = 19

        // Smooth visual progress: completed steps + animated breathing fill on the active step
        let rawProgress: Double = {
            if clampedDone >= clampedTotal { return 1.0 }
            let base = Double(clampedDone) / Double(clampedTotal)
            let activeBoost = hasInProgressStep ? (0.42 + 0.16 * sin(t * 3.4)) : (0.20 + 0.10 * sin(t * 2.8))
            return min(0.95, max(0.16, base + activeBoost / Double(clampedTotal)))
        }()

        let tipAngle = -Double.pi / 2.0 + 2.0 * Double.pi * rawProgress
        let radius = ringSize / 2.0
        let tipX = cos(tipAngle) * radius
        let tipY = sin(tipAngle) * radius
        let spinDeg = (t * 110.0).truncatingRemainder(dividingBy: 360.0)
        let glowBreath = 0.45 + 0.30 * (0.5 + 0.5 * sin(t * 3.4))

        // Subtle orbiting radar pulse traveling around the track so the ring always feels alive
        let orbitDeg = (t * 210.0).truncatingRemainder(dividingBy: 360.0)

        return HStack(spacing: 4.5) {
            ZStack {
                // Soft luminous rotating outer aura
                Circle()
                    .trim(from: 0, to: rawProgress)
                    .stroke(
                        AngularGradient(
                            colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(360)
                        ),
                        style: StrokeStyle(lineWidth: 4.2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .blur(radius: 2.8)
                    .opacity(glowBreath)

                // Dark translucent track
                Circle()
                    .stroke(Color.white.opacity(0.15), lineWidth: 2.3)

                // Subtle rotating shimmer highlight gliding along the track
                Circle()
                    .trim(from: 0, to: 0.22)
                    .stroke(
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.45), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(orbitDeg - 90))

                // Crisp 4-color active progress arc (color spectrum smoothly rotates inside the arc)
                AngularGradient(
                    colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                    center: .center
                )
                .rotationEffect(.degrees(spinDeg))
                .mask(
                    Circle()
                        .trim(from: 0, to: rawProgress)
                        .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                )

                // Bright orbiting light spark riding at the progress tip
                Circle()
                    .fill(Color.white)
                    .frame(width: 3.6, height: 3.6)
                    .shadow(color: gBlue.opacity(0.95), radius: 3.2)
                    .offset(x: tipX, y: tipY)
            }
            .frame(width: ringSize, height: ringSize)

            Text("\(clampedDone)/\(clampedTotal)")
                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .fixedSize()
        }
    }

    // MARK: - Mode 3: Indeterminate Luminous Orbiting Comet Circle (when no steps are defined)
    private var indeterminateProgressRing: some View {
        let t = phase.truncatingRemainder(dividingBy: 3600.0)
        let ringSize: CGFloat = 21
        let radius = ringSize / 2.0
        // Smooth breathing arc length (28% -> 64%) while continuously orbiting
        let arcSpan = 0.46 + 0.18 * sin(t * 2.3)
        let orbitDeg = (t * 200.0).truncatingRemainder(dividingBy: 360.0)
        let colorSpinDeg = (t * 90.0).truncatingRemainder(dividingBy: 360.0)
        let tipAngle = (orbitDeg - 90.0 + arcSpan * 360.0) * Double.pi / 180.0
        let tipX = cos(tipAngle) * radius
        let tipY = sin(tipAngle) * radius
        let auraBreath = 0.40 + 0.26 * (0.5 + 0.5 * sin(t * 3.0))
        let coreScale = 0.76 + 0.30 * (0.5 + 0.5 * sin(t * 3.8))

        return ZStack {
            // Soft luminous ambient glow ring
            AngularGradient(
                colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                center: .center
            )
            .rotationEffect(.degrees(colorSpinDeg))
            .mask(
                Circle()
                    .trim(from: 0, to: arcSpan)
                    .stroke(style: StrokeStyle(lineWidth: 4.8, lineCap: .round))
                    .rotationEffect(.degrees(orbitDeg - 90))
            )
            .blur(radius: 3.2)
            .opacity(auraBreath)

            // Subtle translucent circular track
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 2.2)

            // Crisp 4-color comet progress arc (fades smoothly at tail, vivid at head)
            Circle()
                .trim(from: 0, to: arcSpan)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(stops: [
                            .init(color: gBlue.opacity(0.06), location: 0.0),
                            .init(color: gGreen.opacity(0.75), location: 0.22),
                            .init(color: gYellow.opacity(0.92), location: 0.42),
                            .init(color: gRed, location: 0.58),
                            .init(color: gBlue, location: 0.74),
                            .init(color: gBlue.opacity(0.06), location: 1.0)
                        ]),
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(orbitDeg - 90))

            // Glowing white-hot comet head riding on the leading tip
            Circle()
                .fill(Color.white)
                .frame(width: 3.8, height: 3.8)
                .shadow(color: gBlue.opacity(0.95), radius: 3.4)
                .offset(x: tipX, y: tipY)

            // Breathing luminous inner core dot
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.90), gBlue.opacity(0.45), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 4.5
                    )
                )
                .frame(width: 6.5, height: 6.5)
                .scaleEffect(coreScale)
        }
        .frame(width: ringSize, height: ringSize)
    }
}

/// Compact Live Activity Notch Ears flanking the physical MacBook camera notch while Antigravity or Focus Timer is active.
struct GoogleNotchLiveActivityView: View {
    @ObservedObject var agyMonitor: AntigravityMonitor
    @ObservedObject var agyChat: AntigravityChatService
    @ObservedObject var focusTimer: FocusTimerManager
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let isPreviewing: Bool
    let previewStartedAt: Date?

    private var isAgyActive: Bool {
        agyMonitor.isActivelyWorking || agyChat.isStreaming || isPreviewing
    }

    private var isNeedsApproval: Bool {
        agyMonitor.overallState == .needsApproval
    }

    private var liveSteps: [AgyStepItem] {
        // Only treat steps as active step progress if the current running task has incomplete steps.
        // If all steps are already "done" (e.g. leftover 3/3 from the previous turn), fall back to the
        // animated indeterminate comet progress ring so it never freezes on stale completed steps!
        if let session = agyMonitor.primarySession, !session.steps.isEmpty {
            let hasIncomplete = session.steps.contains { !$0.isDone }
            if hasIncomplete {
                return session.steps
            }
        }
        return []
    }

    var body: some View {
        let agyActive = isAgyActive
        let steps = liveSteps
        let realDone = steps.filter(\.isDone).count
        let realTotal = steps.count
        let realInProgress = steps.contains(where: \.isInProgress)

        TimelineView(.animation(minimumInterval: agyActive ? (1.0 / 30.0) : 0.5)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate

            // During manual preview, demonstrate both indeterminate comet progress circle (0-2.2s) and active step progress (1/4 -> 3/4)
            let effectiveSteps: (done: Int, total: Int, inProgress: Bool) = {
                if isPreviewing && realTotal == 0 {
                    let elapsed = max(0, context.date.timeIntervalSince(previewStartedAt ?? context.date))
                    if elapsed < 2.2 {
                        return (0, 0, true)
                    } else {
                        let stepDone = min(3, max(1, Int((elapsed - 2.2) / 1.0) + 1))
                        return (stepDone, 4, true)
                    }
                }
                return (realDone, realTotal, realInProgress)
            }()

            HStack(spacing: 0) {
                // Left ear: 4-color Gemini sparkle logo (if AGY active) OR glowing timer icon
                HStack {
                    if agyActive {
                        GeminiSparkleLogoView(phase: phase, size: 17, animated: true)
                    } else {
                        Image(systemName: focusTimer.isPaused ? "pause.circle.fill" : "timer")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(focusTimer.isPaused ? Color(red: 1.0, green: 0.76, blue: 0.25) : Color(red: 0.34, green: 0.86, blue: 1.0))
                            .shadow(color: (focusTimer.isPaused ? Color(red: 1.0, green: 0.76, blue: 0.25) : Color(red: 0.34, green: 0.86, blue: 1.0)).opacity(0.6), radius: 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.leading, 8)

                // Center physical notch cutout
                Spacer()
                    .frame(width: notchWidth)

                // Right ear: Luminous Circular Progress Ring (steps if available, else comet progress ring) OR Focus Timer countdown
                HStack {
                    if agyActive {
                        AgyProgressRingView(
                            phase: phase,
                            isNeedsApproval: isNeedsApproval,
                            doneSteps: effectiveSteps.done,
                            totalSteps: effectiveSteps.total,
                            hasInProgressStep: effectiveSteps.inProgress
                        )
                    } else if focusTimer.isActive {
                        Text(focusTimer.formattedRemaining)
                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(focusTimer.isPaused ? Color(red: 1.0, green: 0.78, blue: 0.32) : Color.white.opacity(0.92))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.trailing, 8)
            }
            .frame(height: max(notchHeight, 34))
        }
    }
}
