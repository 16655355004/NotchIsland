import AppKit
import SwiftUI

private final class NonActivatingStatusMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private enum StatusMenuPage: String, CaseIterable, Identifiable {
    case main = "常用"
    case selection = "划词"
    case preview = "预览"
    case prefs = "偏好"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .main: return "sparkles"
        case .selection: return "character.cursor.ibeam"
        case .preview: return "wand.and.stars"
        case .prefs: return "slider.horizontal.3"
        }
    }
}

@MainActor
private final class StatusMenuViewModel: ObservableObject {
    @Published var activePage: StatusMenuPage = .main
    @Published var frontmostAppName: String?
    @Published var frontmostBundleID: String?
    @Published var refreshNonce: Int = 0

    func captureFrontmostApp() {
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           let bundleID = frontApp.bundleIdentifier,
           bundleID != Bundle.main.bundleIdentifier {
            frontmostBundleID = bundleID
            frontmostAppName = frontApp.localizedName ?? bundleID
        } else {
            frontmostBundleID = nil
            frontmostAppName = nil
        }
    }

    func bump() {
        refreshNonce &+= 1
    }
}

@MainActor
final class StatusMenuController: NSObject {
    private let services: IslandServices
    private weak var notchController: NotchPanelController?
    private let viewModel = StatusMenuViewModel()

    private var panel: NonActivatingStatusMenuPanel?
    private weak var anchorButton: NSStatusBarButton?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var lastHeavyCheckAt: Date = .distantPast
    private var lastCloseTime: Date = .distantPast
    private var isOpen = false

    private let panelWidth: CGFloat = 314
    private let panelHeight: CGFloat = 468

    var onQuitRequested: (() -> Void)?

    init(services: IslandServices, notchController: NotchPanelController) {
        self.services = services
        self.notchController = notchController
        super.init()
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if isOpen {
            close()
            return
        }
        // Prevent immediately re-opening if the outside-click monitor just dismissed on this same click
        if Date().timeIntervalSince(lastCloseTime) < 0.16 {
            return
        }
        open(relativeTo: button)
    }

    func open(relativeTo button: NSStatusBarButton) {
        viewModel.activePage = .main
        viewModel.captureFrontmostApp()
        services.metrics.refresh()
        services.selectionMonitor.refreshTrustStatus()
        services.smoothScroll.refreshTrustStatus()
        viewModel.bump()

        let now = Date()
        if now.timeIntervalSince(lastHeavyCheckAt) >= 5.0 {
            lastHeavyCheckAt = now
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.services.launchAtLogin.refreshStatus()
                self.services.agyMonitor.checkHookStatus()
                self.services.agyEnv.refreshStatus()
                self.viewModel.bump()
            }
        }

        let panel = ensurePanel()
        positionPanel(panel, relativeTo: button)

        isOpen = true
        anchorButton = button
        button.highlight(true)
        notchController?.setStatusMenuOpen(true)
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()
        installDismissMonitors(excluding: button)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        lastCloseTime = Date()
        removeDismissMonitors()
        anchorButton?.highlight(false)
        anchorButton = nil
        panel?.orderOut(nil)
        notchController?.setStatusMenuOpen(false)
    }

    func stop() {
        removeDismissMonitors()
        panel?.orderOut(nil)
        panel = nil
        isOpen = false
    }

    private func ensurePanel() -> NonActivatingStatusMenuPanel {
        if let panel { return panel }

        let frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        let panel = NonActivatingStatusMenuPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle
        ]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.appearance = NSAppearance(named: .darkAqua)

        let visualEffect = NSVisualEffectView(frame: frame)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.75
        visualEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        let rootView = StatusMenuRootView(
            viewModel: viewModel,
            services: services,
            notchController: notchController,
            onDismiss: { [weak self] in self?.close() },
            onQuit: { [weak self] in
                self?.close()
                self?.onQuitRequested?()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        panel.contentView = visualEffect
        self.panel = panel
        return panel
    }

    private func positionPanel(_ panel: NSPanel, relativeTo button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }
        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = buttonWindow.convertToScreen(buttonRectInWindow)

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: buttonRectOnScreen.midX, y: buttonRectOnScreen.midY)) })
            ?? buttonWindow.screen
            ?? NSScreen.main

        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = round(buttonRectOnScreen.midX - panelWidth / 2)
        let margin: CGFloat = 8
        x = max(visibleFrame.minX + margin, min(x, visibleFrame.maxX - panelWidth - margin))
        let y = round(buttonRectOnScreen.minY - panelHeight - 6)

        panel.setFrame(NSRect(x: x, y: max(visibleFrame.minY + margin, y), width: panelWidth, height: panelHeight), display: true)
    }

    private func installDismissMonitors(excluding button: NSStatusBarButton) {
        removeDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissIfClickOutside(button: button)
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.dismissIfClickOutside(button: button)
            }
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isOpen else { return false }
                if keyCode == 53 { // Esc
                    self.close()
                    return true
                }
                if flags == .command && chars == "q" {
                    self.close()
                    self.onQuitRequested?()
                    return true
                }
                if flags == .command && chars == "i" {
                    self.close()
                    self.notchController?.toggleManualExpand()
                    return true
                }
                return false
            }
            return consumed ? nil : event
        }
    }

    private func dismissIfClickOutside(button: NSStatusBarButton) {
        guard isOpen else { return }
        let loc = NSEvent.mouseLocation
        if let panelFrame = panel?.frame, panelFrame.contains(loc) {
            return
        }
        if let btnWindow = button.window {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if btnRect.contains(loc) {
                return
            }
        }
        close()
    }

    private func removeDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

