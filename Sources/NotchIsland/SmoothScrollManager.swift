import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

enum SmoothScrollPreset: String, CaseIterable, Identifiable, Sendable {
    case gentle = "gentle"
    case standard = "standard"
    case fast = "fast"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gentle: return "细腻"
        case .standard: return "标准"
        case .fast: return "极速"
        }
    }

    /// Drive-phase pixel distance for a single slow wheel click (before momentum coast).
    var minSens: Double {
        switch self {
        case .gentle: return 42.0
        case .standard: return 66.0
        case .fast: return 96.0
        }
    }

    /// Drive-phase pixel distance per tick at rapid spin speed (before fast-scroll streak bonus).
    var maxSens: Double {
        switch self {
        case .gentle: return 96.0
        case .standard: return 155.0
        case .fast: return 215.0
        }
    }

    /// Duration (seconds) of the smooth drive phase per wheel tick.
    var baseDriveDuration: Double {
        switch self {
        case .gentle: return 0.15
        case .standard: return 0.21
        case .fast: return 0.24
        }
    }

    /// Apple Trackpad / Mac Mouse Fix sub-linear drag exponent (dv/dt = -c * |v|^alpha).
    /// 0.70 matches real macOS Trackpad inertia: glides smoothly and finishes cleanly in finite time.
    var dragExponent: Double {
        switch self {
        case .gentle: return 0.78
        case .standard: return 0.70
        case .fast: return 0.70
        }
    }

    /// Drag deceleration coefficient (higher = shorter coast, lower = longer trackpad glide).
    var dragCoefficient: Double {
        switch self {
        case .gentle: return 38.0
        case .standard: return 30.0
        case .fast: return 24.0
        }
    }

    /// Speed (px/s) below which momentum cleanly terminates.
    var stopSpeed: Double {
        switch self {
        case .gentle: return 22.0
        case .standard: return 14.0
        case .fast: return 12.0
        }
    }
}

private struct SmoothScrollConfig: Sendable {
    var preset: SmoothScrollPreset = .standard
    var reverseDirection: Bool = false
    var shiftHorizontalScroll: Bool = true
    var excludedBundleIDs: Set<String> = []
    var frontmostBundleID: String? = nil
    var refreshHz: Double = 120.0
}

/// High-frequency, thread-safe mouse wheel interpolator modeled after Apple Trackpad &
/// Mac Mouse Fix's two-phase motion (smooth velocity-blended drive + sub-linear `|v|^0.7`
/// momentum drag + native macOS Trackpad gesture/momentum phases for elastic rubber-banding).
private final class SmoothScrollEngine: @unchecked Sendable {
    /// Magic userData tag attached to synthetic events we emit so our own tap ignores them.
    static let syntheticEventTag: Int64 = 0x4E49_5353 // "NISS"

    // CGScrollPhase / CGMomentumScrollPhase raw values
    private static let phaseNone: Int64 = 0
    private static let phaseBegan: Int64 = 1
    private static let phaseChanged: Int64 = 2
    private static let phaseEnded: Int64 = 4
    private static let momentumNone: Int64 = 0
    private static let momentumBegin: Int64 = 1
    private static let momentumContinue: Int64 = 2
    private static let momentumEnd: Int64 = 3

    private enum MotionPhase {
        case idle
        case driving
        case momentum
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: EngineState())
    private let tickQueue = DispatchQueue(label: "com.dwh.NotchIsland.smoothScroll.tick", qos: .userInteractive)

    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tickTimer: DispatchSourceTimer?

    private struct EngineState {
        var config = SmoothScrollConfig()
        var isRunning = false

        var motionPhase: MotionPhase = .idle
        var gestureActive: Bool = false
        var momentumActive: Bool = false
        var useGesturePhases: Bool = true

        // Drive phase accumulator
        var driveRemX: Double = 0
        var driveRemY: Double = 0
        var driveTimeLeft: Double = 0

        // Continuous velocity (px/s) carried seamlessly from drive -> Apple Trackpad momentum drag
        var velX: Double = 0
        var velY: Double = 0

