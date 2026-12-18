import AppKit
import Combine
import CoreWLAN
import Foundation
import Network
import SwiftUI

enum DuoNetworkKind: Equatable {
    case wifi(bars: Int, rssi: Int, txRateMbps: Int)
    case ethernet
    case other
    case offline

    var title: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .ethernet: return "有线网络"
        case .other: return "已连接"
        case .offline: return "未连接网络"
        }
    }

    var signalDescription: String {
        switch self {
        case .wifi(let bars, let rssi, let txRate):
            let quality: String
            switch bars {
            case 3: quality = "信号极佳"
            case 2: quality = "信号良好"
            case 1: quality = "信号一般"
            default: quality = "信号较弱"
            }
            var parts = [quality]
            if rssi != 0 {
                parts.append("\(rssi) dBm")
            }
            if txRate > 0 {
                parts.append("\(txRate) Mbps")
            }
            return parts.joined(separator: " · ")
        case .ethernet:
            return "以太网已连接"
        case .other:
            return "网络可用"
        case .offline:
            return "请检查 Wi-Fi 或网线连接"
        }
    }

    var isConnected: Bool {
        if case .offline = self { return false }
        return true
    }
}

struct DuoStatusSnapshot: Equatable {
    let batteryPercent: Int
    let isCharging: Bool
    let isOnAC: Bool
    let hasBattery: Bool
    let adapterWatts: Int?
    let timeRemainingMinutes: Int?
    let timeToFullMinutes: Int?
    let volumeLevel: Float
    let isMuted: Bool
    let canControlVolume: Bool
    let outputDeviceName: String
    let network: DuoNetworkKind

    var effectiveVolume: Float {
        isMuted ? 0 : volumeLevel
    }

    var volumePercent: Int {
        Int((effectiveVolume * 100).rounded())
    }

    var isLowBattery: Bool {
        hasBattery && !isOnAC && batteryPercent <= 20
    }
}

// MARK: - 1:1 Vector Renderer for the iPhone Duo Unified Status Ring (Battery Arc + Network Center + 4 Volume Dots)
enum DuoStatusGlyphRenderer {
    /// Draws the exact unified status glyph in a flipped coordinate system (origin top-left, Y pointing down).
    static func draw(
        in ctx: CGContext,
        size: CGSize,
        snapshot: DuoStatusSnapshot,
        baseColor: NSColor,
        useSemanticBatteryColor: Bool
    ) {
        let side = min(size.width, size.height)
        let cx = size.width / 2.0
        let showChargingBolt = snapshot.hasBattery && (snapshot.isCharging || snapshot.isOnAC)
        let cy = size.height * (showChargingBolt ? 0.545 : 0.50)
        let radius = side * (showChargingBolt ? 0.405 : 0.425)
        let arcLineWidth = max(1.85, side * 0.098)

        let trackColor = baseColor.withAlphaComponent(0.28)
        let chargingGreen = NSColor(srgbRed: 0.20, green: 0.86, blue: 0.36, alpha: 1.0)
        let activeBatteryColor: NSColor = {
            guard useSemanticBatteryColor else { return baseColor }
            if showChargingBolt {
                return chargingGreen
            }
            if snapshot.hasBattery && !snapshot.isOnAC {
                if snapshot.batteryPercent <= 10 {
                    return NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 1.0)
                }
                if snapshot.batteryPercent <= 20 {
                    return NSColor(srgbRed: 1.0, green: 0.62, blue: 0.04, alpha: 1.0)
                }
            }
            return baseColor
        }()

        // 1. Outer Top Open Arc (Battery 0%-100%): 146° -> 394° (248° sweep, clockwise in flipped coords)
        let startDeg: CGFloat = 146.0
        let totalSweepDeg: CGFloat = 248.0
        let startRad = startDeg * .pi / 180.0
        let fullEndRad = (startDeg + totalSweepDeg) * .pi / 180.0
        let boltGapHalfDeg: CGFloat = 27.0
        let boltGapStartRad = (270.0 - boltGapHalfDeg) * .pi / 180.0
        let boltGapEndRad = (270.0 + boltGapHalfDeg) * .pi / 180.0