// MARK: - SwiftUI Status Menu View (Zero-Lag 120Hz Hover)
private struct StatusMenuRootView: View {
    @ObservedObject var viewModel: StatusMenuViewModel
    let services: IslandServices
    weak var notchController: NotchPanelController?
    let onDismiss: () -> Void
    let onQuit: () -> Void

    @ObservedObject private var metrics: SystemMetricsMonitor
    @ObservedObject private var agyMonitor: AntigravityMonitor
    @ObservedObject private var agyEnv: AgyEnvironmentManager
    @ObservedObject private var updater: AppUpdaterService
    @ObservedObject private var focusTimer: FocusTimerManager
    @ObservedObject private var selectionMonitor: TextSelectionMonitor
    @ObservedObject private var smoothScroll: SmoothScrollManager
    @ObservedObject private var selectionTranslator: SelectionTranslationService
    @ObservedObject private var selectionAI: SelectionAskAIService
    @ObservedObject private var systemEvents: SystemEventsMonitor
    @ObservedObject private var downloadsMonitor: DownloadsMonitor
    @ObservedObject private var agyQuota: AntigravityQuotaService
    @ObservedObject private var hotKeys: HotKeyManager
    @ObservedObject private var launchAtLogin: LaunchAtLoginManager

    private let scrollGate = MenuScrollGate()

    init(
        viewModel: StatusMenuViewModel,
        services: IslandServices,
        notchController: NotchPanelController?,
        onDismiss: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.services = services
        self.notchController = notchController
        self.onDismiss = onDismiss
        self.onQuit = onQuit
        _metrics = ObservedObject(wrappedValue: services.metrics)
        _agyMonitor = ObservedObject(wrappedValue: services.agyMonitor)
        _agyEnv = ObservedObject(wrappedValue: services.agyEnv)
        _updater = ObservedObject(wrappedValue: services.updater)
        _focusTimer = ObservedObject(wrappedValue: services.focusTimer)
        _selectionMonitor = ObservedObject(wrappedValue: services.selectionMonitor)
        _smoothScroll = ObservedObject(wrappedValue: services.smoothScroll)
        _selectionTranslator = ObservedObject(wrappedValue: services.selectionTranslator)
        _selectionAI = ObservedObject(wrappedValue: services.selectionAI)
        _systemEvents = ObservedObject(wrappedValue: services.systemEvents)
        _downloadsMonitor = ObservedObject(wrappedValue: services.downloadsMonitor)
        _agyQuota = ObservedObject(wrappedValue: services.agyQuota)
        _hotKeys = ObservedObject(wrappedValue: services.hotKeys)
        _launchAtLogin = ObservedObject(wrappedValue: services.launchAtLogin)
    }

