import SwiftUI

/// Custom plump 4-pointed Gemini star silhouette with softly rounded tips,
/// blending the iconic Gemini sparkle with a cute floating zero-gravity spirit.
private struct GeminiPetBodyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.5
        let ry = rect.height * 0.5
        let pinch: CGFloat = 0.44
        let tipRound: CGFloat = 0.14

        var p = Path()
        p.move(to: CGPoint(x: cx - rx * tipRound, y: cy - ry * (1.0 - tipRound * 0.4)))
        p.addQuadCurve(
            to: CGPoint(x: cx + rx * tipRound, y: cy - ry * (1.0 - tipRound * 0.4)),
            control: CGPoint(x: cx, y: cy - ry * 1.06)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx + rx * (1.0 - tipRound * 0.4), y: cy - ry * tipRound),
            control: CGPoint(x: cx + rx * pinch, y: cy - ry * pinch)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx + rx * (1.0 - tipRound * 0.4), y: cy + ry * tipRound),
            control: CGPoint(x: cx + rx * 1.06, y: cy)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx + rx * tipRound, y: cy + ry * (1.0 - tipRound * 0.4)),
            control: CGPoint(x: cx + rx * pinch, y: cy + ry * pinch)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx - rx * tipRound, y: cy + ry * (1.0 - tipRound * 0.4)),
            control: CGPoint(x: cx, y: cy + ry * 1.06)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx - rx * (1.0 - tipRound * 0.4), y: cy + ry * tipRound),
            control: CGPoint(x: cx - rx * pinch, y: cy + ry * pinch)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx - rx * (1.0 - tipRound * 0.4), y: cy - ry * tipRound),
            control: CGPoint(x: cx - rx * 1.06, y: cy)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx - rx * tipRound, y: cy - ry * (1.0 - tipRound * 0.4)),
            control: CGPoint(x: cx - rx * pinch, y: cy - ry * pinch)
        )
        p.closeSubpath()
        return p
    }
}

/// Persistent lightweight usage stats & autonomous patrol controller for Gemi.
@MainActor
private final class AntigravityPetController: ObservableObject {
    @Published var posX: CGFloat = 12
    @Published var facingRight: Bool = true
    @Published var isBonkingNotch: Bool = false
    @Published var isHovered: Bool = false
    @Published var petSpinCount: Int = 0
    @Published var petBounce: Bool = false
    @Published var speechText: String? = nil

    private var trackWidth: CGFloat = 140
    private let petWidth: CGFloat = 32
    private var velocityX: CGFloat = 18.0 // pts/sec
    private var pauseUntil: Date = .distantPast
    private var nextAmbientChatAt: Date = Date().addingTimeInterval(4.5)
    private var lastFrameDate: Date = Date()
    private var moveTimer: Timer?
    private var speechHideTask: Task<Void, Never>?
    private var ambientIndex: Int = 0

    private let totalUsesKey = "com.dwh.NotchIsland.petTotalUses"
    private let todayUsesKey = "com.dwh.NotchIsland.petTodayUses"
    private let todayDateKey = "com.dwh.NotchIsland.petTodayDate"

    private(set) var totalUses: Int = 0
    private(set) var todayUses: Int = 0

    init() {
        loadStats()
    }

    func updateTrackWidth(_ width: CGFloat) {
        let clamped = max(petWidth + 8, width)
        trackWidth = clamped
        let maxX = max(2, clamped - petWidth - 2)
        if posX > maxX {
            posX = maxX
        }
    }

    func setVisible(_ visible: Bool, appVersion: String) {
        if visible {
            incrementUsageCount()
            lastFrameDate = Date()
            // Greet briefly on occasional opens (or first open)
            if todayUses == 1 || todayUses % 5 == 0 {
                showSpeech(makeAmbientMessage(appVersion: appVersion), duration: 3.2)
                nextAmbientChatAt = Date().addingTimeInterval(11.0)
            } else {
                nextAmbientChatAt = Date().addingTimeInterval(Double.random(in: 5.5...9.0))
            }
            startPatrolTimer(appVersion: appVersion)
        } else {
            stopPatrolTimer()
        }
    }

    func triggerPetTap(appVersion: String) {
        petSpinCount += 1
        pauseUntil = Date().addingTimeInterval(1.4)
        withAnimation(.spring(response: 0.22, dampingFraction: 0.52)) {
            petBounce = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) { [weak self] in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                self?.petBounce = false
            }
        }