        func strokeArc(from a1: CGFloat, to a2: CGFloat, color: NSColor) {
            guard a2 > a1 else { return }
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineWidth(arcLineWidth)
            ctx.setStrokeColor(color.cgColor)
            if showChargingBolt {
                if a1 < boltGapStartRad {
                    ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: a1, endAngle: min(a2, boltGapStartRad), clockwise: false)
                    ctx.strokePath()
                }
                if a2 > boltGapEndRad {
                    ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: max(a1, boltGapEndRad), endAngle: a2, clockwise: false)
                    ctx.strokePath()
                }
            } else {
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: a1, endAngle: a2, clockwise: false)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // Dim background track
        strokeArc(from: startRad, to: fullEndRad, color: trackColor)

        // Active battery arc
        let ratio = snapshot.hasBattery ? CGFloat(min(100, max(0, snapshot.batteryPercent))) / 100.0 : 1.0
        if ratio > 0.01 {
            let activeEndRad = (startDeg + totalSweepDeg * max(0.03, ratio)) * .pi / 180.0
            strokeArc(from: startRad, to: activeEndRad, color: activeBatteryColor)
        }

        // Crisp high-contrast charging lightning bolt (Apple-native baseColor against green arc)
        if showChargingBolt {
            drawChargingBolt(
                in: ctx,
                center: CGPoint(x: cx, y: cy - radius),
                height: side * 0.32,
                color: baseColor
            )
        }

        // 2. Bottom 4 Curved Dots (Volume 0%-100%)
        let dotAnglesDeg: [CGFloat] = [118.5, 99.5, 80.5, 61.5]
        let dotRadius = max(1.18, side * 0.060)
        let effVol = snapshot.effectiveVolume

        ctx.saveGState()
        for (idx, deg) in dotAnglesDeg.enumerated() {
            let rad = deg * .pi / 180.0
            let dx = cx + cos(rad) * radius
            let dy = cy + sin(rad) * radius

            let dotAlpha: CGFloat
            if effVol <= 0.005 {
                dotAlpha = 0.32
            } else {
                let lower = Float(idx) * 0.25
                let upper = Float(idx + 1) * 0.25
                if effVol >= upper - 0.01 {
                    dotAlpha = 1.0
                } else if effVol > lower {
                    let frac = CGFloat((effVol - lower) / 0.25)
                    dotAlpha = 0.36 + 0.64 * frac
                } else {
                    dotAlpha = 0.32
                }
            }

            ctx.setFillColor(baseColor.withAlphaComponent(dotAlpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: dx - dotRadius, y: dy - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
        }
        ctx.restoreGState()

        // 3. Center Icon (Wi-Fi Signal / Wired Ethernet / Offline Slash)
        drawCenterNetwork(in: ctx, cx: cx, cy: cy, radius: radius, side: side, network: snapshot.network, baseColor: baseColor)
    }

    private static func drawChargingBolt(in ctx: CGContext, center: CGPoint, height: CGFloat, color: NSColor) {
        let h = height
        let w = h * 0.70
        let x = center.x
        let y = center.y
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x + w * 0.16, y: y - h * 0.50))
        path.addLine(to: CGPoint(x: x - w * 0.48, y: y + h * 0.07))
        path.addLine(to: CGPoint(x: x - w * 0.03, y: y + h * 0.07))
        path.addLine(to: CGPoint(x: x - w * 0.16, y: y + h * 0.50))
        path.addLine(to: CGPoint(x: x + w * 0.48, y: y - h * 0.07))
        path.addLine(to: CGPoint(x: x + w * 0.03, y: y - h * 0.07))
        path.closeSubpath()

        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawCenterNetwork(
        in ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        radius: CGFloat,
        side: CGSize.Element,
        network: DuoNetworkKind,
        baseColor: NSColor
    ) {
        let wifiOrigin = CGPoint(x: cx, y: cy + radius * 0.34)
        let wifiStroke = max(1.35, side * 0.078)
        let fanStart = -133.0 * CGFloat.pi / 180.0
        let fanEnd = -47.0 * CGFloat.pi / 180.0

        switch network {
        case .wifi(let bars, _, _):
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineWidth(wifiStroke)

            // Outer wave (bar 3)
            let outerColor = baseColor.withAlphaComponent(bars >= 3 ? 1.0 : 0.24)
            ctx.setStrokeColor(outerColor.cgColor)
            ctx.addArc(center: wifiOrigin, radius: radius * 0.60, startAngle: fanStart, endAngle: fanEnd, clockwise: false)
            ctx.strokePath()

            // Middle wave (bar 2)
            let midColor = baseColor.withAlphaComponent(bars >= 2 ? 1.0 : 0.24)
            ctx.setStrokeColor(midColor.cgColor)
            ctx.addArc(center: wifiOrigin, radius: radius * 0.36, startAngle: fanStart, endAngle: fanEnd, clockwise: false)
            ctx.strokePath()

            // Bottom dot (bar 1+)
            let dotR = max(1.1, side * 0.058)
            let dotColor = baseColor.withAlphaComponent(bars >= 1 ? 1.0 : 0.35)
            ctx.setFillColor(dotColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: wifiOrigin.x - dotR, y: wifiOrigin.y - dotR * 1.15, width: dotR * 2, height: dotR * 2))
            ctx.restoreGState()

        case .ethernet, .other:
            // Minimal crisp Ethernet / linked node glyph in center
            ctx.saveGState()
            let boxW = radius * 0.72
            let boxH = radius * 0.56
            let rect = CGRect(x: cx - boxW / 2, y: cy - boxH / 2 + radius * 0.04, width: boxW, height: boxH)
            let path = CGPath(roundedRect: rect, cornerWidth: side * 0.06, cornerHeight: side * 0.06, transform: nil)
            ctx.setStrokeColor(baseColor.cgColor)
            ctx.setLineWidth(max(1.25, side * 0.07))
            ctx.addPath(path)
            ctx.strokePath()

            // 3 vertical pins inside jack
            let pinSpacing = boxW * 0.24
            let pinTop = rect.minY + boxH * 0.24
            let pinBot = rect.maxY - boxH * 0.22
            ctx.setLineWidth(max(1.0, side * 0.055))
            ctx.setLineCap(.round)
            for offset in [-pinSpacing, 0, pinSpacing] {
                ctx.move(to: CGPoint(x: cx + offset, y: pinTop))
                ctx.addLine(to: CGPoint(x: cx + offset, y: pinBot))
            }
            ctx.strokePath()
            ctx.restoreGState()

        case .offline:
            // Dimmed Wi-Fi arcs + crisp diagonal slash
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineWidth(wifiStroke)
            ctx.setStrokeColor(baseColor.withAlphaComponent(0.26).cgColor)
            ctx.addArc(center: wifiOrigin, radius: radius * 0.60, startAngle: fanStart, endAngle: fanEnd, clockwise: false)
            ctx.strokePath()
            ctx.addArc(center: wifiOrigin, radius: radius * 0.36, startAngle: fanStart, endAngle: fanEnd, clockwise: false)
            ctx.strokePath()
            let dotR = max(1.05, side * 0.054)
            ctx.setFillColor(baseColor.withAlphaComponent(0.28).cgColor)
            ctx.fillEllipse(in: CGRect(x: wifiOrigin.x - dotR, y: wifiOrigin.y - dotR * 1.15, width: dotR * 2, height: dotR * 2))

            // Diagonal slash indicating offline
            let slashHalf = radius * 0.42
            ctx.setStrokeColor(baseColor.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(max(1.3, side * 0.072))
            ctx.move(to: CGPoint(x: cx - slashHalf, y: cy - slashHalf * 0.72))
            ctx.addLine(to: CGPoint(x: cx + slashHalf, y: cy + slashHalf * 0.88))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    static func makeMenuBarImage(snapshot: DuoStatusSnapshot, isDarkMenuBar: Bool) -> NSImage {
        let needsSemanticTint = (snapshot.hasBattery && (snapshot.isCharging || snapshot.isOnAC))
            || snapshot.isLowBattery

        let size = NSSize(width: 22, height: 22)
        let img = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let baseColor: NSColor = needsSemanticTint
                ? (isDarkMenuBar ? .white : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0))
                : .black
            draw(
                in: ctx,
                size: rect.size,
                snapshot: snapshot,
                baseColor: baseColor,
                useSemanticBatteryColor: needsSemanticTint
            )
            return true
        }
        img.isTemplate = !needsSemanticTint
        return img
    }
}

