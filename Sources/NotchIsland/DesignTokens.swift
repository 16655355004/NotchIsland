import AppKit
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
    static let tabSwitch: Animation = .spring(response: 0.25, dampingFraction: 0.88)
    static let expandSpring: Animation = .spring(response: 0.36, dampingFraction: 0.86)
    static let collapseSpring: Animation = .spring(response: 0.26, dampingFraction: 0.90)
    static let reducedMotionFade: Animation = .easeOut(duration: 0.14)
    static let microFade: Animation = .easeOut(duration: 0.18)

    @MainActor
    static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @MainActor
    static var resolvedExpand: Animation {
        prefersReducedMotion ? reducedMotionFade : expandSpring
    }

    @MainActor
    static var resolvedCollapse: Animation {
        prefersReducedMotion ? reducedMotionFade : collapseSpring
    }

    @MainActor
    static var resolvedTabSwitch: Animation {
        prefersReducedMotion ? reducedMotionFade : tabSwitch
    }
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

/// Zero-lag AppKit coordinate pointer tracker for scrollable vertical lists.
/// Replaces per-row SwiftUI `.onHover` modifiers that cause NSTrackingArea & full-view re-render storms
/// inside non-activating panels under 120Hz smooth scrolling.
struct ScrollListPointerTracker: NSViewRepresentable {
    let itemCount: Int
    let rowStride: CGFloat
    let topPadding: CGFloat
    var suppressDuringScroll: Bool = true
    let onHitIndexChanged: (Int?) -> Void

    func makeNSView(context: Context) -> ScrollPointerTrackerNSView {
        let view = ScrollPointerTrackerNSView()
        view.configure(
            itemCount: itemCount,
            columns: 1,
            rowStride: rowStride,
            columnSpacing: 0,
            horizontalPadding: 0,
            topPadding: topPadding,
            suppressDuringScroll: suppressDuringScroll,
            onHitIndexChanged: onHitIndexChanged
        )
        return view
    }

    func updateNSView(_ nsView: ScrollPointerTrackerNSView, context: Context) {
        nsView.configure(
            itemCount: itemCount,
            columns: 1,
            rowStride: rowStride,
            columnSpacing: 0,
            horizontalPadding: 0,
            topPadding: topPadding,
            suppressDuringScroll: suppressDuringScroll,
            onHitIndexChanged: onHitIndexChanged
        )
    }

    static func dismantleNSView(_ nsView: ScrollPointerTrackerNSView, coordinator: ()) {
        nsView.teardown()
    }
}

/// Zero-lag AppKit coordinate pointer tracker for scrollable 2D grids (MiniTaskDock / QuickApps).
struct ScrollGridPointerTracker: NSViewRepresentable {
    let itemCount: Int
    let columns: Int
    let rowStride: CGFloat
    let columnSpacing: CGFloat
    let horizontalPadding: CGFloat
    let topPadding: CGFloat
    var suppressDuringScroll: Bool = true
    let onHitIndexChanged: (Int?) -> Void

    func makeNSView(context: Context) -> ScrollPointerTrackerNSView {
        let view = ScrollPointerTrackerNSView()
        view.configure(
            itemCount: itemCount,
            columns: columns,
            rowStride: rowStride,
            columnSpacing: columnSpacing,
            horizontalPadding: horizontalPadding,
            topPadding: topPadding,
            suppressDuringScroll: suppressDuringScroll,
            onHitIndexChanged: onHitIndexChanged
        )
        return view
    }

    func updateNSView(_ nsView: ScrollPointerTrackerNSView, context: Context) {
        nsView.configure(
            itemCount: itemCount,
            columns: columns,
            rowStride: rowStride,
            columnSpacing: columnSpacing,
            horizontalPadding: horizontalPadding,
            topPadding: topPadding,
            suppressDuringScroll: suppressDuringScroll,
            onHitIndexChanged: onHitIndexChanged
        )
    }

    static func dismantleNSView(_ nsView: ScrollPointerTrackerNSView, coordinator: ()) {
        nsView.teardown()
    }
}

final class ScrollPointerTrackerNSView: NSView {
    private var itemCount: Int = 0
    private var columns: Int = 1
    private var rowStride: CGFloat = 40
    private var columnSpacing: CGFloat = 0
    private var horizontalPadding: CGFloat = 0
    private var topPadding: CGFloat = 0
    private var suppressDuringScroll: Bool = true
    private var onHitIndexChanged: ((Int?) -> Void)?

    private var trackingArea: NSTrackingArea?
    nonisolated(unsafe) private var localMonitor: Any?
    nonisolated(unsafe) private var globalMonitor: Any?
    nonisolated(unsafe) private var scrollBoundsObserver: NSObjectProtocol?
    private weak var observedClipView: NSClipView?