    var body: some View {
        let _ = viewModel.refreshNonce
        VStack(spacing: 0) {
            statusHeader
                .padding(.horizontal, 12)
                .padding(.top, 11)
                .padding(.bottom, 8)

            pageSwitcher
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            Divider()
                .overlay(Color.white.opacity(0.08))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    switch viewModel.activePage {
                    case .main:
                        mainPage
                    case .selection:
                        selectionPage
                    case .preview:
                        previewPage
                    case .prefs:
                        prefsPage
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(MenuScrollGateObserver(gate: scrollGate))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .overlay(Color.white.opacity(0.08))

            footerBar
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
        }
        .background(Color.black.opacity(0.32))
        .preferredColorScheme(.dark)
    }

    // MARK: - Live Header
    private var statusHeader: some View {
        let snap = metrics.snapshot
        let memStr = "\(snap.usagePercent)% (\(SystemMetricsMonitor.formatBytes(snap.usedBytes)))"
        let swapStr = SystemMetricsMonitor.formatBytes(snap.swapUsedBytes)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(IslandTheme.color(for: snap.pressure))
                    .frame(width: 6.5, height: 6.5)
                Text("内存 \(memStr) · CPU \(metrics.cpuUsagePercent)% · Swap \(swapStr)")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(IslandTheme.color(for: agyMonitor.overallState))
                    .frame(width: 6.5, height: 6.5)
                Text(agySummaryText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.64))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
                )
        )
    }

    private var agySummaryText: String {
        if let session = agyMonitor.primarySession {
            if agyMonitor.activeSessionCount > 1 {
                return "\(session.providerDisplayName): \(agyMonitor.activeSessionCount) 个任务并行中 · \(session.workspace)"
            }
            return "\(session.providerDisplayName): \(session.effectiveStatusLabel) · \(session.workspace)"
        } else if !agyEnv.isAntigravityAppInstalled && !agyMonitor.isChatGPTHookConfigured {
            return "Antigravity: 未安装客户端（点击 AGY 下载）"
        } else if !agyEnv.isCliInstalled && !agyMonitor.isChatGPTHookConfigured {
            return "Antigravity: 未安装 agy CLI"
        } else if agyMonitor.isHookConfigured && agyMonitor.isChatGPTHookConfigured {
            return "Antigravity & ChatGPT: 待命中（Hook 已就绪）"
        } else if agyMonitor.isChatGPTHookConfigured {
            return "ChatGPT: 待命中（Hook 已就绪）"
        } else {
            return agyMonitor.isHookConfigured ? "Antigravity: 待命中（Hook 已就绪）" : "Antigravity: 未配置 Hook"
        }
    }

    // MARK: - Top Page Switcher
    private var pageSwitcher: some View {
        HStack(spacing: 3) {
            ForEach(StatusMenuPage.allCases) { page in
                let selected = viewModel.activePage == page
                Button {
                    viewModel.activePage = page
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: page.icon)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(page.rawValue)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? .white : .white.opacity(0.58))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected ? Color.white.opacity(0.16) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
    }

    // MARK: - Page 1: Main Quick Actions
    @ViewBuilder
    private var mainPage: some View {
        let isExpanded = notchController?.state.isExpanded ?? false
        actionRow(
            id: "toggle-island",
            icon: isExpanded ? "chevron.up.circle" : "rectangle.topthird.inset.filled",
            iconColor: IslandTheme.blue,
            title: isExpanded ? "收起灵动岛" : "展开 / 固定灵动岛",
            shortcut: "⌃⌥Space"
        ) {
            onDismiss()
            notchController?.toggleManualExpand()
        }

        actionRow(
            id: "tab-shortcuts",
            icon: "square.grid.2x2",
            iconColor: IslandTheme.blue,
            title: "快捷应用启动"
        ) {
            onDismiss()
            notchController?.openTab(.shortcuts, pin: true)
        }

        actionRow(
            id: "tab-agy",
            icon: "sparkles",
            iconColor: IslandTheme.gBlue,
            title: "Antigravity 进度与对话",
            shortcut: "⇧⌥A"
        ) {
            onDismiss()
            notchController?.openTab(.agy, pin: true)
        }

        actionRow(
            id: "tab-clipboard",
            icon: "doc.on.clipboard",
            iconColor: IslandTheme.purple,
            title: "剪贴板历史",
            shortcut: "⇧⌥V"
        ) {
            onDismiss()
            notchController?.openTab(.clipboard, pin: true)
        }

        actionRow(
            id: "tab-shelf",
            icon: "tray.and.arrow.down",
            iconColor: IslandTheme.green,
            title: "文件临时中转站"
        ) {
            onDismiss()
            notchController?.openTab(.shelf, pin: true)
        }

        actionRow(
            id: "tab-notes",
            icon: "note.text",
            iconColor: IslandTheme.amber,
            title: "快捷便签",
            shortcut: "⇧⌥N"
        ) {
            onDismiss()
            notchController?.openTab(.notes, pin: true)
        }

        actionRow(
            id: "pomodoro",
            icon: focusTimer.isActive ? "timer.circle.fill" : "timer",
            iconColor: focusTimer.isActive ? IslandTheme.amber : .white.opacity(0.75),
            title: focusTimer.isActive
                ? "专注计时中 \(focusTimer.formattedRemaining)（点击重置）"
                : "开始 25 分钟番茄专注"
        ) {
            if focusTimer.isActive {
                focusTimer.reset()
            } else {
                focusTimer.start(minutes: 25)
            }
            onDismiss()
        }

        menuDivider

        toggleRow(
            id: "quick-selection-toggle",
            icon: "character.cursor.ibeam",
            title: "划词助手（复制 / 翻译 / AI）",
            isOn: selectionMonitor.isEnabled
        ) {
            selectionMonitor.toggleWithPrivacyConsent()
            viewModel.bump()
        }

        if selectionMonitor.isEnabled,
           let bundleID = viewModel.frontmostBundleID,
           let appName = viewModel.frontmostAppName {
            let excluded = selectionMonitor.isExcluded(bundleID: bundleID)
            actionRow(
                id: "quick-exclude-front",
                icon: excluded ? "play.circle" : "hand.raised",
                iconColor: excluded ? IslandTheme.green : IslandTheme.amber,
                title: excluded ? "恢复在「\(appName)」中划词" : "在「\(appName)」中禁用划词"
            ) {
                selectionMonitor.toggleExclusion(for: bundleID)
                viewModel.bump()
            }
        }

        toggleRow(
            id: "quick-smooth-scroll-toggle",
            icon: "computermouse",
            title: "鼠标丝滑滚动（模拟触控板）",
            isOn: smoothScroll.isEnabled
        ) {
            smoothScroll.toggleWithPermissionCheck()
            viewModel.bump()
        }

        menuDivider

        actionRow(
            id: "hook-sync",
            icon: agyMonitor.isHookConfigured ? "checkmark.seal.fill" : "bolt.badge.a",
            iconColor: agyMonitor.isHookConfigured ? IslandTheme.green : IslandTheme.amber,
            title: agyMonitor.isHookConfigured ? "重新同步 Antigravity 实时 Hook" : "一键配置 Antigravity 实时 Hook"
        ) {
            onDismiss()
            agyMonitor.installHook()
            notchController?.openTab(.agy, pin: true)
        }

        if agyMonitor.isChatGPTAppInstalled || agyMonitor.isChatGPTHookConfigured {
            actionRow(
                id: "chatgpt-hook-sync",
                icon: agyMonitor.isChatGPTHookConfigured ? "checkmark.seal.fill" : "bolt.badge.checkmark",
                iconColor: agyMonitor.isChatGPTHookConfigured ? AIBrand.openai.accentColor : IslandTheme.amber,
                title: agyMonitor.isChatGPTHookConfigured ? "重新同步 ChatGPT 桌面版实时 Hook" : "一键配置 ChatGPT 桌面版实时 Hook"
            ) {
                onDismiss()
                agyMonitor.installChatGPTHook()
                notchController?.openTab(.agy, pin: true)
            }
        }

        actionRow(
            id: "check-update",
            icon: updater.readyRelease != nil ? "arrow.clockwise.circle.fill" : "arrow.triangle.2.circlepath",
            iconColor: (updater.readyRelease != nil || updater.availableRelease != nil) ? IslandTheme.greenBright : .white.opacity(0.75),
            title: updateRowTitle
        ) {
            if updater.readyRelease != nil {
                onDismiss()
                updater.applyStagedUpdateAndRestart()
            } else if let release = updater.availableRelease {
                onDismiss()
                notchController?.openTab(.overview, pin: true)
                updater.downloadAndStage(release, silent: false)
            } else {
                updater.checkForUpdates(userInitiated: true)
            }
        }

        actionRow(
            id: "clear-clipboard",
            icon: "trash",
            iconColor: IslandTheme.red.opacity(0.85),
            title: "清空剪贴板历史"
        ) {
            services.clipboard.clearAll()
            onDismiss()
        }
    }

    // MARK: - Page 2: Selection Assistant
    @ViewBuilder
    private var selectionPage: some View {
        sectionLabel("划词控制")

        toggleRow(
            id: "sel-enable",
            icon: "character.cursor.ibeam",
            title: "启用全局划词助手",
            isOn: selectionMonitor.isEnabled
        ) {
            selectionMonitor.toggleWithPrivacyConsent()
            viewModel.bump()
        }

        if let bundleID = viewModel.frontmostBundleID,
           let appName = viewModel.frontmostAppName {
            let excluded = selectionMonitor.isExcluded(bundleID: bundleID)
            toggleRow(
                id: "sel-exclude-app",
                icon: "nosign",
                title: "在「\(appName)」中禁用划词",
                isOn: excluded
            ) {
                selectionMonitor.toggleExclusion(for: bundleID)
                viewModel.bump()
            }
        }

        menuDivider
        sectionLabel("划词翻译引擎")

        checkRow(
            id: "engine-youdao",
            icon: "bolt.fill",
            title: "有道智云（默认 · 极速）",
            checked: selectionTranslator.provider == .youdao
        ) {
            selectionTranslator.setProvider(.youdao)
            if !selectionTranslator.hasYoudaoCredentials {
                onDismiss()
                selectionTranslator.presentYoudaoConfigDialog()
            } else {
                viewModel.bump()
            }
        }

        checkRow(
            id: "engine-agycli",
            icon: "terminal",
            title: "官方 agy CLI",
            checked: selectionTranslator.provider == .agyCli
        ) {
            selectionTranslator.setProvider(.agyCli)
            viewModel.bump()
        }

        menuDivider

        actionRow(
            id: "youdao-config",
            icon: "key.fill",
            iconColor: selectionTranslator.hasYoudaoCredentials ? IslandTheme.green : IslandTheme.amber,
            title: selectionTranslator.hasYoudaoCredentials
                ? "编辑有道翻译密钥（已配置 ✓）"
                : "配置有道翻译密钥（待填密钥）"
        ) {
            onDismiss()
            selectionTranslator.presentYoudaoConfigDialog()
        }

        menuDivider
        sectionLabel("AI 模型（OpenAI 格式）")

        ForEach(selectionAI.config.profiles) { profile in
            checkRow(
                id: "ai-profile-\(profile.id)",
                icon: profile.hasAPIKey ? "sparkles" : "key",
                title: "\(profile.name) · \(profile.model)\(profile.hasAPIKey ? "" : "（待填密钥）")",
                checked: selectionAI.activeProfile.id == profile.id
            ) {
                selectionAI.selectProfile(id: profile.id)
                viewModel.bump()
            }
        }

        HStack(spacing: 4) {
            Text("思考强度")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.66))
                .padding(.leading, 8)
            Spacer()
            ForEach(AIReasoningEffort.allCases) { level in
                let isSelected = selectionAI.activeProfile.reasoningEffort == level
                Button(action: {
                    selectionAI.updateActiveReasoningEffort(level)
                    viewModel.bump()
                }) {
                    Text(level.displayName)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.58))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(isSelected ? IslandTheme.blue.opacity(0.32) : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .padding(.trailing, 4)

        actionRow(
            id: "ai-config-window",
            icon: "slider.horizontal.3",
            iconColor: selectionAI.hasActiveAPIKey ? IslandTheme.green : IslandTheme.amber,
            title: selectionAI.hasActiveAPIKey
                ? "管理模型、接口与密钥（已配置 ✓）"
                : "添加模型与填写 API 密钥…"
        ) {
            onDismiss()
            selectionAI.presentConfigWindow()
        }
    }

    // MARK: - Page 3: Animations & Previews
    @ViewBuilder
    private var previewPage: some View {
        sectionLabel("任务进度动画样式")

        let currentStyle = notchController?.liveAnimationStyle ?? .notchHalo
        checkRow(
            id: "style-halo",
            icon: "circle.dashed",
            title: "环绕刘海流光（默认）",
            checked: currentStyle == .notchHalo
        ) {
            notchController?.liveAnimationStyle = .notchHalo
            viewModel.bump()
            if !agyMonitor.isActivelyWorking && !services.agyChat.isStreaming {
                notchController?.previewGoogleLiveActivity()
            }
        }

        checkRow(
            id: "style-ears",
            icon: "rectangle.split.3x1",
            title: "刘海两侧（左 Logo + 右进度环）",
            checked: currentStyle == .sideEars
        ) {
            notchController?.liveAnimationStyle = .sideEars
            viewModel.bump()
            if !agyMonitor.isActivelyWorking && !services.agyChat.isStreaming {
                notchController?.previewGoogleLiveActivity()
            }
        }

        menuDivider
        sectionLabel("预览刘海动效与提醒")

        actionRow(id: "prev-live", icon: "sparkles", iconColor: IslandTheme.gBlue, title: "运行中刘海 Google 动效") {
            onDismiss()
            notchController?.previewGoogleLiveActivity()
        }
        actionRow(id: "prev-success", icon: "checkmark.circle.fill", iconColor: IslandTheme.green, title: "任务完成提醒（绿）") {
            onDismiss()
            notchController?.triggerPreviewAlert(kind: .success)
        }
        actionRow(id: "prev-approval", icon: "hand.raised.fill", iconColor: IslandTheme.amber, title: "等待同意 / 选择提醒（琥珀）") {
            onDismiss()
            notchController?.triggerPreviewAlert(kind: .approval)
        }
        actionRow(id: "prev-error", icon: "exclamationmark.triangle.fill", iconColor: IslandTheme.red, title: "任务失败提醒（红）") {
            onDismiss()
            notchController?.triggerPreviewAlert(kind: .error)
        }
        actionRow(id: "prev-power", icon: "bolt.fill", iconColor: IslandTheme.green, title: "充电连接动效") {
            onDismiss()
            notchController?.previewSystemHUD(.powerConnected(percent: 82, watts: 67, timeToFullMinutes: 38))
        }
        actionRow(id: "prev-airpods", icon: "airpodspro", iconColor: IslandTheme.blue, title: "AirPods 耳机连接动效") {
            onDismiss()
            notchController?.previewSystemHUD(.audioDeviceChanged(name: "AirPods Pro", isBluetooth: true, isAirPods: true, batteryPercent: 94))
        }
        actionRow(id: "prev-volume", icon: "speaker.wave.2.fill", iconColor: .white.opacity(0.85), title: "音量调节动效") {
            onDismiss()
            notchController?.previewSystemHUD(.volume(level: 0.68, isMuted: false))
        }
        actionRow(id: "prev-download", icon: "arrow.down.circle.fill", iconColor: IslandTheme.blue, title: "浏览器下载完成胶囊") {
            onDismiss()
            notchController?.previewDownloadToast()
        }
        actionRow(id: "prev-quota", icon: "gauge.with.dots.needle.33percent", iconColor: IslandTheme.amber, title: "模型额度阈值提醒胶囊") {
            onDismiss()
            notchController?.previewQuotaAlert()
        }
    }

    // MARK: - Page 4: Preferences
    @ViewBuilder
    private var prefsPage: some View {
        sectionLabel("交互与显示")

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.topthird.inset.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(IslandTheme.blue)
                    .frame(width: 16, alignment: .center)
                Text("默认打开页面")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
            }
            .padding(.horizontal, 8)

            let preferTaskDock = notchController?.preferTaskWindowDock ?? false
            let currentDefaultTab = notchController?.defaultTab ?? .agy

            // Prominent preferred mode: floating Mini Task Window Dock beneath the notch
            Button(action: {
                notchController?.preferTaskWindowDock = true
                viewModel.bump()
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(preferTaskDock ? .white : IslandTheme.blue)
                    Text("任务窗口")
                        .font(.system(size: 11, weight: preferTaskDock ? .semibold : .medium))
                        .foregroundStyle(preferTaskDock ? .white : .white.opacity(0.84))
                    Spacer()
                    Text("不展开大岛 · 迷你任务卡")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(preferTaskDock ? .white.opacity(0.88) : .white.opacity(0.45))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(preferTaskDock ? IslandTheme.blue.opacity(0.36) : Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(preferTaskDock ? IslandTheme.blue.opacity(0.62) : Color.white.opacity(0.08), lineWidth: 0.6)
                        )
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 4),
                    GridItem(.flexible(), spacing: 4),
                    GridItem(.flexible(), spacing: 4)
                ],
                spacing: 4
            ) {
                ForEach(IslandTab.allCases) { tab in
                    let isSelected = !preferTaskDock && currentDefaultTab == tab
                    Button(action: {
                        notchController?.preferTaskWindowDock = false
                        notchController?.defaultTab = tab
                        viewModel.bump()
                    }) {
                        HStack(spacing: 3.5) {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 9, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSelected ? IslandTheme.blue.opacity(0.32) : Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .stroke(isSelected ? IslandTheme.blue.opacity(0.55) : Color.clear, lineWidth: 0.6)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 4)

        toggleRow(id: "pref-hotkeys", icon: "command", title: "全局快捷键（⌃⌥Space / ⇧⌥V/N/A）", isOn: hotKeys.isEnabled) {
            hotKeys.isEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(
            id: "pref-follow-screen",
            icon: "display.2",
            title: "多屏时跟随鼠标所在屏幕",
            isOn: notchController?.displayPlacementMode == .followMouseScreen
        ) {
            guard let controller = notchController else { return }
            controller.displayPlacementMode = controller.displayPlacementMode == .followMouseScreen
                ? .builtInNotchPreferred
                : .followMouseScreen
            viewModel.bump()
        }
        toggleRow(id: "pref-hover-delay", icon: "cursorarrow.motionlines", title: "顶部悬停防误触延迟（90ms）", isOn: notchController?.hoverDelayEnabled ?? true) {
            notchController?.hoverDelayEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-fullscreen", icon: "rectangle.inset.filled", title: "全屏应用时暂停悬停展开", isOn: notchController?.pauseHoverInFullscreen ?? true) {
            notchController?.pauseHoverInFullscreen.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-duo-statusbar", icon: "circle.dotted.and.circle", title: "菜单栏显示三合一状态环（电量/网络/音量）", isOn: services.duoStatusBar.isEnabled) {
            services.duoStatusBar.isEnabled.toggle()
            viewModel.bump()
        }

        menuDivider
        sectionLabel("丝滑滚动（模拟触控板）")

        toggleRow(
            id: "pref-smooth-scroll",
            icon: "computermouse",
            title: "启用外接鼠标 120Hz 丝滑滚动",
            isOn: smoothScroll.isEnabled
        ) {
            smoothScroll.toggleWithPermissionCheck()
            viewModel.bump()
        }

        HStack(spacing: 4) {
            Text("滚动手感")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.66))
                .padding(.leading, 8)
            Spacer()
            ForEach(SmoothScrollPreset.allCases) { preset in
                let isSelected = smoothScroll.preset == preset
                Button(action: {
                    smoothScroll.preset = preset
                    viewModel.bump()
                }) {
                    Text(preset.displayName)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.58))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(isSelected ? IslandTheme.blue.opacity(0.32) : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .padding(.trailing, 4)

        toggleRow(
            id: "pref-smooth-reverse",
            icon: "arrow.up.arrow.down",
            title: "独立反转鼠标滚轮方向（不影响触控板）",
            isOn: smoothScroll.reverseDirection
        ) {
            smoothScroll.reverseDirection.toggle()
            viewModel.bump()
        }

        toggleRow(
            id: "pref-smooth-shift-horiz",
            icon: "arrow.left.arrow.right",
            title: "Shift + 滚轮横向丝滑滚动",
            isOn: smoothScroll.shiftHorizontalScroll
        ) {
            smoothScroll.shiftHorizontalScroll.toggle()
            viewModel.bump()
        }

        if let bundleID = viewModel.frontmostBundleID,
           let appName = viewModel.frontmostAppName {
            let excluded = smoothScroll.isExcluded(bundleID: bundleID)
            toggleRow(
                id: "pref-smooth-exclude-app",
                icon: "nosign",
                title: "在「\(appName)」中禁用丝滑滚动",
                isOn: excluded
            ) {
                smoothScroll.toggleExclusion(for: bundleID)
                viewModel.bump()
            }
        }

        menuDivider
        sectionLabel("动效与通知")

        toggleRow(id: "pref-sysevents", icon: "speaker.wave.2", title: "系统实时动效（充电 / 耳机 / 音量）", isOn: systemEvents.isEnabled) {
            systemEvents.isEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-downloads", icon: "arrow.down.doc", title: "浏览器下载完成后显示在灵动岛", isOn: downloadsMonitor.isEnabled) {
            downloadsMonitor.isEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-quota-autorefresh", icon: "arrow.triangle.2.circlepath", title: "自动后台刷新模型额度（多账号可关）", isOn: agyQuota.autoRefreshEnabled) {
            agyQuota.autoRefreshEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-quota", icon: "chart.bar.xaxis", title: "模型额度阈值与重置提醒", isOn: agyQuota.alertsEnabled) {
            agyQuota.alertsEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-liveanim", icon: "sparkles", title: "刘海实时活动动效（AGY / 倒计时）", isOn: notchController?.liveNotchAnimationEnabled ?? true) {
            notchController?.liveNotchAnimationEnabled.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-sound", icon: "bell", title: "提醒提示音", isOn: agyMonitor.soundEnabled) {
            agyMonitor.soundEnabled.toggle()
            viewModel.bump()
        }

        menuDivider
        sectionLabel("通用")

        toggleRow(id: "pref-login", icon: "power", title: "开机自动启动", isOn: launchAtLogin.isEnabled) {
            launchAtLogin.toggle()
            viewModel.bump()
        }
        toggleRow(id: "pref-autoupdate", icon: "arrow.triangle.2.circlepath", title: "自动下载更新（手动点击重启）", isOn: updater.autoCheckEnabled) {
            updater.autoCheckEnabled.toggle()
            viewModel.bump()
        }
    }

    // MARK: - Footer
    private var footerBar: some View {
        HStack {
            Text("NotchIsland v\(updater.currentVersion)")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.leading, 4)

            Spacer()

            StatusMenuQuitButton(onQuit: onQuit)
        }
    }

    // MARK: - Reusable Zero-Lag Row Components
    private var updateRowTitle: String {
        switch updater.status {
        case .readyToRestart(let release):
            return "新版本 v\(release.version) 已就绪 · 点击重启更新"
        case .available(let release):
            return "发现新版本 v\(release.version) · 点击下载更新"
        case .checking:
            return "正在检查更新…"
        case .downloading(let ver, let p):
            return "正在后台下载 v\(ver) (\(Int((p * 100).rounded()))%)…"
        case .verifying(let ver):
            return "正在校验 v\(ver) 签名与哈希…"
        case .installing(let ver):
            return "正在替换并重启至 v\(ver)…"
        case .upToDate:
            return "已是最新版本 (v\(updater.currentVersion)) ✓"
        case .failed:
            return "检查更新失败 · 点击重试"
        case .idle:
            return "检查更新… (当前 v\(updater.currentVersion))"
        }
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.7)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.44))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 3)
            .padding(.bottom, 2)
    }

    private func actionRow(
        id: String,
        icon: String,
        iconColor: Color,
        title: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        StatusMenuActionRow(
            icon: icon,
            iconColor: iconColor,
            title: title,
            shortcut: shortcut,
            scrollGate: scrollGate,
            action: action
        )
    }

    private func toggleRow(
        id: String,
        icon: String,
        title: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        StatusMenuToggleRow(
            icon: icon,
            title: title,
            isOn: isOn,
            scrollGate: scrollGate,
            action: action
        )
    }

    private func checkRow(
        id: String,
        icon: String,
        title: String,
        checked: Bool,
        action: @escaping () -> Void
    ) -> some View {
        StatusMenuCheckRow(
            icon: icon,
            title: title,
            checked: checked,
            scrollGate: scrollGate,
            action: action
        )
    }
}