        // Sub-pixel fractional carry-over for pixel-perfect 120Hz emission
        var fracX: Double = 0
        var fracY: Double = 0

        // Input timing & acceleration tracking
        var lastTickTime: Double = 0
        var lastInputTime: Double = 0
        var smoothedInputDt: Double = 0.25
        var consecutiveFastTicks: Int = 0
        var lastInputSignY: Int = 0
        var lastInputSignX: Int = 0
        var clearShiftOnEmit: Bool = false
    }

    func setConfig(_ config: SmoothScrollConfig) {
        stateLock.withLock { state in
            state.config = config
        }
    }

    @discardableResult
    func start() -> Bool {
        let alreadyRunning = stateLock.withLock { $0.isRunning }
        if alreadyRunning { return true }

        let semaphore = DispatchSemaphore(value: 0)

        let thread = Thread { [weak self] in
            guard let self else {
                semaphore.signal()
                return
            }

            let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { proxy, type, event, refcon in
                    guard let refcon else { return Unmanaged.passUnretained(event) }
                    let engine = Unmanaged<SmoothScrollEngine>.fromOpaque(refcon).takeUnretainedValue()
                    return engine.handleTapEvent(proxy: proxy, type: type, event: event)
                },
                userInfo: userInfo
            ) else {
                semaphore.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.eventTap = tap
            self.runLoopSource = source
            self.tapRunLoop = rl

            self.stateLock.withLock { state in
                state.isRunning = true
                Self.resetMotion(&state)
            }

            semaphore.signal()

            CFRunLoopRun()

            // Cleanup on thread exit
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source {
                CFRunLoopRemoveSource(rl, source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            self.eventTap = nil
            self.runLoopSource = nil
            self.tapRunLoop = nil
        }

        thread.name = "com.dwh.NotchIsland.smoothScroll.tap"
        thread.qualityOfService = .userInteractive
        self.tapThread = thread
        thread.start()

        _ = semaphore.wait(timeout: .now() + 1.5)
        let startedOK = stateLock.withLock { $0.isRunning }
        if !startedOK {
            self.tapThread = nil
        }
        return startedOK
    }

    func stop() {
        stopTickTimer()
        let closeInfo: (gesture: Bool, momentum: Bool) = stateLock.withLock { state in
            let info = (state.gestureActive, state.momentumActive)
            state.isRunning = false
            Self.resetMotion(&state)
            return info
        }
        if closeInfo.gesture {
            emitContinuousScroll(intX: 0, intY: 0, scrollPhase: Self.phaseEnded, momentumPhase: Self.momentumNone, clearShift: false)
        }
        if closeInfo.momentum {
            emitContinuousScroll(intX: 0, intY: 0, scrollPhase: Self.phaseNone, momentumPhase: Self.momentumEnd, clearShift: false)
        }
        if let rl = tapRunLoop {
            CFRunLoopStop(rl)
        }
        tapThread = nil
    }

    private static func resetMotion(_ state: inout EngineState) {
        state.motionPhase = .idle
        state.gestureActive = false
        state.momentumActive = false
        state.driveRemX = 0
        state.driveRemY = 0
        state.driveTimeLeft = 0
        state.velX = 0
        state.velY = 0
        state.fracX = 0
        state.fracY = 0
        state.consecutiveFastTicks = 0
    }

    // MARK: - CGEventTap Callback (runs on dedicated tapThread)
    private func handleTapEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .scrollWheel else {
            return Unmanaged.passUnretained(event)
        }

        // 1. Always pass through our own synthetic smooth events
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        // 2. Always pass through native continuous scroll devices (Apple Trackpad, Magic Mouse)
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        if isContinuous || scrollPhase != 0 || momentumPhase != 0 {
            return Unmanaged.passUnretained(event)
        }

        // 3. Always pass through zoom / modifier shortcuts (Cmd / Ctrl / Opt)
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            return Unmanaged.passUnretained(event)
        }

        // 4. Normalize each physical wheel detent to ±1 so macOS HID mouse acceleration
        // never causes unpredictable jumps.
        let rawDeltaY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let rawDeltaX = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        let pointDeltaY = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let pointDeltaX = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)