        let msg = makeInteractiveMessage(appVersion: appVersion)
        showSpeech(msg, duration: 2.8)
        nextAmbientChatAt = Date().addingTimeInterval(Double.random(in: 9.0...14.0))
    }

    func stop() {
        stopPatrolTimer()
        speechHideTask?.cancel()
        speechHideTask = nil
    }

    // MARK: - Autonomous Patrol & Notch Collision
    private func startPatrolTimer(appVersion: String) {
        stopPatrolTimer()
        lastFrameDate = Date()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepPatrol(appVersion: appVersion)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        moveTimer = timer
    }

    private func stopPatrolTimer() {
        moveTimer?.invalidate()
        moveTimer = nil
    }

    private func stepPatrol(appVersion: String) {
        let now = Date()
        let dt = CGFloat(min(0.05, max(0.005, now.timeIntervalSince(lastFrameDate))))
        lastFrameDate = now

        // Periodic ambient bubble while expanded
        if speechText == nil && now >= nextAmbientChatAt {
            showSpeech(makeAmbientMessage(appVersion: appVersion), duration: 3.4)
            nextAmbientChatAt = now.addingTimeInterval(Double.random(in: 9.5...15.0))
        }

        // Pause movement while hovered, bonking, or resting briefly
        guard !isHovered, !isBonkingNotch, now >= pauseUntil else { return }

        let minX: CGFloat = 2
        let maxX: CGFloat = max(minX, trackWidth - petWidth - 2)
        guard maxX > minX + 4 else { return }

        let speed: CGFloat = velocityX
        var nextX = posX + speed * dt

        if nextX >= maxX {
            // Hit the MacBook physical notch wall!
            nextX = maxX
            posX = nextX
            triggerNotchBonk()
            return
        } else if nextX <= minX {
            // Reached the left edge -> gently turn right after a short rest
            nextX = minX
            posX = nextX
            velocityX = CGFloat.random(in: 15.0...22.0)
            facingRight = true
            pauseUntil = now.addingTimeInterval(Double.random(in: 1.0...2.2))
            return
        }

        posX = nextX
        facingRight = velocityX >= 0

        // Occasional relaxed mid-track pause (~0.5% chance per frame)
        if Double.random(in: 0..<1) < 0.0035 {
            pauseUntil = now.addingTimeInterval(Double.random(in: 1.2...2.6))
            // Sometimes change pace slightly
            let dir: CGFloat = velocityX >= 0 ? 1 : -1
            velocityX = dir * CGFloat.random(in: 14.0...22.0)
        }
    }

    private func triggerNotchBonk() {
        isBonkingNotch = true
        velocityX = -CGFloat.random(in: 16.0...23.0)

        // Show a playful notch-bonk message ~45% of the time if not already talking
        if speechText == nil && Double.random(in: 0..<1) < 0.45 {
            let bonkPhrases = ["咚！撞到刘海啦", "刘海挡路啦~", "过不去 ✦", "前面是刘海!"]
            showSpeech(bonkPhrases.randomElement() ?? "撞到刘海啦", duration: 2.2)
            nextAmbientChatAt = Date().addingTimeInterval(Double.random(in: 8.0...13.0))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self else { return }
            self.isBonkingNotch = false
            self.facingRight = false
            self.pauseUntil = Date().addingTimeInterval(0.35)
        }
    }

    // MARK: - Speech & Stats
    private func showSpeech(_ text: String, duration: TimeInterval) {
        speechText = text
        speechHideTask?.cancel()
        speechHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.speechText = nil
        }
    }

    private func makeAmbientMessage(appVersion: String) -> String {
        ambientIndex += 1
        let hour = Calendar.current.component(.hour, from: Date())
        let timeStr = Self.timeFormatter.string(from: Date())

        let carePhrase: String = {
            switch hour {
            case 6..<11: return "早安，今天加油 ☀️"
            case 11..<14: return "中午记得吃饭呀 🍱"
            case 14..<18: return "下午辛苦啦，喝口水 💧"
            case 18..<22: return "忙一天辛苦啦 🌙"
            default: return "夜深啦早点休息 ✦"
            }
        }()

        let pool: [String] = [
            "现在 \(timeStr) 啦 ⏰",
            "v\(appVersion) 运行中 ✦",
            "今天第 \(todayUses) 次见面~",
            "已陪伴 \(totalUses) 次 ✨",
            carePhrase,
            "工作辛苦啦 ✦"
        ]
        return pool[ambientIndex % pool.count]
    }

    private func makeInteractiveMessage(appVersion: String) -> String {
        let timeStr = Self.timeFormatter.string(from: Date())
        let pool: [String] = [
            "反重力充能 ✦",
            "摸摸头 ✨",
            "已陪你 \(totalUses) 次啦",
            "现在 \(timeStr) · 辛苦啦",
            "v\(appVersion) 能量满格",
            "飘起来啦~",
            "今天也要丝滑!"
        ]
        return pool[petSpinCount % pool.count]
    }

    private func loadStats() {
        totalUses = UserDefaults.standard.integer(forKey: totalUsesKey)
        let todayStr = Self.dayFormatter.string(from: Date())
        if UserDefaults.standard.string(forKey: todayDateKey) == todayStr {
            todayUses = UserDefaults.standard.integer(forKey: todayUsesKey)
        } else {
            todayUses = 0
        }
    }

    private func incrementUsageCount() {
        let todayStr = Self.dayFormatter.string(from: Date())
        if UserDefaults.standard.string(forKey: todayDateKey) != todayStr {
            todayUses = 0
            UserDefaults.standard.set(todayStr, forKey: todayDateKey)
        }
        totalUses += 1
        todayUses += 1
        UserDefaults.standard.set(totalUses, forKey: totalUsesKey)
        UserDefaults.standard.set(todayUses, forKey: todayUsesKey)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()
}

