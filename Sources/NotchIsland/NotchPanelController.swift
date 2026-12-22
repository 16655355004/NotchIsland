import AppKit
import SwiftUI
import Combine

enum IslandTab: String, CaseIterable, Identifiable {
    case shortcuts = "快捷"
    case agy = "AGY"
    case radar = "雷达"
    case overview = "概览"
    case clipboard = "剪贴板"
    case shelf = "中转"
    case notes = "便签"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .shortcuts: return "square.grid.2x2"
        case .agy: return "sparkles"
        case .radar: return "dot.radiowaves.left.and.right"
        case .overview: return "chart.xyaxis.line"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray.and.arrow.down"
        case .notes: return "note.text"
        }
    }

    var activeIconName: String {
        switch self {
        case .shortcuts: return "square.grid.2x2.fill"
        case .agy: return "sparkles"
        case .radar: return "dot.radiowaves.left.and.right"
        case .overview: return "chart.xyaxis.line"
        case .clipboard: return "doc.on.clipboard.fill"
        case .shelf: return "tray.and.arrow.down.fill"
        case .notes: return "note.text"
        }
    }
}

enum IslandMode: Equatable {
    case collapsed
    case liveActivity
    case systemHUD
    case toast
    case taskDock
    case expanded
}

@MainActor
final class IslandState: ObservableObject {
    @Published var mode: IslandMode = .collapsed
    @Published var isShellVisible: Bool = false
    @Published var isPinned: Bool = false
    @Published var activeTab: IslandTab = .agy {
        willSet {
            guard newValue != activeTab,
                  let oldIdx = IslandTab.allCases.firstIndex(of: activeTab),
                  let newIdx = IslandTab.allCases.firstIndex(of: newValue) else { return }
            tabSwitchForward = newIdx >= oldIdx
        }
    }
    private(set) var tabSwitchForward: Bool = true
    @Published var activeAlert: AgyAlertEvent?
    @Published var activeDownload: DownloadedFileEvent?
    @Published var activeSystemHUD: SystemHUDEvent?
    @Published var isExternalFileDragTargeted: Bool = false
    @Published var isPreviewingAgyLive: Bool = false
    @Published var previewLiveStartedAt: Date?
    @Published var liveAnimationStyle: LiveNotchAnimationStyle
    @Published var geometry: NotchGeometry

    var isExpanded: Bool { mode == .expanded }
    var isShowingToast: Bool { mode == .toast }

    init(geometry: NotchGeometry, liveAnimationStyle: LiveNotchAnimationStyle = .notchHalo, activeTab: IslandTab = .agy) {
        self.geometry = geometry
        self.liveAnimationStyle = liveAnimationStyle
        self.activeTab = activeTab
    }
}

final class NonActivatingNotchPanel: NSPanel {
    var allowKeyWindow: Bool = false