        let rawY = rawDeltaY != 0 ? rawDeltaY : pointDeltaY
        let rawX = rawDeltaX != 0 ? rawDeltaX : pointDeltaX

        let initialDirY: Double = rawY > 0 ? 1.0 : (rawY < 0 ? -1.0 : 0.0)
        let initialDirX: Double = rawX > 0 ? 1.0 : (rawX < 0 ? -1.0 : 0.0)

        if initialDirY == 0 && initialDirX == 0 {
            return Unmanaged.passUnretained(event)
        }

        let now = CFAbsoluteTimeGetCurrent()
        let shiftHeld = flags.contains(.maskShift)

        struct TapDecision {
            var consume: Bool = false
            var closeOldGesture: Bool = false
            var closeOldMomentum: Bool = false
        }

        let decision: TapDecision = stateLock.withLock { state in
            guard state.isRunning else { return TapDecision() }

            if let frontID = state.config.frontmostBundleID,
               state.config.excludedBundleIDs.contains(frontID) {
                return TapDecision()
            }

            var dirY = initialDirY
            var dirX = initialDirX

            if state.config.reverseDirection {
                dirY = -dirY
            }

            var convertedShift = false
            if shiftHeld && state.config.shiftHorizontalScroll && dirX == 0 && dirY != 0 {
                dirX = dirY
                dirY = 0
                convertedShift = true
            }

            let rawInputDt = now - state.lastInputTime
            state.lastInputTime = now

            let signY = dirY > 0 ? 1 : (dirY < 0 ? -1 : 0)
            let signX = dirX > 0 ? 1 : (dirX < 0 ? -1 : 0)
            let sameDirection = (signY != 0 && signY == state.lastInputSignY) ||
                                (signX != 0 && signX == state.lastInputSignX)

            var closeOldGesture = false
            var closeOldMomentum = false

            // Detect direction reversal while moving -> crisp stop & fresh gesture
            let movingOppositeY = signY != 0 && ((state.velY > 8 && signY < 0) || (state.velY < -8 && signY > 0) || (state.driveRemY > 1 && signY < 0) || (state.driveRemY < -1 && signY > 0))
            let movingOppositeX = signX != 0 && ((state.velX > 8 && signX < 0) || (state.velX < -8 && signX > 0) || (state.driveRemX > 1 && signX < 0) || (state.driveRemX < -1 && signX > 0))

            if movingOppositeY || movingOppositeX {
                closeOldGesture = state.gestureActive
                closeOldMomentum = state.momentumActive
                Self.resetMotion(&state)
                state.smoothedInputDt = 0.25
            } else if state.momentumActive {
                // User resumed scrolling during momentum coast: end momentum cleanly and re-enter gesture
                closeOldMomentum = true
                state.momentumActive = false
            }

            // Smooth tick interval (EMA 0.5 like Mac Mouse Fix) to compute ticks/sec
            if sameDirection && rawInputDt < 0.22 {
                let clampedDt = max(0.015, rawInputDt)
                state.smoothedInputDt = state.smoothedInputDt * 0.5 + clampedDt * 0.5
                if rawInputDt < 0.085 {
                    state.consecutiveFastTicks = min(20, state.consecutiveFastTicks + 1)
                } else {
                    state.consecutiveFastTicks = max(0, state.consecutiveFastTicks - 1)
                }
            } else {
                state.smoothedInputDt = 0.25
                state.consecutiveFastTicks = 0
            }

            if signY != 0 { state.lastInputSignY = signY }
            if signX != 0 { state.lastInputSignX = signX }

            // Mac Mouse Fix-style ticks/sec -> sensitivity curve (5..45 ticks/sec)
            let preset = state.config.preset
            let ticksPerSec = 1.0 / max(0.015, state.smoothedInputDt)
            let normSpeed = max(0.0, min(1.0, (ticksPerSec - 5.0) / 40.0))
            var stepPx = preset.minSens + (preset.maxSens - preset.minSens) * normSpeed

            // Gentle fast-scroll bonus only after sustained rapid spinning (6+ ticks)
            if state.consecutiveFastTicks >= 6 {
                let extra = Double(state.consecutiveFastTicks - 5) / 15.0
                stepPx *= (1.0 + 0.75 * min(1.0, extra))
            }

            state.driveRemY = max(-1100.0, min(1100.0, state.driveRemY + dirY * stepPx))
            state.driveRemX = max(-1100.0, min(1100.0, state.driveRemX + dirX * stepPx))

            // Slightly tighten drive duration as user spins faster for snappy responsiveness
            let dynamicDuration = preset.baseDriveDuration * (1.0 - 0.35 * normSpeed)
            state.driveTimeLeft = max(0.085, dynamicDuration)
            state.motionPhase = .driving
            state.clearShiftOnEmit = convertedShift
            // Enable native Trackpad gesture/momentum phases for vertical scrolling (gives native
            // macOS rubber-band bounce), while keeping horizontal phase-free so Safari/Chrome don't
            // accidentally trigger Back/Forward swipe gestures.
            state.useGesturePhases = (abs(dirX) < 0.001)

            return TapDecision(
                consume: true,
                closeOldGesture: closeOldGesture,
                closeOldMomentum: closeOldMomentum
            )
        }