private extension CGSize {
    typealias Element = CGFloat
}

// MARK: - SwiftUI Hero Ring View (for Popover Preview)
private struct DuoStatusHeroRingView: View {
    let snapshot: DuoStatusSnapshot

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cgCtx in
                DuoStatusGlyphRenderer.draw(
                    in: cgCtx,
                    size: size,
                    snapshot: snapshot,
                    baseColor: .white,
                    useSemanticBatteryColor: true
                )
            }
        }
    }
}

// MARK: - Unified Duo Status Bar Controller (Standalone Menu Bar Item + Compact Control Popover)
@MainActor
final class DuoStatusBarController: NSObject, ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            syncStatusItemVisibility()
        }
    }
    @Published private(set) var network: DuoNetworkKind = .offline
    @Published private(set) var systemIconsHidden: Bool = false

    private let enabledKey = "com.dwh.NotchIsland.duoStatusBarEnabled"
    private let statusItemAutosaveName = "NotchIsland.DuoStatusRing"
    private let systemEvents: SystemEventsMonitor
    private var statusItem: NSStatusItem?
    private var appearanceObservation: NSKeyValueObservation?
    private var appearanceDebounceWorkItem: DispatchWorkItem?
    private var lastRenderedKey: StatusIconRenderKey?
    private var lastRenderedToolTip: String?
    private var isDisplayOrSystemAsleep: Bool = false
    private var pathMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "com.dwh.NotchIsland.duoNetwork", qos: .utility)
    private var rssiTimer: Timer?
    private var sleepWakeObservers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    /// Visual-only render key so noisy RSSI/txRate jitter or transient AppKit appearance KVO
    /// during `NSStatusBarButtonCell.drawWithFrame` never triggers redundant NSImage redraw loops.
    private struct StatusIconRenderKey: Equatable {
        let batteryPercent: Int
        let isCharging: Bool
        let isOnAC: Bool
        let hasBattery: Bool
        let volumeBucket: Int
        let isMuted: Bool
        let networkIconBucket: Int
        let isDarkMenuBar: Bool

        init(snapshot: DuoStatusSnapshot, isDarkMenuBar: Bool) {
            self.batteryPercent = snapshot.batteryPercent
            self.isCharging = snapshot.isCharging
            self.isOnAC = snapshot.isOnAC
            self.hasBattery = snapshot.hasBattery
            self.volumeBucket = snapshot.isMuted ? 0 : min(4, Int(ceil(snapshot.effectiveVolume * 4.0)))
            self.isMuted = snapshot.isMuted
            switch snapshot.network {
            case .wifi(let bars, _, _): self.networkIconBucket = 10 + bars
            case .ethernet: self.networkIconBucket = 2
            case .other: self.networkIconBucket = 1
            case .offline: self.networkIconBucket = 0
            }
            self.isDarkMenuBar = isDarkMenuBar
        }
    }

    // Floating dark-glass control popover
    private var panel: DuoPopoverPanel?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isPopoverOpen = false

    init(systemEvents: SystemEventsMonitor) {
        self.systemEvents = systemEvents
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        }
        super.init()
        refreshSystemIconsHiddenState()
        bindSystemEvents()
    }

    var snapshot: DuoStatusSnapshot {
        DuoStatusSnapshot(
            batteryPercent: systemEvents.batteryPercent,
            isCharging: systemEvents.isCharging,
            isOnAC: systemEvents.isOnACPower,
            hasBattery: systemEvents.hasBattery,
            adapterWatts: systemEvents.adapterWatts,
            timeRemainingMinutes: systemEvents.timeRemainingMinutes,
            timeToFullMinutes: systemEvents.timeToFullMinutes,
            volumeLevel: systemEvents.volumeLevel,
            isMuted: systemEvents.isMuted,
            canControlVolume: systemEvents.canControlVolume,
            outputDeviceName: systemEvents.outputDeviceName,
            network: network
        )
    }

    func start() {
        systemEvents.refreshLiveStatus()
        startNetworkMonitoring()
        syncStatusItemVisibility()

        let nc = NSWorkspace.shared.notificationCenter
        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        for name in sleepNames {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleSystemSleep()
                }
            }
            sleepWakeObservers.append(obs)
        }

        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification
        ]
        for name in wakeNames {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleSystemWake()
                }
            }
            sleepWakeObservers.append(obs)
        }
    }

    func stop() {
        closePopover()
        stopNetworkMonitoring()
        appearanceDebounceWorkItem?.cancel()
        appearanceDebounceWorkItem = nil
        let nc = NSWorkspace.shared.notificationCenter
        for obs in sleepWakeObservers {
            nc.removeObserver(obs)
        }
        sleepWakeObservers.removeAll()
        removeStatusItem()
        cancellables.removeAll()
    }

    private func handleSystemSleep() {
        guard !isDisplayOrSystemAsleep else { return }
        isDisplayOrSystemAsleep = true
        appearanceDebounceWorkItem?.cancel()
        appearanceDebounceWorkItem = nil
        closePopover()
        rssiTimer?.invalidate()
        rssiTimer = nil
    }

    private func handleSystemWake() {
        isDisplayOrSystemAsleep = false
        systemEvents.refreshLiveStatus()
        if isEnabled {
            startRSSITimerIfNeeded()
            refreshWiFiSignalAsync()
            updateStatusButtonIcon()
        }
    }

    private func bindSystemEvents() {
        systemEvents.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.objectWillChange.send()
                    self?.updateStatusButtonIcon()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Status Item Lifecycle
    private func ensureDefaultStatusItemPosition() {
        let posKey = "NSStatusItem Preferred Position \(statusItemAutosaveName)"
        if UserDefaults.standard.object(forKey: posKey) == nil {
            // Smallest valid right-edge offset places a third-party NSStatusItem
            // directly adjacent to the left of macOS Control Center.
            UserDefaults.standard.set(1.0, forKey: posKey)
        }
    }

    private func syncStatusItemVisibility() {
        if isEnabled {
            if statusItem == nil {
                ensureDefaultStatusItemPosition()
                let item = NSStatusBar.system.statusItem(withLength: 28)
                item.autosaveName = statusItemAutosaveName
                item.isVisible = true
                if let button = item.button {
                    button.target = self
                    button.action = #selector(handleStatusButtonClick(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                    appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                        // Debounce appearance checks until after the current AppKit draw pass finishes.
                        // On macOS 26/27 Liquid Glass menu bars, `NSStatusBarButtonCell.drawWithFrame`
                        // transiently mutates `effectiveAppearance` on every draw; updating `button.image`
                        // unconditionally inside KVO creates an infinite 100% CPU redraw loop.
                        Task { @MainActor [weak self] in
                            self?.scheduleDebouncedAppearanceRefresh()
                        }
                    }
                }
                statusItem = item
            }
            updateStatusButtonIcon(force: true)
        } else {
            closePopover()
            removeStatusItem()
        }
    }

    private func scheduleDebouncedAppearanceRefresh() {
        guard !isDisplayOrSystemAsleep, let button = statusItem?.button else { return }
        let currentIsDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if lastRenderedKey?.isDarkMenuBar == currentIsDark {
            return
        }
        appearanceDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.appearanceDebounceWorkItem = nil
                self?.updateStatusButtonIcon()
            }
        }
        appearanceDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func removeStatusItem() {
        appearanceDebounceWorkItem?.cancel()
        appearanceDebounceWorkItem = nil
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        lastRenderedKey = nil
        lastRenderedToolTip = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateStatusButtonIcon(force: Bool = false) {
        guard let button = statusItem?.button else { return }
        let snap = snapshot
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let renderKey = StatusIconRenderKey(snapshot: snap, isDarkMenuBar: isDark)

        let battText = snap.hasBattery
            ? "电量 \(snap.batteryPercent)%\(snap.isCharging ? " (充电中)" : "")"
            : "电源已连接"
        let netText = snap.network.title
        let volText = snap.isMuted ? "静音" : "音量 \(snap.volumePercent)%"
        let tooltip = "\(battText) · \(netText) · \(volText)"
        if lastRenderedToolTip != tooltip {
            button.toolTip = tooltip
            lastRenderedToolTip = tooltip
        }

        guard force || renderKey != lastRenderedKey else { return }
        lastRenderedKey = renderKey

        let image = DuoStatusGlyphRenderer.makeMenuBarImage(snapshot: snap, isDarkMenuBar: isDark)
        image.accessibilityDescription = "NotchIsland 三合一状态环"
        button.image = image
    }

    @objc private func handleStatusButtonClick(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if isPopoverOpen {
            closePopover()
        } else {
            openPopover(relativeTo: button)
        }
    }

    // MARK: - Zero-Permission Network & Wi-Fi RSSI Monitoring
    private func startNetworkMonitoring() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isSatisfied = (path.status == .satisfied)
            let isWiFi = path.usesInterfaceType(.wifi)
            let isWired = path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !isSatisfied {
                    self.network = .offline
                    self.updateStatusButtonIcon()
                } else if isWiFi {
                    self.refreshWiFiSignalAsync()
                } else if isWired {
                    self.network = .ethernet
                    self.updateStatusButtonIcon()
                } else {
                    self.network = .other
                    self.updateStatusButtonIcon()
                }
            }
        }
        monitor.start(queue: networkQueue)
        pathMonitor = monitor

        refreshWiFiSignalAsync()
        startRSSITimerIfNeeded()
    }

    private func startRSSITimerIfNeeded() {
        guard rssiTimer == nil, !isDisplayOrSystemAsleep else { return }
        let timer = Timer(timeInterval: 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isEnabled, !self.isDisplayOrSystemAsleep else { return }
                if case .wifi = self.network {
                    self.refreshWiFiSignalAsync()
                }
            }
        }
        timer.tolerance = 8.0
        RunLoop.main.add(timer, forMode: .common)
        rssiTimer = timer
    }

    private func stopNetworkMonitoring() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func refreshWiFiSignalAsync() {
        Task.detached(priority: .utility) {
            let result = Self.readCurrentWiFiInfo()
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let result {
                    self.network = .wifi(bars: result.bars, rssi: result.rssi, txRateMbps: result.txRateMbps)
                    self.updateStatusButtonIcon()
                }
            }
        }
    }

    nonisolated private static func readCurrentWiFiInfo() -> (bars: Int, rssi: Int, txRateMbps: Int)? {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else {
            return nil
        }
        let rssi = iface.rssiValue()
        let tx = Int(iface.transmitRate().rounded())
        guard rssi != 0 || tx > 0 else { return nil }
        let bars: Int
        if rssi >= -55 {
            bars = 3
        } else if rssi >= -68 {
            bars = 2
        } else if rssi >= -80 {
            bars = 1
        } else {
            bars = 0
        }
        return (bars, rssi, tx)
    }

    // MARK: - Compact Control Popover
    private func openPopover(relativeTo button: NSStatusBarButton) {
        systemEvents.refreshLiveStatus()
        if case .wifi = network {
            refreshWiFiSignalAsync()
        }
        refreshSystemIconsHiddenState()
        updateStatusButtonIcon()

        let panel = ensurePanel()
        let rootView = DuoStatusPopoverView(
            controller: self,
            systemEvents: systemEvents,
            onDismiss: { [weak self] in self?.closePopover() }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        let panelWidth: CGFloat = 286
        let panelHeight: CGFloat = 294
        hostingView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        panel.contentView = hostingView

        guard let buttonWindow = button.window else { return }
        let btnRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = btnRect.midX - panelWidth / 2
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
        let y = btnRect.minY - panelHeight - 6

        panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        isPopoverOpen = true
        installDismissMonitors()
    }

    func closePopover() {
        guard isPopoverOpen else { return }
        isPopoverOpen = false
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> DuoPopoverPanel {
        if let panel { return panel }
        let p = DuoPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 286, height: 294),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovable = false
        self.panel = p
        return p
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPopoverOpen else { return }
                let loc = NSEvent.mouseLocation
                if let p = self.panel, p.frame.contains(loc) { return }
                if let btn = self.statusItem?.button,
                   let btnWin = btn.window,
                   btnWin.convertToScreen(btn.convert(btn.bounds, to: nil)).contains(loc) {
                    return
                }
                self.closePopover()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in
                    self?.closePopover()
                }
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    // MARK: - System ControlCenter Wi-Fi / Battery / Sound Menu Bar Icon Visibility Helper
    func refreshSystemIconsHiddenState() {
        Task.detached(priority: .utility) {
            let hidden = Self.readSystemIconsHidden()
            await MainActor.run { [weak self] in
                self?.systemIconsHidden = hidden
            }
        }
    }

    func toggleSystemMenuBarIcons(hide: Bool) {
        Task.detached(priority: .userInitiated) {
            Self.applySystemMenuBarIcons(hide: hide)
            let updated = Self.readSystemIconsHidden()
            await MainActor.run { [weak self] in
                self?.systemIconsHidden = updated
            }
        }
    }

    func openNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated private static func readSystemIconsHidden() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["read", "com.apple.controlcenter"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return false
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return false }
        let wifiHidden = text.contains("\"NSStatusItem VisibleCC WiFi\" = 0")
        let batteryHidden = text.contains("\"NSStatusItem VisibleCC Battery\" = 0")
        return wifiHidden && batteryHidden
    }

    nonisolated private static func applySystemMenuBarIcons(hide: Bool) {
        let boolVal = hide ? "false" : "true"
        let hostInt = hide ? "8" : "2"
        let commands: [[String]] = [
            ["/usr/bin/defaults", "write", "com.apple.controlcenter", "NSStatusItem VisibleCC WiFi", "-bool", boolVal],
            ["/usr/bin/defaults", "write", "com.apple.controlcenter", "NSStatusItem VisibleCC Battery", "-bool", boolVal],
            ["/usr/bin/defaults", "write", "com.apple.controlcenter", "NSStatusItem VisibleCC Sound", "-bool", boolVal],
            ["/usr/bin/defaults", "-currentHost", "write", "com.apple.controlcenter", "WiFi", "-int", hostInt],
            ["/usr/bin/defaults", "-currentHost", "write", "com.apple.controlcenter", "Battery", "-int", hostInt],
            ["/usr/bin/defaults", "-currentHost", "write", "com.apple.controlcenter", "Sound", "-int", hostInt],
            ["/usr/bin/killall", "ControlCenter"]
        ]
        for args in commands {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: args[0])
            p.arguments = Array(args.dropFirst())
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}