    override var canBecomeKey: Bool { allowKeyWindow }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class NotchPanelController: NSObject {
    let state: IslandState
    let services: IslandServices

    var metricsMonitor: SystemMetricsMonitor { services.metrics }
    var clipboardMonitor: ClipboardMonitor { services.clipboard }
    var fileShelfStore: FileShelfStore { services.fileShelf }
    var notesStore: NotesStore { services.notes }
    var agyMonitor: AntigravityMonitor { services.agyMonitor }
    var agyChat: AntigravityChatService { services.agyChat }
    var agyQuota: AntigravityQuotaService { services.agyQuota }
    var agyEnv: AgyEnvironmentManager { services.agyEnv }
    var updater: AppUpdaterService { services.updater }
    var portMonitor: PortMonitor { services.portMonitor }
    var systemEventsMonitor: SystemEventsMonitor { services.systemEvents }
    var downloadsMonitor: DownloadsMonitor { services.downloadsMonitor }
    var focusTimer: FocusTimerManager { services.focusTimer }

    var liveNotchAnimationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(liveNotchAnimationEnabled, forKey: liveAnimKey)
            syncLiveActivityState()
        }
    }

    var liveAnimationStyle: LiveNotchAnimationStyle {
        didSet {
            UserDefaults.standard.set(liveAnimationStyle.rawValue, forKey: liveAnimStyleKey)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                state.liveAnimationStyle = liveAnimationStyle
            }
        }
    }

    var displayPlacementMode: DisplayPlacementMode {
        didSet {
            UserDefaults.standard.set(displayPlacementMode.rawValue, forKey: displayModeKey)
            repositionForCurrentScreen()
        }
    }

    var hoverDelayEnabled: Bool {
        didSet {
            UserDefaults.standard.set(hoverDelayEnabled, forKey: hoverDelayKey)
        }
    }

    var pauseHoverInFullscreen: Bool {
        didSet {
            UserDefaults.standard.set(pauseHoverInFullscreen, forKey: fullscreenPauseKey)
        }
    }

    var defaultTab: IslandTab {
        didSet {
            UserDefaults.standard.set(defaultTab.rawValue, forKey: defaultTabKey)
            state.activeTab = defaultTab
        }
    }

    /// When enabled, hovering over the notch keeps the Dynamic Island collapsed and floats
    /// the live Mini Task Window Dock directly beneath the notch instead.
    var preferTaskWindowDock: Bool {
        didSet {
            UserDefaults.standard.set(preferTaskWindowDock, forKey: preferTaskDockKey)
        }
    }

    private let liveAnimKey = "com.dwh.NotchIsland.liveNotchAnimationEnabled"
    private let liveAnimStyleKey = "com.dwh.NotchIsland.liveAnimationStyle"
    private let displayModeKey = "com.dwh.NotchIsland.displayPlacementMode"
    private let hoverDelayKey = "com.dwh.NotchIsland.hoverDelayEnabled"
    private let fullscreenPauseKey = "com.dwh.NotchIsland.pauseHoverInFullscreen"
    private let defaultTabKey = "com.dwh.NotchIsland.defaultTab"
    private let preferTaskDockKey = "com.dwh.NotchIsland.preferTaskWindowDock"
    private var panel: NonActivatingNotchPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var openDelayWorkItem: DispatchWorkItem?
    private var closeDelayWorkItem: DispatchWorkItem?
    private var pendingModeTransitionWorkItem: DispatchWorkItem?
    private var pendingTargetMode: IslandMode?
    private var hideShellWorkItem: DispatchWorkItem?
    private var orderOutWorkItem: DispatchWorkItem?
    private var toastDismissWorkItem: DispatchWorkItem?
    private var systemHUDDismissWorkItem: DispatchWorkItem?
    private var liveActivityReconcileTimer: Timer?
    private var inlineBannerClearWorkItem: DispatchWorkItem?
    private var previewLiveEndWorkItem: DispatchWorkItem?
    private var expandedPollTimer: Timer?
    private var interactiveActivityToken: NSObjectProtocol?
    private var isStatusMenuOpen = false
    private var cachedFullscreenResult: (value: Bool, timestamp: Date)?
    private var screenObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    private var isPreviewingLiveActivity = false
    private var isEditingText = false
    private var isPresentingModalPanel = false
    private var isDraggingOutFromShelf = false
    private var lastIdleDragChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var isDraggingExternalFiles = false
    private var recentAlertFingerprints: [String: Date] = [:]

    init(services: IslandServices) {
        if UserDefaults.standard.object(forKey: liveAnimKey) == nil {
            self.liveNotchAnimationEnabled = true
        } else {
            self.liveNotchAnimationEnabled = UserDefaults.standard.bool(forKey: liveAnimKey)
        }

        let resolvedAnimStyle: LiveNotchAnimationStyle
        if let savedStyle = UserDefaults.standard.string(forKey: liveAnimStyleKey),
           let parsedStyle = LiveNotchAnimationStyle(rawValue: savedStyle) {
            resolvedAnimStyle = parsedStyle
        } else {
            resolvedAnimStyle = .notchHalo
        }
        self.liveAnimationStyle = resolvedAnimStyle

        if let savedMode = UserDefaults.standard.string(forKey: displayModeKey),
           let parsed = DisplayPlacementMode(rawValue: savedMode) {
            self.displayPlacementMode = parsed
        } else {
            self.displayPlacementMode = .builtInNotchPreferred
        }

        if UserDefaults.standard.object(forKey: hoverDelayKey) == nil {
            self.hoverDelayEnabled = true
        } else {
            self.hoverDelayEnabled = UserDefaults.standard.bool(forKey: hoverDelayKey)
        }

        if UserDefaults.standard.object(forKey: fullscreenPauseKey) == nil {
            self.pauseHoverInFullscreen = true
        } else {
            self.pauseHoverInFullscreen = UserDefaults.standard.bool(forKey: fullscreenPauseKey)
        }

        let resolvedDefaultTab: IslandTab
        if let savedTabRaw = UserDefaults.standard.string(forKey: defaultTabKey),
           let parsedTab = IslandTab(rawValue: savedTabRaw) {
            resolvedDefaultTab = parsedTab
        } else {
            resolvedDefaultTab = .agy
        }
        self.defaultTab = resolvedDefaultTab
        self.preferTaskWindowDock = UserDefaults.standard.bool(forKey: preferTaskDockKey)

        self.services = services
        self.state = IslandState(
            geometry: NotchGeometry.resolve(mode: displayPlacementMode),
            liveAnimationStyle: resolvedAnimStyle,
            activeTab: resolvedDefaultTab
        )
        super.init()

        agyMonitor.onNewAlert = { [weak self] alert in
            self?.agyQuota.schedulePostTaskRefresh()
            self?.presentAlert(alert)
        }
        agyChat.onChatEventAlert = { [weak self] alert in
            self?.agyQuota.schedulePostTaskRefresh()
            self?.presentAlert(alert)
        }
        agyQuota.onQuotaAlert = { [weak self] alert in
            self?.presentAlert(alert, bypassDedupe: true)
        }
        systemEventsMonitor.onSystemEvent = { [weak self] event in
            self?.presentSystemHUD(event)
        }
        downloadsMonitor.onDownloadCompleted = { [weak self] event in
            self?.handleDownloadCompleted(event)
        }
        focusTimer.onCompleted = { [weak self] label, mins in
            let alert = AgyAlertEvent(
                id: UUID().uuidString,
                conversationId: "focus-timer-\(UUID().uuidString)",
                kind: .success,
                title: "\(label)完成",
                subtitle: "已完成 \(mins) 分钟专注倒计时，休息一下吧",
                workspace: "FocusTimer",
                timestamp: Date().timeIntervalSince1970
            )
            self?.presentAlert(alert, bypassDedupe: true)
        }

        // Observe Antigravity running status & Focus Timer to automatically show/hide Live Activity notch ears
        agyMonitor.$sessions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncLiveActivityState()
            }
            .store(in: &cancellables)

        agyChat.$isStreaming
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncLiveActivityState()
            }
            .store(in: &cancellables)

        focusTimer.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncLiveActivityState()
            }
            .store(in: &cancellables)

        focusTimer.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncLiveActivityState()
            }
            .store(in: &cancellables)

        services.nowPlaying.$isPlaying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncLiveActivityState()
            }
            .store(in: &cancellables)

        services.windowTasks.$windows
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.state.mode == .taskDock else { return }
                self.syncPanelMousePassThrough()
            }
            .store(in: &cancellables)
    }

    var shouldShowLiveActivity: Bool {
        if isPreviewingLiveActivity { return true }
        guard liveNotchAnimationEnabled else { return false }
        return agyMonitor.isActivelyWorking || agyChat.isStreaming || focusTimer.isActive || services.nowPlaying.isPlaying
    }

    func start() {
        setupPanel()
        setupMouseTracking()
        setupKeyboardShortcuts()
        setupScreenObserver()
        setupWorkspaceObservers()
        systemEventsMonitor.start()
        downloadsMonitor.start()
        agyQuota.startMonitoring()
        services.nowPlaying.start()
        syncLiveActivityState()

        startLiveActivityReconcileTimer()
    }

    private func startLiveActivityReconcileTimer() {
        liveActivityReconcileTimer?.invalidate()
        // Safety net: periodically reconcile the live-activity notch with the real task state so a
        // transient HUD (volume / audio device / charging) can never leave it hidden or stuck.
        let reconcileTimer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncLiveActivityState()
            }
        }
        reconcileTimer.tolerance = 1.2
        RunLoop.main.add(reconcileTimer, forMode: .common)
        liveActivityReconcileTimer = reconcileTimer
    }

    func stop() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        expandedPollTimer?.invalidate()
        expandedPollTimer = nil
        isStatusMenuOpen = false
        endInteractiveActivityAssertion()
        openDelayWorkItem?.cancel()
        closeDelayWorkItem?.cancel()
        pendingModeTransitionWorkItem?.cancel()
        pendingTargetMode = nil
        hideShellWorkItem?.cancel()
        orderOutWorkItem?.cancel()
        toastDismissWorkItem?.cancel()
        systemHUDDismissWorkItem?.cancel()
        inlineBannerClearWorkItem?.cancel()
        previewLiveEndWorkItem?.cancel()
        cancellables.removeAll()
        services.stopAll()
        panel?.orderOut(nil)
    }

    func openTab(_ tab: IslandTab, pin: Bool = true) {
        if displayPlacementMode == .followMouseScreen {
            repositionForCurrentScreen()
        }
        if state.mode == .expanded {
            withAnimation(IslandMotion.resolvedTabSwitch) {
                state.activeTab = tab
            }
        } else {
            state.activeTab = tab
        }
        if pin {
            state.isPinned = true
        }
        agyMonitor.setLiveTranscriptActive(tab == .agy)
        if tab == .agy {
            agyEnv.refreshStatus()
            if agyEnv.isCliInstalled {
                agyQuota.refreshIfStale()
            }
        }
        if state.mode != .expanded {
            expand(preserveCurrentTab: true)
        }
        if tab != .notes && tab != .agy && tab != .clipboard {
            deactivateKeyboardFocus()
        }
    }

    func askGeminiFromSelection(_ text: String) {
        agyChat.stageDraftPrompt(text, autoSend: true)
        openTab(.agy, pin: true)
    }

    func toggleManualExpand() {
        if state.mode == .expanded {
            state.isPinned = false
            collapse()
        } else {
            if displayPlacementMode == .followMouseScreen {
                repositionForCurrentScreen()
            }
            state.isPinned = true
            expand()
        }
    }

    func setStatusMenuOpen(_ open: Bool) {
        isStatusMenuOpen = open
        if open {
            cancelPendingHoverExpand()
            syncInteractiveActivityAssertion()
        } else {
            syncInteractiveActivityAssertion()
        }
        syncPanelMousePassThrough()
    }

    func togglePin() {
        state.isPinned.toggle()
        if !state.isPinned {
            handleMouseLocation(NSEvent.mouseLocation)
        }
    }

    func selectTab(_ tab: IslandTab) {
        if state.mode == .expanded {
            withAnimation(IslandMotion.resolvedTabSwitch) {
                state.activeTab = tab
            }
        } else {
            state.activeTab = tab
        }
        agyMonitor.setLiveTranscriptActive(state.mode == .expanded && tab == .agy)
        if state.mode == .expanded && tab == .agy {
            agyEnv.refreshStatus()
            if agyEnv.isCliInstalled {
                agyQuota.refreshIfStale()
            }
        }
        if state.mode == .expanded && tab == .radar {
            services.resetRadar.refreshIfStale()
        }
        if tab != .notes && tab != .agy && tab != .clipboard {
            deactivateKeyboardFocus()
        }
    }

    func activateKeyboardFocus() {
        isEditingText = true
        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        panel?.allowKeyWindow = true
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEditingText, self.state.mode == .expanded else { return }
            self.panel?.makeKeyAndOrderFront(nil)
            if let tv = self.panel?.firstResponder as? NSTextView {
                tv.updateInsertionPointStateAndRestartTimer(true)
                tv.needsDisplay = true
            }
        }
    }

    func deactivateKeyboardFocus() {
        isEditingText = false
        panel?.allowKeyWindow = false
        if panel?.isKeyWindow == true {
            panel?.makeFirstResponder(nil)
            panel?.resignKey()
        }
    }

    /// Only block hover-collapse while the user actually has unsent text or active IME composition in a focused editor.
    private var shouldKeepOpenForTextEditing: Bool {
        guard isEditingText else { return false }
        guard let panel, panel.isKeyWindow else { return false }
        guard let tv = panel.firstResponder as? NSTextView else { return false }
        return !tv.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tv.hasMarkedText()
    }

    func setDraggingOutFromShelf(_ dragging: Bool) {
        isDraggingOutFromShelf = dragging
        if dragging {
            closeDelayWorkItem?.cancel()
            closeDelayWorkItem = nil
        } else {
            handleMouseLocation(NSEvent.mouseLocation)
        }
    }

    // MARK: - Google Live Activity Notch Ears Control
    func syncLiveActivityState() {
        // Recover from an orphaned HUD (its dismiss timer was cancelled without a follow-up transition).
        if state.mode == .systemHUD, systemHUDDismissWorkItem == nil {
            state.activeSystemHUD = nil
            if shouldShowLiveActivity {
                enterLiveActivity()
            } else {
                retractToCompletelyHidden()
            }
            return
        }
        guard pendingModeTransitionWorkItem == nil else { return }
        guard state.mode == .collapsed || state.mode == .liveActivity else { return }

        if shouldShowLiveActivity {
            if state.mode != .liveActivity {
                enterLiveActivity()
            }
        } else {
            if state.mode == .liveActivity {
                retractToCompletelyHidden()
            }
        }
    }

    func previewGoogleLiveActivity() {
        previewLiveEndWorkItem?.cancel()
        isPreviewingLiveActivity = true
        state.previewLiveStartedAt = Date()
        state.isPreviewingAgyLive = true
        if state.mode == .expanded || state.mode == .toast {
            state.isPinned = false
            collapse()
        } else {
            enterLiveActivity()
        }
        let endWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPreviewingLiveActivity = false
                self.state.isPreviewingAgyLive = false
                self.state.previewLiveStartedAt = nil
                self.syncLiveActivityState()
            }
        }
        previewLiveEndWorkItem = endWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5, execute: endWork)
    }

    /// Returns the exact on-screen interactive bounds for the given mode, or `nil` when pure click-through.
    private func interactiveRect(for mode: IslandMode) -> NSRect? {
        switch mode {
        case .collapsed, .liveActivity, .systemHUD:
            return nil
        case .toast:
            return state.geometry.toastInteractiveRect
        case .taskDock:
            return state.geometry.taskDockInteractiveRect(windowCount: services.windowTasks.windows.count)
        case .expanded:
            return state.geometry.expandedInteractiveRect
        }
    }

    /// Dynamically toggles `panel.ignoresMouseEvents` so transparent areas of the fixed-size `NSPanel`
    /// never block clicks, scrolling, or drags on underlying windows (especially during `.toast` and `.taskDock`,
    /// and within the shadow padding around `.expanded`).
    private func syncPanelMousePassThrough(
        for targetMode: IslandMode? = nil,
        at location: NSPoint = NSEvent.mouseLocation,
        forceModeUpdate: Bool = false
    ) {
        guard let panel else { return }
        let mode = targetMode ?? pendingTargetMode ?? state.mode

        guard let rect = interactiveRect(for: mode) else {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            return
        }

        if isStatusMenuOpen && mode == .toast {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            return
        }

        // Preserve in-progress clicks/drags started either inside our panel or in an underlying app,
        // except when explicitly dropping files into the shelf or dragging files out onto underlying windows.
        if !forceModeUpdate && NSEvent.pressedMouseButtons != 0 && !isDraggingExternalFiles && !isDraggingOutFromShelf {
            return
        }

        let isInside: Bool
        if isDraggingExternalFiles && mode == .expanded {
            isInside = state.geometry.expandedHitRect.contains(location)
        } else {
            isInside = rect.contains(location)
        }

        let shouldIgnore = !isInside
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }

    private func transitionShell(
        to targetMode: IslandMode,
        animation: Animation,
        ignoresMouseEvents: Bool
    ) {
        pendingModeTransitionWorkItem?.cancel()
        pendingModeTransitionWorkItem = nil
        pendingTargetMode = nil
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        orderOutWorkItem?.cancel()
        orderOutWorkItem = nil

        if ignoresMouseEvents {
            panel?.ignoresMouseEvents = true
        } else {
            syncPanelMousePassThrough(for: targetMode, at: NSEvent.mouseLocation, forceModeUpdate: true)
        }
        panel?.orderFrontRegardless()
        syncInteractiveActivityAssertion(forceActive: targetMode != .collapsed && targetMode != .liveActivity)

        if !state.isShellVisible {
            pendingTargetMode = targetMode
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.isShellVisible = true
            }
            let transitionWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingModeTransitionWorkItem = nil
                    self.pendingTargetMode = nil
                    guard self.state.isShellVisible else { return }
                    withAnimation(animation) {
                        self.state.mode = targetMode
                    }
                    if ignoresMouseEvents {
                        self.panel?.ignoresMouseEvents = true
                    } else {
                        self.syncPanelMousePassThrough(for: targetMode, at: NSEvent.mouseLocation, forceModeUpdate: true)
                    }
                }
            }
            pendingModeTransitionWorkItem = transitionWork
            DispatchQueue.main.async(execute: transitionWork)
        } else if state.mode != targetMode {
            withAnimation(animation) {
                state.mode = targetMode
            }
        }
    }

    private func enterLiveActivity() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeAlert = nil
        state.activeDownload = nil

        let animation: Animation = state.isShellVisible
            ? .spring(response: 0.34, dampingFraction: 0.82)
            : .spring(response: 0.36, dampingFraction: 0.80)
        // Switch mode first, then clear the HUD payload: clearing it first made the view fall back to
        // `.collapsed` instantly (no animation) and the live activity could fail to reappear.
        transitionShell(to: .liveActivity, animation: animation, ignoresMouseEvents: true)
        withAnimation(animation) {
            state.activeSystemHUD = nil
        }
    }

    private func retractToCompletelyHidden() {
        pendingModeTransitionWorkItem?.cancel()
        pendingModeTransitionWorkItem = nil
        pendingTargetMode = nil
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        orderOutWorkItem?.cancel()
        orderOutWorkItem = nil

        panel?.ignoresMouseEvents = true

        // Keep App Nap suppressed until the retract spring + fade-out + orderOut complete
        // so background CoreAnimation / SwiftUI commits never freeze mid-collapse.
        syncInteractiveActivityAssertion(forceActive: true)

        withAnimation(IslandMotion.resolvedCollapse) {
            state.mode = .collapsed
        }

        let hideWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .collapsed else { return }
                self.hideShellWorkItem = nil
                withAnimation(.easeOut(duration: 0.08)) {
                    self.state.isShellVisible = false
                    self.state.activeAlert = nil
                    self.state.activeDownload = nil
                    self.state.activeSystemHUD = nil
                }

                let orderOutWork = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.orderOutWorkItem = nil
                        guard !self.state.isShellVisible && self.state.mode == .collapsed else { return }
                        self.panel?.orderOut(nil)
                        self.syncInteractiveActivityAssertion()
                    }
                }
                self.orderOutWorkItem = orderOutWork
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: orderOutWork)
            }
        }
        hideShellWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.27, execute: hideWork)
    }

    // MARK: - Native System Live Events HUD (Charging / Audio / Volume)
    func presentSystemHUD(_ event: SystemHUDEvent) {
        guard state.mode != .expanded && state.mode != .taskDock else { return }

        if state.mode == .toast {
            if case .volume = event.kind {
                toastDismissWorkItem?.cancel()
                toastDismissWorkItem = nil
                state.activeAlert = nil
                state.activeDownload = nil
            } else {
                return
            }
        }

        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil

        state.activeSystemHUD = event
        let animation: Animation = state.isShellVisible
            ? .spring(response: 0.28, dampingFraction: 0.82)
            : .spring(response: 0.30, dampingFraction: 0.80)
        transitionShell(to: .systemHUD, animation: animation, ignoresMouseEvents: true)

        let dismissWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.systemHUDDismissWorkItem = nil
                guard self.state.mode == .systemHUD else {
                    // HUD was displaced by another transition; make sure the live activity is reconciled.
                    self.state.activeSystemHUD = nil
                    self.syncLiveActivityState()
                    return
                }
                if self.shouldShowLiveActivity {
                    self.enterLiveActivity()
                } else {
                    self.retractToCompletelyHidden()
                }
            }
        }
        systemHUDDismissWorkItem = dismissWork
        DispatchQueue.main.asyncAfter(deadline: .now() + event.kind.displayDuration, execute: dismissWork)
    }

    func previewSystemHUD(_ kind: SystemHUDKind) {
        if state.mode == .expanded {
            state.isPinned = false
            collapse()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                self?.presentSystemHUD(SystemHUDEvent(kind: kind))
            }
        } else {
            presentSystemHUD(SystemHUDEvent(kind: kind))
        }
    }

    // MARK: - Live Antigravity Alert Toast
    func presentAlert(_ alert: AgyAlertEvent, bypassDedupe: Bool = false) {
        let fingerprint = "\(alert.conversationId)::\(alert.kind.rawValue)"
        let now = Date()
        if !bypassDedupe, let prev = recentAlertFingerprints[fingerprint], now.timeIntervalSince(prev) < 3.5 {
            return
        }
        recentAlertFingerprints[fingerprint] = now
        recentAlertFingerprints = recentAlertFingerprints.filter { now.timeIntervalSince($0.value) < 30 }

        agyMonitor.playAlertSound(for: alert.kind)
        state.activeDownload = nil
        state.activeAlert = alert

        if state.mode == .expanded {
            inlineBannerClearWorkItem?.cancel()
            let clearWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.state.activeAlert?.id == alert.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            self.state.activeAlert = nil
                        }
                    }
                }
            }
            inlineBannerClearWorkItem = clearWork
            DispatchQueue.main.asyncAfter(deadline: .now() + alert.kind.displayDuration, execute: clearWork)
            return
        }

        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil

        let animation: Animation = state.isShellVisible
            ? .spring(response: 0.32, dampingFraction: 0.80)
            : .spring(response: 0.34, dampingFraction: 0.78)
        transitionShell(to: .toast, animation: animation, ignoresMouseEvents: false)

        scheduleToastDismiss(after: alert.kind.displayDuration)
    }

    // MARK: - Browser Download Completed Dynamic Island Pill
    func handleDownloadCompleted(_ event: DownloadedFileEvent) {
        if !event.isPreview {
            fileShelfStore.addFiles([event.url], announce: "已自动收入下载：\(event.fileName)", isFromDownload: true)
        }

        if agyMonitor.soundEnabled {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        state.activeAlert = nil
        state.activeDownload = event

        if state.mode == .expanded {
            inlineBannerClearWorkItem?.cancel()
            let clearWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.state.activeDownload?.id == event.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            self.state.activeDownload = nil
                        }
                    }
                }
            }
            inlineBannerClearWorkItem = clearWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5, execute: clearWork)
            return
        }

        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil

        let animation: Animation = state.isShellVisible
            ? .spring(response: 0.32, dampingFraction: 0.80)
            : .spring(response: 0.34, dampingFraction: 0.78)
        transitionShell(to: .toast, animation: animation, ignoresMouseEvents: false)

        scheduleToastDismiss(after: 6.5)
    }

    func previewDownloadToast() {
        if let realLatest = downloadsMonitor.grabLatestDownloadURL() {
            let event = DownloadedFileEvent(url: realLatest, isPreview: false)
            handleDownloadCompleted(event)
            return
        }
        let sampleURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/NotchIsland-Demo.pdf")
        let sample = DownloadedFileEvent(url: sampleURL, isPreview: true)
        handleDownloadCompleted(sample)
    }

    func openActiveDownloadFile() {
        guard let download = state.activeDownload else { return }
        dismissDownloadToast()
        if !download.isPreview && FileManager.default.fileExists(atPath: download.url.path) {
            NSWorkspace.shared.open(download.url)
        } else {
            openTab(.shelf, pin: true)
        }
    }

    func revealActiveDownloadFile() {
        guard let download = state.activeDownload else { return }
        dismissDownloadToast()
        if !download.isPreview && FileManager.default.fileExists(atPath: download.url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([download.url])
        } else {
            openTab(.shelf, pin: true)
        }
    }

    func openShelfFromDownloadToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        state.activeDownload = nil
        openTab(.shelf, pin: true)
    }

    func dismissDownloadToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        if state.mode == .toast {
            collapse()
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                state.activeDownload = nil
            }
        }
    }

    func dismissToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        if state.mode == .toast {
            collapse()
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                state.activeAlert = nil
            }
        }
    }

    func handleToastAction() {
        let alert = state.activeAlert
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        state.activeAlert = nil
        state.activeDownload = nil

        if let alert, alert.conversationId.hasPrefix("quota-") {
            agyQuota.pendingOpenQuotaTab = true
            openTab(.agy, pin: true)
            return
        }

        if let alert {
            if !alert.conversationId.isEmpty,
               !alert.conversationId.hasPrefix("preview-"),
               !alert.conversationId.hasPrefix("focus-timer-") {
                agyMonitor.selectSession(alert.conversationId)
            }
            if alert.kind == .approval {
                if alert.conversationId.hasPrefix("chatgpt-") || alert.title.hasPrefix("ChatGPT") {
                    agyMonitor.focusChatGPTApp()
                } else if let matched = agyMonitor.sessions.first(where: { $0.id == alert.conversationId }) {
                    agyMonitor.focusSession(matched)
                } else {
                    agyMonitor.focusAntigravityApp()
                }
            }
        }
        state.activeTab = .agy
        expand(preserveCurrentTab: true)
    }

    func previewQuotaAlert() {
        presentAlert(agyQuota.makePreviewQuotaAlert(), bypassDedupe: true)
    }

    func triggerPreviewAlert(kind: AgyAlertKind) {
        let (title, subtitle): (String, String) = {
            switch kind {
            case .success:
                return ("Antigravity 任务完成", "已完成 3/3 步 · NotchIsland 构建并验证通过")
            case .approval:
                return ("Antigravity 需要你的选择", "已生成修改方案，请回到窗口确认是否继续执行")
            case .error:
                return ("Antigravity 任务失败", "构建命令退出码 1，请点击查看详情")
            }
        }()
        let sample = AgyAlertEvent(
            id: UUID().uuidString,
            conversationId: "preview-\(UUID().uuidString)",
            kind: kind,
            title: title,
            subtitle: subtitle,
            workspace: "NotchIsland",
            timestamp: Date().timeIntervalSince1970
        )
        presentAlert(sample, bypassDedupe: true)
    }

    private func scheduleToastDismiss(after delay: TimeInterval) {
        toastDismissWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .toast else { return }
                if self.isDraggingOutFromShelf || self.state.geometry.toastHitRect.contains(NSEvent.mouseLocation) {
                    self.scheduleToastDismiss(after: 1.0)
                    return
                }
                self.collapse()
            }
        }
        toastDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Panel & Tracking Setup
    private func setupPanel() {
        let geometry = state.geometry
        let panel = NonActivatingNotchPanel(
            contentRect: geometry.panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.allowsToolTipsWhenApplicationIsInactive = false
        panel.animationBehavior = .none

        let rootView = NotchIslandView(
            state: state,
            services: services,
            onSelectTab: { [weak self] tab in self?.selectTab(tab) },
            onTogglePin: { [weak self] in self?.togglePin() },
            onTextEditingActivated: { [weak self] in self?.activateKeyboardFocus() },
            onTextEditingEnded: { [weak self] in
                self?.deactivateKeyboardFocus()
            },
            onShelfDragOutStateChanged: { [weak self] dragging in
                self?.setDraggingOutFromShelf(dragging)
            },
            onToastTap: { [weak self] in self?.handleToastAction() },
            onToastDismiss: { [weak self] in self?.dismissToast() },
            onDownloadOpenFile: { [weak self] in self?.openActiveDownloadFile() },
            onDownloadRevealFile: { [weak self] in self?.revealActiveDownloadFile() },
            onDownloadOpenShelf: { [weak self] in self?.openShelfFromDownloadToast() },
            onDownloadDismiss: { [weak self] in self?.dismissDownloadToast() },
            onSendToShelf: { [weak self] urls in
                guard let self else { return }
                self.fileShelfStore.addFiles(urls, announce: "已从剪贴板转存")
                self.selectTab(.shelf)
            },
            onAskAgyFromClipboard: { [weak self] text in
                guard let self else { return }
                self.agyChat.stageDraftPrompt(text)
                self.selectTab(.agy)
            },
            onQuickAppLaunched: { [weak self] in
                guard let self else { return }
                if !self.state.isPinned {
                    self.collapse()
                }
            },
            onBeforeQuickAppPicker: { [weak self] in
                guard let self else { return }
                self.isPresentingModalPanel = true
                self.closeDelayWorkItem?.cancel()
                self.closeDelayWorkItem = nil
            },
            onAfterQuickAppPicker: { [weak self] in
                guard let self else { return }
                self.isPresentingModalPanel = false
            },
            onActivateTaskWindow: { [weak self] item in
                guard let self else { return }
                self.services.windowTasks.activate(item)
                self.collapse()
            },
            onExpandFromTaskDock: { [weak self] in
                self?.expand()
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: geometry.panelFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        panel.setFrame(geometry.panelFrame, display: true)
        if state.isShellVisible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
        self.panel = panel
    }

    private func setupScreenObserver() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repositionForCurrentScreen()
            }
        }
    }

    /// Ensures live task status remains visible across every Space, Full-Screen app, App switch, and Sleep/Wake cycle.
    private func setupWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        let spaceObs = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isShellVisible else { return }
                self.panel?.orderFrontRegardless()
            }
        }

        let appObs = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isShellVisible else { return }
                self.panel?.orderFrontRegardless()
            }
        }

        let sleepHandler: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.liveActivityReconcileTimer?.invalidate()
                self.liveActivityReconcileTimer = nil
                self.expandedPollTimer?.invalidate()
                self.expandedPollTimer = nil
                self.services.nowPlaying.stop()
                // Stop any active live-activity TimelineView & hide panel while display/lid is asleep
                if self.state.mode != .collapsed {
                    self.state.isPinned = false
                    self.state.mode = .collapsed
                }
                self.state.isShellVisible = false
                self.panel?.orderOut(nil)
                self.endInteractiveActivityAssertion()
            }
        }
        let sleepObs = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main,
            using: sleepHandler
        )
        let screenSleepObs = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main,
            using: sleepHandler
        )

        let wakeHandler: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.liveActivityReconcileTimer == nil {
                    self.startLiveActivityReconcileTimer()
                }
                self.services.nowPlaying.start()
                self.repositionForCurrentScreen()
                self.agyEnv.refreshStatus()
                self.agyQuota.markStale()
                if self.agyQuota.autoRefreshEnabled {
                    self.agyQuota.refreshIfStale()
                }
                self.agyMonitor.reconcileActiveSessionsIfNeeded()
                self.syncLiveActivityState()
            }
        }
        let wakeObs = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main,
            using: wakeHandler
        )
        let screenWakeObs = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main,
            using: wakeHandler
        )

        workspaceObservers = [spaceObs, appObs, sleepObs, screenSleepObs, wakeObs, screenWakeObs]
    }

    /// Fluid keyboard UX while expanded: Esc collapses cleanly, Cmd+1...Cmd+6 switches tabs.
    private func setupKeyboardShortcuts() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.state.mode == .expanded || self.state.mode == .taskDock else { return false }

                // Esc -> collapse island or mini task dock (unless an NSTextView is actively composing IME)
                if keyCode == 53 {
                    if let tv = self.panel?.firstResponder as? NSTextView, tv.hasMarkedText() {
                        return false
                    }
                    self.state.isPinned = false
                    self.collapse()
                    return true
                }

                guard self.state.mode == .expanded else { return false }

                // Cmd+1..6 -> instant tab switching
                if flags == .command, let chars {
                    let allTabs = IslandTab.allCases
                    if let num = Int(chars), num >= 1, num <= allTabs.count {
                        withAnimation(IslandMotion.tabSwitch) {
                            self.selectTab(allTabs[num - 1])
                        }
                        return true
                    }
                }
                return false
            }
            return consumed ? nil : event
        }
    }

    private func repositionForCurrentScreen(mouseLocation: NSPoint = NSEvent.mouseLocation) {
        let newGeometry = NotchGeometry.resolve(mode: displayPlacementMode, mouseLocation: mouseLocation)
        guard newGeometry != state.geometry else { return }
        state.geometry = newGeometry
        panel?.setFrame(newGeometry.panelFrame, display: true)
        syncPanelMousePassThrough(at: mouseLocation)
        if state.isShellVisible {
            panel?.orderFrontRegardless()
        }
    }

    private func isFullscreenAppCoveringCurrentScreen() -> Bool {
        guard pauseHoverInFullscreen else { return false }
        let now = Date()
        if let cached = cachedFullscreenResult, now.timeIntervalSince(cached.timestamp) < 0.8 {
            return cached.value
        }

        let screenFrame = state.geometry.screenFrame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.maxY
        let targetCGRect = CGRect(
            x: screenFrame.minX,
            y: primaryHeight - screenFrame.maxY,
            width: screenFrame.width,
            height: screenFrame.height
        )
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            cachedFullscreenResult = (false, now)
            return false
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        for info in windowList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let ownerPID = info[kCGWindowOwnerPID as String] as? Int32, ownerPID != myPID,
                  let ownerName = info[kCGWindowOwnerName as String] as? String,
                  ownerName != "Finder" && ownerName != "Dock" && ownerName != "Window Server",
                  let ownerApp = NSRunningApplication(processIdentifier: ownerPID),
                  ownerApp.activationPolicy == .regular,
                  !ownerApp.isHidden,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"], let y = boundsDict["Y"],
                  let w = boundsDict["Width"], let h = boundsDict["Height"] else {
                continue
            }
            if let alpha = info[kCGWindowAlpha as String] as? CGFloat, alpha < 0.05 {
                continue
            }
            let winRect = CGRect(x: x, y: y, width: w, height: h)
            let overlap = winRect.intersection(targetCGRect)
            if !overlap.isNull && overlap.width >= targetCGRect.width - 2 && overlap.height >= targetCGRect.height - 2 {
                cachedFullscreenResult = (true, now)
                return true
            }
        }
        cachedFullscreenResult = (false, now)
        return false
    }

    private func setupMouseTracking() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp, .leftMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalMouseEvent(event)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.isStatusMenuOpen else { return }
                self.handleMouseLocation(NSEvent.mouseLocation)
            }
            return event
        }
    }

    private func handleGlobalMouseEvent(_ event: NSEvent) {
        // Never burn main-thread cycles while the native macOS status bar NSMenu is open
        guard !isStatusMenuOpen else { return }

        let location = NSEvent.mouseLocation

        if event.type == .leftMouseDown {
            // Snapshot drag pasteboard once at drag start (never on mouseMoved!)
            lastIdleDragChangeCount = NSPasteboard(name: .drag).changeCount
            if state.mode == .expanded && isEditingText && !state.geometry.expandedHitRect.contains(location) {
                deactivateKeyboardFocus()
                if !state.isPinned {
                    collapse()
                }
            }
            return
        }

        if event.type == .leftMouseUp {
            let wasDragging = isDraggingExternalFiles
            isDraggingExternalFiles = false
            state.isExternalFileDragTargeted = false
            if wasDragging {
                lastIdleDragChangeCount = NSPasteboard(name: .drag).changeCount
            }
            handleMouseLocation(location)
            return
        }

        if event.type == .leftMouseDragged {
            detectExternalFileDragIfNeeded()
            if isDraggingExternalFiles {
                if state.geometry.collapsedTriggerRect.contains(location)
                    || (state.mode == .expanded && state.geometry.expandedHitRect.contains(location)) {
                    state.activeTab = .shelf
                    state.isExternalFileDragTargeted = true
                    if state.mode != .expanded {
                        expand(preserveCurrentTab: true)
                    }
                    closeDelayWorkItem?.cancel()
                    closeDelayWorkItem = nil
                } else {
                    state.isExternalFileDragTargeted = false
                    if state.mode == .expanded && !state.isPinned {
                        scheduleCollapse()
                    }
                }
            }
            syncPanelMousePassThrough(at: location)
            return
        }

        if isDraggingExternalFiles && NSEvent.pressedMouseButtons == 0 {
            isDraggingExternalFiles = false
            state.isExternalFileDragTargeted = false
            lastIdleDragChangeCount = NSPasteboard(name: .drag).changeCount
        }

        handleMouseLocation(location)
    }

    private func detectExternalFileDragIfNeeded() {
        guard !isDraggingOutFromShelf else { return }
        if isDraggingExternalFiles { return }

        let dragPB = NSPasteboard(name: .drag)
        guard dragPB.changeCount != lastIdleDragChangeCount else { return }

        if let types = dragPB.types,
           types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) {
            isDraggingExternalFiles = true
        }
    }

    private func handleMouseLocation(_ location: NSPoint) {
        if displayPlacementMode == .followMouseScreen,
           state.mode != .expanded,
           state.mode != .taskDock,
           !state.geometry.screenFrame.contains(location) {
            repositionForCurrentScreen(mouseLocation: location)
        }

        syncPanelMousePassThrough(at: location)

        switch state.mode {
        case .expanded:
            if state.geometry.expandedHitRect.contains(location) {
                if closeDelayWorkItem != nil {
                    closeDelayWorkItem?.cancel()
                    closeDelayWorkItem = nil
                }
            } else if !state.isPinned && !isDraggingOutFromShelf {
                if !shouldKeepOpenForTextEditing {
                    if isEditingText {
                        deactivateKeyboardFocus()
                    }
                    scheduleCollapse()
                }
            }

        case .taskDock:
            if state.geometry.taskDockHitRect(windowCount: services.windowTasks.windows.count).contains(location) {
                if closeDelayWorkItem != nil {
                    closeDelayWorkItem?.cancel()
                    closeDelayWorkItem = nil
                }
            } else if !isDraggingOutFromShelf {
                scheduleCollapse()
            }

        case .toast:
            guard NSEvent.pressedMouseButtons == 0, !isDraggingOutFromShelf else { return }
            if state.geometry.collapsedTriggerRect.contains(location) {
                scheduleHoverExpand()
            } else {
                cancelPendingHoverExpand()
            }

        case .liveActivity, .systemHUD, .collapsed:
            guard NSEvent.pressedMouseButtons == 0 else { return }
            if state.geometry.collapsedTriggerRect.contains(location) {
                scheduleHoverExpand()
            } else {
                cancelPendingHoverExpand()
            }
        }
    }

    private func scheduleHoverExpand() {
        if !hoverDelayEnabled {
            if !isFullscreenAppCoveringCurrentScreen() {
                if preferTaskWindowDock {
                    openTaskDock()
                } else {
                    expand()
                }
            }
            return
        }
        guard openDelayWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.openDelayWorkItem = nil
                if !self.isStatusMenuOpen
                    && self.state.mode != .expanded
                    && self.state.mode != .taskDock
                    && NSEvent.pressedMouseButtons == 0
                    && self.state.geometry.collapsedTriggerRect.contains(NSEvent.mouseLocation)
                    && !self.isFullscreenAppCoveringCurrentScreen() {
                    if self.preferTaskWindowDock {
                        self.openTaskDock()
                    } else {
                        self.expand()
                    }
                }
            }
        }
        openDelayWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }

    private func cancelPendingHoverExpand() {
        openDelayWorkItem?.cancel()
        openDelayWorkItem = nil
    }

    private func scheduleCollapse() {
        guard closeDelayWorkItem == nil,
              state.mode == .expanded || state.mode == .taskDock,
              !(state.mode == .expanded && state.isPinned),
              !isPresentingModalPanel,
              !isDraggingOutFromShelf,
              !shouldKeepOpenForTextEditing else {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeDelayWorkItem = nil
                let stillInside: Bool
                if self.state.mode == .taskDock {
                    stillInside = self.state.geometry.taskDockHitRect(windowCount: self.services.windowTasks.windows.count).contains(NSEvent.mouseLocation)
                } else {
                    stillInside = self.state.geometry.expandedHitRect.contains(NSEvent.mouseLocation)
                }
                if !(self.state.mode == .expanded && self.state.isPinned)
                    && !self.isPresentingModalPanel
                    && !self.isDraggingOutFromShelf
                    && !self.shouldKeepOpenForTextEditing
                    && !stillInside {
                    self.collapse()
                }
            }
        }
        closeDelayWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    func openTaskDock() {
        openDelayWorkItem?.cancel()
        openDelayWorkItem = nil
        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil
        state.activeAlert = nil
        state.activeDownload = nil

        services.windowTasks.refresh()

        transitionShell(
            to: .taskDock,
            animation: .spring(response: 0.34, dampingFraction: 0.76),
            ignoresMouseEvents: false
        )

        expandedPollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .taskDock else { return }
                self.handleMouseLocation(NSEvent.mouseLocation)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expandedPollTimer = timer
    }

    private func expand(preserveCurrentTab: Bool = false) {
        if !preserveCurrentTab {
            state.activeTab = defaultTab
        }
        openDelayWorkItem?.cancel()
        openDelayWorkItem = nil
        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil

        // If expanding while a toast/download banner is visible, ensure the promoted inline strip auto-clears
        if state.activeDownload != nil || state.activeAlert != nil {
            let promotedDownloadID = state.activeDownload?.id
            let promotedAlertID = state.activeAlert?.id
            inlineBannerClearWorkItem?.cancel()
            let clearWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        if let pid = promotedDownloadID, self.state.activeDownload?.id == pid {
                            self.state.activeDownload = nil
                        }
                        if let aid = promotedAlertID, self.state.activeAlert?.id == aid {
                            self.state.activeAlert = nil
                        }
                    }
                }
            }
            inlineBannerClearWorkItem = clearWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: clearWork)
        }

        metricsMonitor.setActive(true)
        services.selectionMonitor.refreshTrustStatus()
        services.smoothScroll.refreshTrustStatus()
        agyMonitor.setLiveTranscriptActive(state.activeTab == .agy)
        if state.activeTab == .agy {
            agyEnv.refreshStatus()
        }
        if agyEnv.isCliInstalled {
            agyQuota.refreshIfStale()
        }

        transitionShell(
            to: .expanded,
            animation: IslandMotion.resolvedExpand,
            ignoresMouseEvents: false
        )

        expandedPollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .expanded else { return }
                if NSEvent.pressedMouseButtons == 0 && self.isDraggingExternalFiles {
                    self.isDraggingExternalFiles = false
                    self.state.isExternalFileDragTargeted = false
                }
                // Skip hover-exit polling when pinned and idle to save unnecessary wakeups
                if self.state.isPinned && !self.isDraggingExternalFiles {
                    return
                }
                self.handleMouseLocation(NSEvent.mouseLocation)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expandedPollTimer = timer
    }

    private func collapse() {
        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        pendingModeTransitionWorkItem?.cancel()
        pendingModeTransitionWorkItem = nil
        pendingTargetMode = nil
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        orderOutWorkItem?.cancel()
        orderOutWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        expandedPollTimer?.invalidate()
        expandedPollTimer = nil

        deactivateKeyboardFocus()
        notesStore.flushSave()
        state.isExternalFileDragTargeted = false

        panel?.ignoresMouseEvents = true
        metricsMonitor.setActive(false)
        agyMonitor.setLiveTranscriptActive(false)

        if shouldShowLiveActivity {
            // Smoothly morph directly into Google Live Activity notch ears while AGY is still running
            state.activeAlert = nil
            state.activeDownload = nil
            state.activeSystemHUD = nil
            transitionShell(
                to: .liveActivity,
                animation: .spring(response: 0.30, dampingFraction: 0.86),
                ignoresMouseEvents: true
            )
        } else {
            retractToCompletelyHidden()
        }
    }

    private func syncInteractiveActivityAssertion(forceActive: Bool? = nil) {
        let needsActiveAnimation = forceActive
            ?? (state.mode == .expanded
                || state.mode == .taskDock
                || state.mode == .systemHUD
                || state.mode == .toast
                || hideShellWorkItem != nil
                || orderOutWorkItem != nil)
        if needsActiveAnimation || isStatusMenuOpen {
            if interactiveActivityToken == nil {
                interactiveActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "NotchIsland interactive HUD or transient animation"
                )
            }
        } else {
            endInteractiveActivityAssertion()
        }
    }

    private func endInteractiveActivityAssertion() {
        if let token = interactiveActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            interactiveActivityToken = nil
        }
    }
}