        guard decision.consume else {
            return Unmanaged.passUnretained(event)
        }

        if decision.closeOldGesture {
            emitContinuousScroll(intX: 0, intY: 0, scrollPhase: Self.phaseEnded, momentumPhase: Self.momentumNone, clearShift: false)
        }
        if decision.closeOldMomentum {
            emitContinuousScroll(intX: 0, intY: 0, scrollPhase: Self.phaseNone, momentumPhase: Self.momentumEnd, clearShift: false)
        }

        ensureTickTimerRunning()
        return nil // Consume discrete wheel tick
    }

    // MARK: - 120Hz Two-Phase Trackpad Timer
    private func ensureTickTimerRunning() {
        tickQueue.async { [weak self] in
            guard let self else { return }
            if self.tickTimer != nil { return }

            let hz = self.stateLock.withLock { state -> Double in
                state.lastTickTime = CFAbsoluteTimeGetCurrent()
                return max(60.0, min(144.0, state.config.refreshHz))
            }

            let intervalNs = UInt64((1_000_000_000.0 / hz).rounded())
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.tickQueue)
            timer.schedule(
                deadline: .now(),
                repeating: .nanoseconds(Int(intervalNs)),
                leeway: .microseconds(300)
            )
            timer.setEventHandler { [weak self] in
                self?.performTick()
            }
            self.tickTimer = timer
            timer.resume()
        }
    }

    private func stopTickTimer() {
        tickQueue.async { [weak self] in
            self?.tickTimer?.cancel()
            self?.tickTimer = nil
        }
    }

    private func performTick() {
        let now = CFAbsoluteTimeGetCurrent()

        struct TickAction {
            var endGestureBeforeMomentum: Bool = false
            var emitDelta: Bool = false
            var intX: Int32 = 0
            var intY: Int32 = 0
            var scrollPhase: Int64 = 0
            var momentumPhase: Int64 = 0
            var clearShift: Bool = false
            var closeGestureAtEnd: Bool = false
            var closeMomentumAtEnd: Bool = false
            var shouldStop: Bool = false
        }

        let action: TickAction = stateLock.withLock { state in
            guard state.isRunning, state.motionPhase != .idle else {
                return TickAction(shouldStop: true)
            }

            let rawDt = now - state.lastTickTime
            state.lastTickTime = now
            let dt = max(0.002, min(0.033, rawDt))
            let preset = state.config.preset

            var out = TickAction()
            out.clearShift = state.clearShiftOnEmit

            if state.motionPhase == .driving {
                let targetVelY = state.driveRemY / max(dt, state.driveTimeLeft)
                let targetVelX = state.driveRemX / max(dt, state.driveTimeLeft)

                // Smoothly blend velocity so consecutive wheel clicks feel like one continuous finger glide
                let blend = min(1.0, dt * 28.0)
                state.velY += (targetVelY - state.velY) * blend
                state.velX += (targetVelX - state.velX) * blend

                var stepY = state.velY * dt
                var stepX = state.velX * dt

                // Do not overshoot remaining drive distance
                if abs(stepY) > abs(state.driveRemY) {
                    stepY = state.driveRemY
                }
                if abs(stepX) > abs(state.driveRemX) {
                    stepX = state.driveRemX
                }

                state.driveRemY -= stepY
                state.driveRemX -= stepX
                state.driveTimeLeft -= dt

                state.fracY += stepY
                state.fracX += stepX

                let intY = Int32(state.fracY.rounded(.towardZero))
                let intX = Int32(state.fracX.rounded(.towardZero))
                state.fracY -= Double(intY)
                state.fracX -= Double(intX)

                if intY != 0 || intX != 0 {
                    out.emitDelta = true
                    out.intX = intX
                    out.intY = intY
                    if state.useGesturePhases {
                        if !state.gestureActive {
                            state.gestureActive = true
                            out.scrollPhase = Self.phaseBegan
                        } else {
                            out.scrollPhase = Self.phaseChanged
                        }
                    }
                }

                // Transition from Drive -> Apple Trackpad Momentum Drag when drive finishes
                let driveDone = state.driveTimeLeft <= 0 || (abs(state.driveRemY) < 0.5 && abs(state.driveRemX) < 0.5)
                if driveDone {
                    state.driveRemY = 0
                    state.driveRemX = 0
                    state.driveTimeLeft = 0

                    let speed = hypot(state.velX, state.velY)
                    if speed > preset.stopSpeed {
                        state.motionPhase = .momentum
                    } else {
                        out.closeGestureAtEnd = state.gestureActive
                        Self.resetMotion(&state)
                        out.shouldStop = true
                    }
                }
                return out
            }

            // Phase 2: Apple Trackpad Sub-linear Momentum Drag (dv/dt = -c * |v|^alpha)
            if state.gestureActive {
                out.endGestureBeforeMomentum = true
                state.gestureActive = false
            }

            let speed = hypot(state.velX, state.velY)
            if speed <= preset.stopSpeed {
                out.closeMomentumAtEnd = state.momentumActive
                Self.resetMotion(&state)
                out.shouldStop = true
                return out
            }

            let decel = preset.dragCoefficient * pow(max(speed, 1.0), preset.dragExponent)
            let newSpeed = max(0.0, speed - decel * dt)
            let avgSpeed = (speed + newSpeed) * 0.5
            let ux = state.velX / speed
            let uy = state.velY / speed

            let stepX = ux * avgSpeed * dt
            let stepY = uy * avgSpeed * dt

            state.velX = ux * newSpeed
            state.velY = uy * newSpeed

            state.fracX += stepX
            state.fracY += stepY

            let intX = Int32(state.fracX.rounded(.towardZero))
            let intY = Int32(state.fracY.rounded(.towardZero))
            state.fracX -= Double(intX)
            state.fracY -= Double(intY)

            if intX != 0 || intY != 0 {
                out.emitDelta = true
                out.intX = intX
                out.intY = intY
                if state.useGesturePhases {
                    if !state.momentumActive {
                        state.momentumActive = true
                        out.momentumPhase = Self.momentumBegin
                    } else {
                        out.momentumPhase = Self.momentumContinue
                    }
                }
            }

            if newSpeed <= preset.stopSpeed {
                out.closeMomentumAtEnd = state.momentumActive
                Self.resetMotion(&state)
                out.shouldStop = true
            }

            return out
        }

        if action.endGestureBeforeMomentum {
            emitContinuousScroll(
                intX: 0,
                intY: 0,
                scrollPhase: Self.phaseEnded,
                momentumPhase: Self.momentumNone,
                clearShift: action.clearShift
            )
        }

        if action.emitDelta {
            emitContinuousScroll(
                intX: action.intX,
                intY: action.intY,
                scrollPhase: action.scrollPhase,
                momentumPhase: action.momentumPhase,
                clearShift: action.clearShift
            )
        }

        if action.closeGestureAtEnd {
            emitContinuousScroll(
                intX: 0,
                intY: 0,
                scrollPhase: Self.phaseEnded,
                momentumPhase: Self.momentumNone,
                clearShift: action.clearShift
            )
        }

        if action.closeMomentumAtEnd {
            emitContinuousScroll(
                intX: 0,
                intY: 0,
                scrollPhase: Self.phaseNone,
                momentumPhase: Self.momentumEnd,
                clearShift: action.clearShift
            )
        }

        if action.shouldStop {
            tickTimer?.cancel()
            tickTimer = nil
        }
    }

    private func emitContinuousScroll(
        intX: Int32,
        intY: Int32,
        scrollPhase: Int64,
        momentumPhase: Int64,
        clearShift: Bool
    ) {
        guard let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: intY,
            wheel2: intX,
            wheel3: 0
        ) else {
            return
        }

        cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(intY))
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(intX))
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(intY))
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(intX))
        cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
        cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
        cgEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

        if clearShift {
            var flags = cgEvent.flags
            flags.remove(.maskShift)
            cgEvent.flags = flags
        }

        cgEvent.post(tap: .cgSessionEventTap)
    }
}