private final class DuoPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Sleek Dark-Glass Control Popover UI
private struct DuoStatusPopoverView: View {
    @ObservedObject var controller: DuoStatusBarController
    @ObservedObject var systemEvents: SystemEventsMonitor
    let onDismiss: () -> Void

    var body: some View {
        let snap = controller.snapshot

        VStack(spacing: 9) {
            // Hero Header: 44x44pt Live Duo Status Ring + Instant Readout
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
                        )
                    DuoStatusHeroRingView(snapshot: snap)
                        .frame(width: 34, height: 34)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text("三合一状态环")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)

                    HStack(spacing: 6) {
                        statusChip(
                            label: snap.hasBattery ? "\(snap.batteryPercent)%" : "交流电",
                            color: snap.isCharging ? IslandTheme.greenBright : (snap.isLowBattery ? IslandTheme.amber : .white.opacity(0.85))
                        )
                        statusChip(
                            label: snap.network.title,
                            color: snap.network.isConnected ? IslandTheme.blue : IslandTheme.red
                        )
                        statusChip(
                            label: snap.isMuted ? "静音" : "\(snap.volumePercent)%",
                            color: snap.isMuted ? .white.opacity(0.45) : .white.opacity(0.85)
                        )
                    }
                }
                Spacer(minLength: 0)
            }

            // Card 1: Volume Slider + Mute Toggle
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Button(action: { systemEvents.toggleSystemMute() }) {
                        Image(systemName: volumeIcon(for: snap))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(snap.isMuted ? IslandTheme.red : .white.opacity(0.90))
                            .frame(width: 24, height: 24)
                            .background(
                                Circle().fill(snap.isMuted ? IslandTheme.red.opacity(0.18) : Color.white.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(snap.isMuted ? "取消静音" : "点击静音")

                    VStack(alignment: .leading, spacing: 1) {
                        Text(snap.outputDeviceName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Text(snap.isMuted ? "已静音" : "输出音量 \(snap.volumePercent)%")
                            .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.52))
                    }

                    Spacer()

                    Button(action: {
                        onDismiss()
                        controller.openSoundSettings()
                    }) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.52))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("打开声音设置")
                }

                DuoVolumeSlider(
                    value: Binding(
                        get: { Double(snap.effectiveVolume) },
                        set: { systemEvents.setSystemVolume(Float($0)) }
                    ),
                    isDisabled: !snap.canControlVolume
                )
            }
            .padding(10)
            .background(cardBackground)

            // Card 2: Battery & Power Details
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(batteryAccent(for: snap).opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: snap.isCharging ? "bolt.fill" : (snap.isOnAC ? "powerplug.fill" : "battery.75percent"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(batteryAccent(for: snap))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(snap.hasBattery ? "电池 \(snap.batteryPercent)%" : "外接电源")
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.92))
                        if let watts = snap.adapterWatts, snap.isOnAC {
                            Text("\(watts)W")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(IslandTheme.greenBright)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(IslandTheme.green.opacity(0.18)))
                        }
                    }
                    Text(batterySubtitle(for: snap))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(1)
                }

                Spacer()

                Button(action: {
                    onDismiss()
                    controller.openBatterySettings()
                }) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.40))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .background(cardBackground)

            // Card 3: Network & Wi-Fi Signal Details
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((snap.network.isConnected ? IslandTheme.blue : IslandTheme.red).opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: networkSymbol(for: snap.network))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(snap.network.isConnected ? IslandTheme.blue : IslandTheme.red)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.network.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(snap.network.signalDescription)
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(1)
                }

                Spacer()

                Button(action: {
                    onDismiss()
                    controller.openNetworkSettings()
                }) {
                    Text("设置")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(IslandTheme.blue.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .background(cardBackground)

            // Footer: One-click toggle for macOS native Wi-Fi / Battery / Sound menu bar icons
            HStack {
                Button(action: {
                    controller.toggleSystemMenuBarIcons(hide: !controller.systemIconsHidden)
                }) {
                    HStack(spacing: 4.5) {
                        Image(systemName: controller.systemIconsHidden ? "eye" : "eye.slash")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(controller.systemIconsHidden ? "恢复系统 Wi-Fi/电量/音量图标" : "隐藏系统 Wi-Fi/电量/音量图标")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.64))
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.top, 1)
        }
        .padding(12)
        .frame(width: 286, height: 294)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.08, green: 0.085, blue: 0.10).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Color.white.opacity(0.13), lineWidth: 0.75)
                )
        )
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.white.opacity(0.055))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.55)
            )
    }

    private func statusChip(label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.07)))
    }

    private func volumeIcon(for snap: DuoStatusSnapshot) -> String {
        if snap.isMuted || snap.effectiveVolume <= 0.005 { return "speaker.slash.fill" }
        if snap.effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
        if snap.effectiveVolume < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func batteryAccent(for snap: DuoStatusSnapshot) -> Color {
        if snap.isCharging || (snap.isOnAC && snap.batteryPercent >= 99) { return IslandTheme.greenBright }
        if snap.isLowBattery { return snap.batteryPercent <= 10 ? IslandTheme.red : IslandTheme.amber }
        return .white.opacity(0.85)
    }

    private func batterySubtitle(for snap: DuoStatusSnapshot) -> String {
        if !snap.hasBattery { return "正在使用电源适配器" }
        if snap.isOnAC {
            if snap.batteryPercent >= 99 { return "已充满 · 电源适配器供电中" }
            if let mins = snap.timeToFullMinutes, mins > 0 {
                return "充电中 · 约 \(formatMinutes(mins)) 充满"
            }
            return "正在充电"
        }
        if let mins = snap.timeRemainingMinutes, mins > 0 {
            return "使用电池 · 预计剩余 \(formatMinutes(mins))"
        }
        return "使用电池供电"
    }

    private func networkSymbol(for net: DuoNetworkKind) -> String {
        switch net {
        case .wifi: return "wifi"
        case .ethernet: return "network"
        case .other: return "globe"
        case .offline: return "wifi.slash"
        }
    }

    private func formatMinutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 { return "\(h)小时\(m)分" }
        return "\(m)分钟"
    }
}

private struct DuoVolumeSlider: View {
    @Binding var value: Double
    let isDisabled: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let clamped = min(1, max(0, value))
            let fillW = max(10, width * clamped)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 10)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.82), Color.white],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillW, height: 10)
                    .opacity(isDisabled ? 0.35 : 1.0)

                // 4 subtle tick marks matching the 4 dots on the Duo status ring
                HStack(spacing: 0) {
                    Spacer()
                    ForEach(0..<3, id: \.self) { _ in
                        Rectangle()
                            .fill(Color.black.opacity(0.22))
                            .frame(width: 1, height: 6)
                        Spacer()
                    }
                }
                .frame(width: width, height: 10)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard !isDisabled else { return }
                        let pct = min(1.0, max(0.0, drag.location.x / width))
                        value = pct
                    }
            )
        }
        .frame(height: 14)
    }
}
