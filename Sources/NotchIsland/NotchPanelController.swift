import AppKit
import SwiftUI
import Combine

enum IslandTab: String, CaseIterable, Identifiable {
    case agy = "AGY"
    case overview = "概览"
    case clipboard = "剪贴板"
    case shelf = "中转"
    case notes = "便签"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .agy: return "sparkles"
        case .overview: return "memorychip"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray.and.arrow.down"
        case .notes: return "note.text"
        }
    }
}

enum IslandMode: Equatable {
    case collapsed
    case liveActivity
    case systemHUD
    case toast
    case expanded
}

@MainActor
final class IslandState: ObservableObject {
    @Published var mode: IslandMode = .collapsed
    @Published var isShellVisible: Bool = false
    @Published var isPinned: Bool = false
    @Published var activeTab: IslandTab = .agy
    @Published var activeAlert: AgyAlertEvent?
    @Published var activeSystemHUD: SystemHUDEvent?
    @Published var isExternalFileDragTargeted: Bool = false
    @Published var geometry: NotchGeometry

    var isExpanded: Bool { mode == .expanded }
    var isShowingToast: Bool { mode == .toast }

    init(geometry: NotchGeometry) {
        self.geometry = geometry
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
    let metricsMonitor: SystemMetricsMonitor
    let clipboardMonitor: ClipboardMonitor
    let fileShelfStore: FileShelfStore
    let notesStore: NotesStore
    let agyMonitor: AntigravityMonitor
    let agyChat: AntigravityChatService
    let portMonitor: PortMonitor
    let systemEventsMonitor: SystemEventsMonitor

    var liveNotchAnimationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(liveNotchAnimationEnabled, forKey: liveAnimKey)
            syncLiveActivityState()
        }
    }

    private let liveAnimKey = "com.dwh.NotchIsland.liveNotchAnimationEnabled"
    private var panel: NonActivatingNotchPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var closeDelayWorkItem: DispatchWorkItem?
    private var hideShellWorkItem: DispatchWorkItem?
    private var toastDismissWorkItem: DispatchWorkItem?
    private var systemHUDDismissWorkItem: DispatchWorkItem?
    private var inlineBannerClearWorkItem: DispatchWorkItem?
    private var previewLiveEndWorkItem: DispatchWorkItem?
    private var expandedPollTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private var isPreviewingLiveActivity = false
    private var isEditingText = false
    private var isDraggingOutFromShelf = false
    private var lastIdleDragChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var isDraggingExternalFiles = false
    private var recentAlertFingerprints: [String: Date] = [:]

    var onQuitRequested: (() -> Void)?

    init(
        metricsMonitor: SystemMetricsMonitor,
        clipboardMonitor: ClipboardMonitor,
        fileShelfStore: FileShelfStore,
        notesStore: NotesStore,
        agyMonitor: AntigravityMonitor,
        agyChat: AntigravityChatService,
        portMonitor: PortMonitor,
        systemEventsMonitor: SystemEventsMonitor
    ) {
        if UserDefaults.standard.object(forKey: liveAnimKey) == nil {
            self.liveNotchAnimationEnabled = true
        } else {
            self.liveNotchAnimationEnabled = UserDefaults.standard.bool(forKey: liveAnimKey)
        }

        self.metricsMonitor = metricsMonitor
        self.clipboardMonitor = clipboardMonitor
        self.fileShelfStore = fileShelfStore
        self.notesStore = notesStore
        self.agyMonitor = agyMonitor
        self.agyChat = agyChat
        self.portMonitor = portMonitor
        self.systemEventsMonitor = systemEventsMonitor
        self.state = IslandState(geometry: NotchGeometry.resolve())
        super.init()

        agyMonitor.onNewAlert = { [weak self] alert in
            self?.presentAlert(alert)
        }
        agyChat.onChatEventAlert = { [weak self] alert in
            self?.presentAlert(alert)
        }
        systemEventsMonitor.onSystemEvent = { [weak self] event in
            self?.presentSystemHUD(event)
        }

        // Observe Antigravity running status to automatically show/hide Google Live Activity notch ears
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
    }

    var shouldShowLiveActivity: Bool {
        if isPreviewingLiveActivity { return true }
        guard liveNotchAnimationEnabled else { return false }
        return agyMonitor.isActivelyWorking || agyChat.isStreaming
    }

    func start() {
        setupPanel()
        setupMouseTracking()
        setupScreenObserver()
        systemEventsMonitor.start()
        syncLiveActivityState()
    }

    func stop() {
        systemEventsMonitor.stop()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        expandedPollTimer?.invalidate()
        expandedPollTimer = nil
        closeDelayWorkItem?.cancel()
        hideShellWorkItem?.cancel()
        toastDismissWorkItem?.cancel()
        systemHUDDismissWorkItem?.cancel()
        inlineBannerClearWorkItem?.cancel()
        previewLiveEndWorkItem?.cancel()
        cancellables.removeAll()
        agyChat.stopGeneration()
        notesStore.flushSave()
        panel?.orderOut(nil)
    }

    func openTab(_ tab: IslandTab, pin: Bool = true) {
        state.activeTab = tab
        if pin {
            state.isPinned = true
        }
        agyMonitor.setLiveTranscriptActive(tab == .agy)
        if state.mode != .expanded {
            expand()
        }
        if tab != .notes && tab != .agy {
            deactivateKeyboardFocus()
        }
    }

    func toggleManualExpand() {
        if state.mode == .expanded {
            state.isPinned = false
            collapse()
        } else {
            state.isPinned = true
            expand()
        }
    }

    func togglePin() {
        state.isPinned.toggle()
        if !state.isPinned {
            handleMouseLocation(NSEvent.mouseLocation)
        }
    }

    func selectTab(_ tab: IslandTab) {
        state.activeTab = tab
        agyMonitor.setLiveTranscriptActive(state.mode == .expanded && tab == .agy)
        if tab != .notes && tab != .agy {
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
    }

    func deactivateKeyboardFocus() {
        isEditingText = false
        panel?.allowKeyWindow = false
        if panel?.isKeyWindow == true {
            panel?.resignKey()
        }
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
                self.syncLiveActivityState()
            }
        }
        previewLiveEndWorkItem = endWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5, execute: endWork)
    }

    private func enterLiveActivity() {
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        state.activeAlert = nil

        panel?.orderFrontRegardless()
        panel?.ignoresMouseEvents = true

        if !state.isShellVisible {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.isShellVisible = true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.isShellVisible, self.state.mode == .collapsed else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                    self.state.mode = .liveActivity
                }
            }
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                state.mode = .liveActivity
            }
        }
    }

    private func retractToCompletelyHidden() {
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil

        panel?.ignoresMouseEvents = true

        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            state.mode = .collapsed
        }

        let hideWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .collapsed else { return }
                self.hideShellWorkItem = nil
                withAnimation(.easeOut(duration: 0.08)) {
                    self.state.isShellVisible = false
                    self.state.activeAlert = nil
                    self.state.activeSystemHUD = nil
                }
            }
        }
        hideShellWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.27, execute: hideWork)
    }

    // MARK: - Native System Live Events HUD (Charging / Audio / Volume)
    func presentSystemHUD(_ event: SystemHUDEvent) {
        guard state.mode != .expanded else { return }

        if state.mode == .toast {
            if case .volume = event.kind {
                toastDismissWorkItem?.cancel()
                toastDismissWorkItem = nil
                state.activeAlert = nil
            } else {
                return
            }
        }

        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil

        state.activeSystemHUD = event
        panel?.orderFrontRegardless()
        panel?.ignoresMouseEvents = true

        if !state.isShellVisible {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.isShellVisible = true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.isShellVisible, self.state.mode != .expanded else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                    self.state.mode = .systemHUD
                }
            }
        } else if state.mode != .systemHUD {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                state.mode = .systemHUD
            }
        }

        let dismissWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .systemHUD else { return }
                self.systemHUDDismissWorkItem = nil
                if self.shouldShowLiveActivity {
                    self.state.activeSystemHUD = nil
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
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil

        panel?.orderFrontRegardless()
        panel?.ignoresMouseEvents = false

        if !state.isShellVisible {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.isShellVisible = true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.isShellVisible, self.state.mode != .expanded else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                    self.state.mode = .toast
                }
            }
        } else {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                state.mode = .toast
            }
        }

        scheduleToastDismiss(after: alert.kind.displayDuration)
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

        if let alert, alert.kind == .approval {
            agyMonitor.focusAntigravityApp()
        }
        state.activeTab = .agy
        expand()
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
                if self.state.geometry.toastHitRect.contains(NSEvent.mouseLocation) {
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
        panel.animationBehavior = .none

        let rootView = NotchIslandView(
            state: state,
            metrics: metricsMonitor,
            clipboard: clipboardMonitor,
            fileShelf: fileShelfStore,
            notes: notesStore,
            agyMonitor: agyMonitor,
            agyChat: agyChat,
            portMonitor: portMonitor,
            onSelectTab: { [weak self] tab in self?.selectTab(tab) },
            onTogglePin: { [weak self] in self?.togglePin() },
            onQuit: { [weak self] in self?.onQuitRequested?() },
            onTextEditingActivated: { [weak self] in self?.activateKeyboardFocus() },
            onTextEditingEnded: { [weak self] in
                guard let self else { return }
                self.isEditingText = false
            },
            onShelfDragOutStateChanged: { [weak self] dragging in
                self?.setDraggingOutFromShelf(dragging)
            },
            onToastTap: { [weak self] in self?.handleToastAction() },
            onToastDismiss: { [weak self] in self?.dismissToast() }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: geometry.panelFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        panel.setFrame(geometry.panelFrame, display: true)
        panel.orderFrontRegardless()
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

    private func repositionForCurrentScreen() {
        let newGeometry = NotchGeometry.resolve()
        state.geometry = newGeometry
        panel?.setFrame(newGeometry.panelFrame, display: true)
        panel?.orderFrontRegardless()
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
            matching: [.mouseMoved, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseLocation(NSEvent.mouseLocation)
            }
            return event
        }
    }

    private func handleGlobalMouseEvent(_ event: NSEvent) {
        let location = NSEvent.mouseLocation

        if event.type == .leftMouseDown {
            if state.mode == .expanded && isEditingText && !state.geometry.expandedHitRect.contains(location) {
                deactivateKeyboardFocus()
                if !state.isPinned {
                    collapse()
                }
            }
            return
        }

        if event.type == .leftMouseUp {
            isDraggingExternalFiles = false
            state.isExternalFileDragTargeted = false
            lastIdleDragChangeCount = NSPasteboard(name: .drag).changeCount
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
                        expand()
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
            return
        }

        if NSEvent.pressedMouseButtons == 0 {
            if isDraggingExternalFiles {
                isDraggingExternalFiles = false
                state.isExternalFileDragTargeted = false
            }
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
        switch state.mode {
        case .expanded:
            if state.geometry.expandedHitRect.contains(location) {
                if closeDelayWorkItem != nil {
                    closeDelayWorkItem?.cancel()
                    closeDelayWorkItem = nil
                }
            } else if !state.isPinned && !isDraggingOutFromShelf && !isEditingText {
                scheduleCollapse()
            }

        case .toast:
            guard NSEvent.pressedMouseButtons == 0 else { return }
            if state.geometry.collapsedTriggerRect.contains(location) {
                expand()
            }

        case .liveActivity, .systemHUD, .collapsed:
            guard NSEvent.pressedMouseButtons == 0 else { return }
            if state.geometry.collapsedTriggerRect.contains(location) {
                expand()
            }
        }
    }

    private func scheduleCollapse() {
        guard closeDelayWorkItem == nil,
              state.mode == .expanded,
              !state.isPinned,
              !isDraggingOutFromShelf,
              !isEditingText else {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeDelayWorkItem = nil
                if !self.state.isPinned
                    && !self.isDraggingOutFromShelf
                    && !self.isEditingText
                    && !self.state.geometry.expandedHitRect.contains(NSEvent.mouseLocation) {
                    self.collapse()
                }
            }
        }
        closeDelayWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    private func expand() {
        closeDelayWorkItem?.cancel()
        closeDelayWorkItem = nil
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        systemHUDDismissWorkItem?.cancel()
        systemHUDDismissWorkItem = nil
        state.activeSystemHUD = nil

        panel?.orderFrontRegardless()
        panel?.ignoresMouseEvents = false
        metricsMonitor.setActive(true)
        agyMonitor.setLiveTranscriptActive(state.activeTab == .agy)

        if !state.isShellVisible {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.isShellVisible = true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.isShellVisible else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                    self.state.mode = .expanded
                }
            }
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                state.mode = .expanded
            }
        }

        expandedPollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.mode == .expanded else { return }
                if NSEvent.pressedMouseButtons == 0 && self.isDraggingExternalFiles {
                    self.isDraggingExternalFiles = false
                    self.state.isExternalFileDragTargeted = false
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
        hideShellWorkItem?.cancel()
        hideShellWorkItem = nil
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
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                state.mode = .liveActivity
            }
        } else {
            retractToCompletelyHidden()
        }
    }
}