/// Manages trackpad-style smooth mouse wheel scrolling, preferences, per-app exclusions,
/// and Accessibility permission lifecycle.
@MainActor
final class SmoothScrollManager: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published private(set) var needsReauthorization: Bool = false
    @Published var preset: SmoothScrollPreset {
        didSet {
            UserDefaults.standard.set(preset.rawValue, forKey: presetKey)
            syncEngineConfig()
        }
    }
    @Published var reverseDirection: Bool {
        didSet {
            UserDefaults.standard.set(reverseDirection, forKey: reverseKey)
            syncEngineConfig()
        }
    }
    @Published var shiftHorizontalScroll: Bool {
        didSet {
            UserDefaults.standard.set(shiftHorizontalScroll, forKey: shiftHorizKey)
            syncEngineConfig()
        }
    }
    @Published private(set) var excludedBundleIDs: Set<String> = []

    private let engine = SmoothScrollEngine()
    private var appActivateObserver: Any?
    private var screenParamsObserver: Any?
    private var trustPollTimer: Timer?
    private var trustPollDeadline: Date?

    private let enabledKey = "com.dwh.NotchIsland.smoothScrollEnabled"
    private let presetKey = "com.dwh.NotchIsland.smoothScrollPreset"
    private let reverseKey = "com.dwh.NotchIsland.smoothScrollReverseDirection"
    private let shiftHorizKey = "com.dwh.NotchIsland.smoothScrollShiftHorizontal"
    private let excludedAppsKey = "com.dwh.NotchIsland.smoothScrollExcludedBundleIDs"

    init() {
        if let raw = UserDefaults.standard.string(forKey: presetKey),
           let savedPreset = SmoothScrollPreset(rawValue: raw) {
            self.preset = savedPreset
        } else {
            self.preset = .standard
        }

        self.reverseDirection = UserDefaults.standard.bool(forKey: reverseKey)
        if UserDefaults.standard.object(forKey: shiftHorizKey) == nil {
            self.shiftHorizontalScroll = true
        } else {
            self.shiftHorizontalScroll = UserDefaults.standard.bool(forKey: shiftHorizKey)
        }

        if let savedExcluded = UserDefaults.standard.stringArray(forKey: excludedAppsKey) {
            self.excludedBundleIDs = Set(savedExcluded)
        }

        self.isAccessibilityTrusted = AXIsProcessTrusted()
        observeWorkspaceAndScreen()
        syncEngineConfig()

        let savedEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        if savedEnabled && self.isAccessibilityTrusted {
            if engine.start() {
                self.isEnabled = true
                self.needsReauthorization = false
            }
        } else if savedEnabled && !self.isAccessibilityTrusted {
            self.needsReauthorization = true
        }
    }

    func refreshTrustStatus() {
        let trusted = AXIsProcessTrusted()
        let savedEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        isAccessibilityTrusted = trusted
        if trusted {
            needsReauthorization = false
            if savedEnabled && !isEnabled {
                if engine.start() {
                    isEnabled = true
                }
            }
        } else {
            if isEnabled {
                isEnabled = false
                engine.stop()
            }
            needsReauthorization = savedEnabled
        }
    }

    func toggleWithPermissionCheck() {
        if isEnabled {
            setEnabled(false)
            return
        }

        refreshTrustStatus()
        if isAccessibilityTrusted {
            setEnabled(true)
            return
        }

        let previouslyEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if previouslyEnabled {
            alert.messageText = "需重新勾选「辅助功能」以恢复丝滑滚动"
            alert.informativeText = """
            检测到应用签名发生变化，macOS 暂停了先前的辅助功能授权。

            请在「辅助功能」列表中将 NotchIsland 关闭再重新开启，勾选后丝滑滚动会自动恢复。
            """
            alert.addButton(withTitle: "打开辅助功能设置")
            alert.addButton(withTitle: "暂时关闭")
        } else {
            alert.messageText = "启用丝滑滚动需要「辅助功能」权限"
            alert.informativeText = """
            开启后，外接鼠标滚轮将模拟 MacBook 触控板的 120Hz 惯性丝滑滚动，且自动忽略触控板与缩放快捷键（⌘/⌃/⌥ + 滚轮）。

            • 100% 本地实时处理，空闲时 0% CPU 占用
            • 支持独立反转鼠标滚轮方向（不影响触控板）与单应用一键禁用
            • 若已为划词助手授过权，无需重复操作
            """
            alert.addButton(withTitle: "前往授权并开启")
            alert.addButton(withTitle: "暂不开启")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            if previouslyEnabled {
                setEnabled(false)
            }
            return
        }

        requestAccessibilityPermissionAndWait()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            guard AXIsProcessTrusted() else {
                isAccessibilityTrusted = false
                isEnabled = false
                needsReauthorization = UserDefaults.standard.bool(forKey: enabledKey)
                return
            }
            syncEngineConfig()
            if engine.start() {
                isAccessibilityTrusted = true
                isEnabled = true
                needsReauthorization = false
                UserDefaults.standard.set(true, forKey: enabledKey)
            }
        } else {
            isEnabled = false
            needsReauthorization = false
            UserDefaults.standard.set(false, forKey: enabledKey)
            engine.stop()
        }
    }

    func toggleExclusion(for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if excludedBundleIDs.contains(bundleID) {
            excludedBundleIDs.remove(bundleID)
        } else {
            excludedBundleIDs.insert(bundleID)
        }
        UserDefaults.standard.set(Array(excludedBundleIDs), forKey: excludedAppsKey)
        syncEngineConfig()
    }

    func isExcluded(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    func stop() {
        engine.stop()
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        if let appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivateObserver)
            self.appActivateObserver = nil
        }
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
            self.screenParamsObserver = nil
        }
    }

    // MARK: - Private Helpers
    private func observeWorkspaceAndScreen() {
        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncEngineConfig()
            }
        }

        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncEngineConfig()
            }
        }
    }

    private func syncEngineConfig() {
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let maxFps = NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60
        let targetHz = Double(max(60, min(144, maxFps)))
        let cfg = SmoothScrollConfig(
            preset: preset,
            reverseDirection: reverseDirection,
            shiftHorizontalScroll: shiftHorizontalScroll,
            excludedBundleIDs: excludedBundleIDs,
            frontmostBundleID: frontBundle,
            refreshHz: targetHz
        )
        engine.setConfig(cfg)
    }

    private func requestAccessibilityPermissionAndWait() {
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }

        trustPollTimer?.invalidate()
        trustPollDeadline = Date().addingTimeInterval(60)
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let trusted = AXIsProcessTrusted()
                self.isAccessibilityTrusted = trusted
                if trusted {
                    self.trustPollTimer?.invalidate()
                    self.trustPollTimer = nil
                    self.setEnabled(true)
                } else if let deadline = self.trustPollDeadline, Date() > deadline {
                    self.trustPollTimer?.invalidate()
                    self.trustPollTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustPollTimer = timer
    }
}