// MARK: - Isolated Zero-Lag Status Menu Rows & Scroll Gate

@MainActor
private final class MenuScrollGate {
    var isScrolling: Bool = false
}

private struct MenuScrollGateObserver: NSViewRepresentable {
    let gate: MenuScrollGate

    func makeNSView(context: Context) -> MenuScrollGateNSView {
        let view = MenuScrollGateNSView()
        view.gate = gate
        return view
    }

    func updateNSView(_ nsView: MenuScrollGateNSView, context: Context) {
        nsView.gate = gate
    }

    static func dismantleNSView(_ nsView: MenuScrollGateNSView, coordinator: ()) {
        nsView.teardown()
    }
}

private final class MenuScrollGateNSView: NSView {
    var gate: MenuScrollGate?
    nonisolated(unsafe) private var scrollMonitor: Any?
    nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
    private weak var observedClipView: NSClipView?
    private var settleWorkItem: DispatchWorkItem?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installObservers()
            DispatchQueue.main.async { [weak self] in
                self?.attachClipViewObserver()
            }
        } else {
            teardown()
        }
    }

    private func installObservers() {
        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, let win = self.window, event.window === win {
                        self.markScrolling()
                    }
                }
                return event
            }
        }
        attachClipViewObserver()
    }

    private func attachClipViewObserver() {
        guard let clipView = enclosingScrollView?.contentView, clipView !== observedClipView else { return }
        if let obs = boundsObserver {
            NotificationCenter.default.removeObserver(obs)
            boundsObserver = nil
        }
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.markScrolling()
            }
        }
    }

    private func markScrolling() {
        gate?.isScrolling = true
        settleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.settleWorkItem = nil
                self?.gate?.isScrolling = false
            }
        }
        settleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.095, execute: work)
    }

    func teardown() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        gate?.isScrolling = false
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
            self.boundsObserver = nil
        }
        observedClipView = nil
    }

    deinit {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
        }
    }
}