    private var lastReportedIndex: Int?
    private var hasReportedOnce = false
    private var isScrollSuppressed = false
    private var scrollSettleWorkItem: DispatchWorkItem?
    private var lastMouseScreenLocation: NSPoint = .zero

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func configure(
        itemCount: Int,
        columns: Int,
        rowStride: CGFloat,
        columnSpacing: CGFloat,
        horizontalPadding: CGFloat,
        topPadding: CGFloat,
        suppressDuringScroll: Bool,
        onHitIndexChanged: @escaping (Int?) -> Void
    ) {
        let countChanged = self.itemCount != itemCount || self.columns != columns
        self.itemCount = itemCount
        self.columns = max(1, columns)
        self.rowStride = rowStride
        self.columnSpacing = columnSpacing
        self.horizontalPadding = horizontalPadding
        self.topPadding = topPadding
        self.suppressDuringScroll = suppressDuringScroll
        self.onHitIndexChanged = onHitIndexChanged
        if countChanged && !isScrollSuppressed {
            DispatchQueue.main.async { [weak self] in
                self?.recomputeHitIndex(forceNotify: false)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitors()
            attachScrollObserverIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.attachScrollObserverIfNeeded()
                self?.recomputeHitIndex(forceNotify: false)
            }
        } else {
            teardown()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        attachScrollObserverIfNeeded()
    }

    override func mouseEntered(with event: NSEvent) {
        if !isScrollSuppressed {
            recomputeHitIndex(forceNotify: false)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        handlePointerMoved()
    }

    override func mouseExited(with event: NSEvent) {
        reportIndex(nil)
    }

    private func handlePointerMoved() {
        let pt = NSEvent.mouseLocation
        let movedEnough = abs(pt.x - lastMouseScreenLocation.x) > 1.5 || abs(pt.y - lastMouseScreenLocation.y) > 1.5
        lastMouseScreenLocation = pt
        if isScrollSuppressed && !movedEnough {
            return
        }
        if movedEnough && isScrollSuppressed {
            isScrollSuppressed = false
            scrollSettleWorkItem?.cancel()
            scrollSettleWorkItem = nil
        }
        recomputeHitIndex(forceNotify: false)
    }

    private func handleScrollActivity() {
        if !suppressDuringScroll {
            recomputeHitIndex(forceNotify: false)
            return
        }
        isScrollSuppressed = true
        scrollSettleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scrollSettleWorkItem = nil
                self.isScrollSuppressed = false
                self.recomputeHitIndex(forceNotify: false)
            }
        }
        scrollSettleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.085, execute: work)
    }

    func recomputeHitIndex(forceNotify: Bool) {
        guard let window, window.isVisible, itemCount > 0, rowStride > 0 else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let screenPt = NSEvent.mouseLocation
        let winPt = window.convertPoint(fromScreen: screenPt)
        let localPt = convert(winPt, from: nil)

        guard visibleRect.contains(localPt) else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let adjustedY = localPt.y - topPadding
        guard adjustedY >= 0 else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let row = Int(floor(adjustedY / rowStride))
        guard row >= 0 else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let idx: Int
        if columns == 1 {
            idx = row
        } else {
            let contentWidth = bounds.width - horizontalPadding * 2
            guard contentWidth > 1 else {
                reportIndex(nil, force: forceNotify)
                return
            }
            let adjustedX = localPt.x - horizontalPadding
            guard adjustedX >= 0, adjustedX <= contentWidth else {
                reportIndex(nil, force: forceNotify)
                return
            }
            let colStride = (contentWidth + columnSpacing) / CGFloat(columns)
            guard colStride > 0 else {
                reportIndex(nil, force: forceNotify)
                return
            }
            let col = Int(floor(adjustedX / colStride))
            guard col >= 0, col < columns else {
                reportIndex(nil, force: forceNotify)
                return
            }
            idx = row * columns + col
        }

        if idx >= 0 && idx < itemCount {
            reportIndex(idx, force: forceNotify)
        } else {
            reportIndex(nil, force: forceNotify)
        }
    }

    private func reportIndex(_ index: Int?, force: Bool = false) {
        if !force && hasReportedOnce && index == lastReportedIndex {
            return
        }
        hasReportedOnce = true
        lastReportedIndex = index
        onHitIndexChanged?(index)
    }

    private func installMonitors() {
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.type == .scrollWheel {
                        self?.handleScrollActivity()
                    } else {
                        self?.handlePointerMoved()
                    }
                }
                return event
            }
        }
        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.type == .scrollWheel {
                        self?.handleScrollActivity()
                    } else {
                        self?.handlePointerMoved()
                    }
                }
            }
        }
    }

    private func attachScrollObserverIfNeeded() {
        guard let clipView = enclosingScrollView?.contentView, clipView !== observedClipView else {
            return
        }
        if let obs = scrollBoundsObserver {
            NotificationCenter.default.removeObserver(obs)
            scrollBoundsObserver = nil
        }
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScrollActivity()
            }
        }
    }

    func teardown() {
        scrollSettleWorkItem?.cancel()
        scrollSettleWorkItem = nil
        isScrollSuppressed = false
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
            self.scrollBoundsObserver = nil
        }
        observedClipView = nil
    }

    deinit {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
        }
    }
}