/// Interactive zero-gravity Gemini × Antigravity desktop pet ("星灵 Gemi")
/// that patrols left & right in the top-left ear, bounces off the MacBook notch,
/// and sends live ambient messages (version, usage count, time, care phrases).
struct AntigravityPetView: View {
    @ObservedObject var agyMonitor: AntigravityMonitor
    @ObservedObject var agyChat: AntigravityChatService
    let appVersion: String
    let isVisible: Bool

    @StateObject private var controller = AntigravityPetController()

    private enum PetMood {
        case idle
        case working
        case approval
        case bonked
        case happy
    }

    private var isWorking: Bool {
        agyMonitor.isActivelyWorking || agyChat.isStreaming
    }

    private var currentMood: PetMood {
        if controller.isBonkingNotch { return .bonked }
        if controller.petBounce || controller.isHovered { return .happy }
        if agyMonitor.overallState == .needsApproval { return .approval }
        if isWorking { return .working }
        return .idle
    }

    private var activeSpeechBubble: String? {
        if let speech = controller.speechText { return speech }
        if agyMonitor.overallState == .needsApproval { return "等你确认 ✦" }
        if isWorking { return "失重思考中…" }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            let availableWidth = max(40, geo.size.width)
            let petSize: CGFloat = 32
            let placeBubbleOnLeft = controller.posX > (availableWidth * 0.46)

            ZStack(alignment: .leading) {
                // Autonomous patrolling pet
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isVisible)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    petSprite(time: t)
                }
                .frame(width: petSize, height: 30)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                        controller.isHovered = hovering
                    }
                }
                .onTapGesture {
                    controller.triggerPetTap(appVersion: appVersion)
                }
                .offset(x: controller.posX)
                .help("反重力星灵 Gemi · 点我摸摸头")

                // Smart speech bubble that flips side so it never collides with the Mac notch
                if let bubble = activeSpeechBubble {
                    speechBubbleView(bubble)
                        .frame(maxWidth: max(76, availableWidth - petSize - 10), alignment: placeBubbleOnLeft ? .trailing : .leading)
                        .offset(
                            x: placeBubbleOnLeft
                                ? max(0, controller.posX - min(116, max(76, availableWidth - petSize - 10)) - 4)
                                : min(availableWidth - 80, controller.posX + petSize + 4)
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .frame(width: availableWidth, height: geo.size.height, alignment: .leading)
            .onAppear {
                controller.updateTrackWidth(availableWidth)
                controller.setVisible(isVisible, appVersion: appVersion)
            }
            .onChange(of: geo.size.width) { _, newWidth in
                controller.updateTrackWidth(newWidth)
            }
            .onChange(of: isVisible) { _, visible in
                controller.setVisible(visible, appVersion: appVersion)
            }
            .onDisappear {
                controller.stop()
            }
        }
        .frame(height: 30)
        .animation(.spring(response: 0.26, dampingFraction: 0.8), value: activeSpeechBubble)
    }

    private func speechBubbleView(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium, design: .rounded))
            .foregroundStyle(
                agyMonitor.overallState == .needsApproval
                    ? IslandTheme.amber
                    : .white.opacity(0.86)
            )
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule()
                    .fill(
                        agyMonitor.overallState == .needsApproval
                            ? IslandTheme.amber.opacity(0.16)
                            : Color.white.opacity(0.085)
                    )
                    .overlay(
                        Capsule()
                            .stroke(
                                agyMonitor.overallState == .needsApproval
                                    ? IslandTheme.amber.opacity(0.35)
                                    : Color.white.opacity(0.13),
                                lineWidth: 0.5
                            )
                    )
            )
    }

    @ViewBuilder
    private func petSprite(time t: TimeInterval) -> some View {
        let floatSpeed: Double = isWorking ? 4.4 : 2.3
        let floatAmp: CGFloat = isWorking ? 2.5 : 1.8
        let yFloat = CGFloat(sin(t * floatSpeed)) * floatAmp
            - (controller.isHovered ? 1.4 : 0)
            - (controller.petBounce ? 3.4 : 0)

        let moveLean: Double = controller.isBonkingNotch ? -10.0 : (controller.facingRight ? 4.5 : -4.5)
        let tiltDeg = sin(t * 1.4) * (isWorking ? 6.0 : 3.5) + moveLean

        let blinkCycle = t.truncatingRemainder(dividingBy: 3.6)
        let isBlinking = (blinkCycle > 3.44 && blinkCycle < 3.58)
        let orbitAngle = t * (isWorking ? 3.6 : 1.45)

        // Cute horizontal squish when bonking into the MacBook notch wall
        let squishX: CGFloat = controller.isBonkingNotch ? 0.82 : 1.0
        let squishY: CGFloat = controller.isBonkingNotch ? 1.14 : 1.0

        ZStack {
            Circle()
                .fill(auraColor.opacity(isWorking || controller.isHovered ? 0.36 : 0.20))
                .frame(width: 24, height: 24)
                .blur(radius: 6)
                .offset(y: yFloat * 0.5)

            Ellipse()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.26, green: 0.52, blue: 0.96).opacity(0.65),
                            Color(red: 0.68, green: 0.45, blue: 0.98).opacity(0.45),
                            Color(red: 0.93, green: 0.42, blue: 0.58).opacity(0.55)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 0.9
                )
                .frame(width: 27, height: 7.5)
                .rotationEffect(.degrees(-14 + sin(t * 1.1) * 4))
                .offset(y: yFloat + 5.5)

            ForEach(0..<3, id: \.self) { idx in
                let a = orbitAngle + Double(idx) * (2.0 * .pi / 3.0)
                let ox = CGFloat(cos(a)) * 13.0
                let oy = CGFloat(sin(a)) * 4.3 + yFloat + 1.5
                let scale = 0.72 + 0.28 * CGFloat(sin(a))
                Circle()
                    .fill(orbitParticleColor(idx))
                    .frame(width: idx == 0 ? 3.0 : 2.3, height: idx == 0 ? 3.0 : 2.3)
                    .scaleEffect(scale)
                    .opacity(Double(0.45 + 0.55 * max(0, sin(a) + 0.5)))
                    .offset(x: ox, y: oy)
            }

            ZStack {
                GeminiPetBodyShape()
                    .fill(bodyGradient(time: t))
                    .overlay(
                        GeminiPetBodyShape()
                            .stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.55), .white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .shadow(color: auraColor.opacity(0.55), radius: 3.5, x: 0, y: 1)

                petFace(isBlinking: isBlinking)
            }
            .frame(width: 22, height: 22)
            .scaleEffect(x: squishX, y: squishY)
            .animation(.spring(response: 0.16, dampingFraction: 0.5), value: controller.isBonkingNotch)
            .rotationEffect(.degrees(tiltDeg + Double(controller.petSpinCount) * 360.0))
            .animation(.spring(response: 0.46, dampingFraction: 0.62), value: controller.petSpinCount)
            .offset(y: yFloat)

            if controller.petBounce || controller.isBonkingNotch {
                ForEach(0..<4, id: \.self) { idx in
                    let angle = Double(idx) * (.pi / 2.0) + .pi / 4.0
                    Image(systemName: "sparkle")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(orbitParticleColor(idx))
                        .offset(
                            x: CGFloat(cos(angle)) * 13,
                            y: CGFloat(sin(angle)) * 11 + yFloat
                        )
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    @ViewBuilder
    private func petFace(isBlinking: Bool) -> some View {
        let lookOffsetX: CGFloat = controller.isBonkingNotch ? 0 : (controller.facingRight ? 1.1 : -1.1)

        VStack(spacing: 1.5) {
            HStack(spacing: 4.5) {
                eyeView(isBlinking: isBlinking)
                eyeView(isBlinking: isBlinking)
            }

            if currentMood == .happy {
                HStack(spacing: 8.5) {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.56, blue: 0.72).opacity(0.85))
                        .frame(width: 2.4, height: 2.4)
                    Circle()
                        .fill(Color(red: 1.0, green: 0.56, blue: 0.72).opacity(0.85))
                        .frame(width: 2.4, height: 2.4)
                }
                .offset(y: -0.5)
            }
        }
        .offset(x: lookOffsetX, y: 0.5)
    }

    @ViewBuilder
    private func eyeView(isBlinking: Bool) -> some View {
        switch currentMood {
        case .happy:
            Path { p in
                p.move(to: CGPoint(x: 0, y: 2.6))
                p.addQuadCurve(to: CGPoint(x: 3.6, y: 2.6), control: CGPoint(x: 1.8, y: -0.4))
            }
            .stroke(Color(red: 0.08, green: 0.09, blue: 0.16), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
            .frame(width: 3.6, height: 3.0)

        case .bonked:
            // Cute "> <" or surprised "o o" bonked eyes
            Circle()
                .stroke(Color(red: 0.08, green: 0.09, blue: 0.16), lineWidth: 1.2)
                .frame(width: 3.2, height: 3.2)

        case .approval:
            ZStack {
                Circle()
                    .fill(Color(red: 0.10, green: 0.08, blue: 0.14))
                    .frame(width: 3.3, height: 3.3)
                Circle()
                    .fill(.white)
                    .frame(width: 1.2, height: 1.2)
                    .offset(x: -0.5, y: -0.6)
            }

        case .idle, .working:
            if isBlinking {
                Capsule()
                    .fill(Color(red: 0.08, green: 0.09, blue: 0.16))
                    .frame(width: 3.4, height: 1.0)
            } else {
                ZStack {
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.16))
                        .frame(width: 2.6, height: 3.4)
                    Circle()
                        .fill(.white.opacity(0.95))
                        .frame(width: 1.05, height: 1.05)
                        .offset(x: -0.35, y: -0.75)
                }
            }
        }
    }

    private var auraColor: Color {
        switch currentMood {
        case .approval: return IslandTheme.amber
        case .bonked: return Color(red: 0.98, green: 0.56, blue: 0.68)
        case .working: return IslandTheme.gBlue
        case .happy: return Color(red: 0.72, green: 0.48, blue: 0.98)
        case .idle: return Color(red: 0.42, green: 0.56, blue: 0.98)
        }
    }

    private func bodyGradient(time t: TimeInterval) -> LinearGradient {
        switch currentMood {
        case .approval:
            return LinearGradient(
                colors: [
                    Color(red: 1.00, green: 0.82, blue: 0.36),
                    Color(red: 0.98, green: 0.62, blue: 0.24)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            let shift = 0.5 + 0.5 * sin(t * 0.9)
            return LinearGradient(
                colors: [
                    Color(red: 0.36 + 0.14 * shift, green: 0.62, blue: 1.00),
                    Color(red: 0.64, green: 0.48 + 0.10 * shift, blue: 0.98),
                    Color(red: 0.94, green: 0.47, blue: 0.66)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private func orbitParticleColor(_ index: Int) -> Color {
        switch index % 4 {
        case 0: return IslandTheme.gBlue
        case 1: return IslandTheme.gRed
        case 2: return IslandTheme.gYellow
        default: return IslandTheme.gGreen
        }
    }
}