private struct StatusMenuQuitButton: View {
    let onQuit: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onQuit) {
            HStack(spacing: 5) {
                Image(systemName: "power")
                    .font(.system(size: 10, weight: .semibold))
                Text("退出")
                    .font(.system(size: 11.5, weight: .medium))
                Text("⌘Q")
                    .font(.system(size: 10, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .foregroundStyle(isHovered ? .white : .white.opacity(0.76))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? IslandTheme.red.opacity(0.32) : Color.white.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
    }
}

private struct StatusMenuActionRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let shortcut: String?
    let scrollGate: MenuScrollGate
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 16, alignment: .center)

                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(isHovered ? 0.98 : 0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.13) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if scrollGate.isScrolling {
                if isHovered { isHovered = false }
                return
            }
            if isHovered != hovering { isHovered = hovering }
        }
    }
}

private struct StatusMenuToggleRow: View {
    let icon: String
    let title: String
    let isOn: Bool
    let scrollGate: MenuScrollGate
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isOn ? IslandTheme.blue : .white.opacity(0.50))
                    .frame(width: 16, alignment: .center)

                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(isHovered ? 0.98 : 0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                Capsule()
                    .fill(isOn ? IslandTheme.green : Color.white.opacity(0.16))
                    .frame(width: 28, height: 15)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: 11, height: 11)
                            .padding(2)
                    }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.13) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if scrollGate.isScrolling {
                if isHovered { isHovered = false }
                return
            }
            if isHovered != hovering { isHovered = hovering }
        }
    }
}

private struct StatusMenuCheckRow: View {
    let icon: String
    let title: String
    let checked: Bool
    let scrollGate: MenuScrollGate
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(checked ? IslandTheme.blue : .white.opacity(0.55))
                    .frame(width: 16, alignment: .center)

                Text(title)
                    .font(.system(size: 12, weight: checked ? .medium : .regular))
                    .foregroundStyle(.white.opacity(isHovered || checked ? 0.98 : 0.84))
                    .lineLimit(1)

                Spacer(minLength: 6)

                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(IslandTheme.blue)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.13) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if scrollGate.isScrolling {
                if isHovered { isHovered = false }
                return
            }
            if isHovered != hovering { isHovered = hovering }
        }
    }
}
