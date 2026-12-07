import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let metricsMonitor = SystemMetricsMonitor()
    private let clipboardMonitor = ClipboardMonitor()
    private let fileShelfStore = FileShelfStore()
    private let notesStore = NotesStore()
    private let agyMonitor = AntigravityMonitor()
    private let agyChat = AntigravityChatService()
    private let portMonitor = PortMonitor()
    private let systemEventsMonitor = SystemEventsMonitor()
    private let launchAtLogin = LaunchAtLoginManager()
    private var notchController: NotchPanelController?

    private var summaryMenuItem: NSMenuItem?
    private var agySummaryMenuItem: NSMenuItem?
    private var toggleMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var soundToggleMenuItem: NSMenuItem?
    private var liveAnimToggleMenuItem: NSMenuItem?
    private var systemEventsToggleMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let controller = NotchPanelController(
            metricsMonitor: metricsMonitor,
            clipboardMonitor: clipboardMonitor,
            fileShelfStore: fileShelfStore,
            notesStore: notesStore,
            agyMonitor: agyMonitor,
            agyChat: agyChat,
            portMonitor: portMonitor,
            systemEventsMonitor: systemEventsMonitor
        )
        controller.onQuitRequested = {
            NSApp.terminate(nil)
        }
        controller.start()
        self.notchController = controller

        setupStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        notchController?.stop()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "NotchIsland"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "NotchIsland 灵动岛"
        }

        let menu = NSMenu()
        menu.delegate = self

        let summary = NSMenuItem(title: "内存状态读取中...", action: nil, keyEquivalent: "")
        summary.isEnabled = false
        menu.addItem(summary)
        self.summaryMenuItem = summary

        let agySummary = NSMenuItem(title: "Antigravity: 待命中", action: nil, keyEquivalent: "")
        agySummary.isEnabled = false
        menu.addItem(agySummary)
        self.agySummaryMenuItem = agySummary

        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "展开 / 固定灵动岛", action: #selector(toggleIsland), keyEquivalent: "i")
        toggle.target = self
        menu.addItem(toggle)
        self.toggleMenuItem = toggle

        let openAgy = NSMenuItem(title: "打开 Antigravity 进度与对话", action: #selector(openAgyTab), keyEquivalent: "")
        openAgy.target = self
        menu.addItem(openAgy)

        let openClipboard = NSMenuItem(title: "打开剪贴板历史", action: #selector(openClipboardTab), keyEquivalent: "")
        openClipboard.target = self
        menu.addItem(openClipboard)

        let openShelf = NSMenuItem(title: "打开文件临时中转站", action: #selector(openShelfTab), keyEquivalent: "")
        openShelf.target = self
        menu.addItem(openShelf)

        let openNotes = NSMenuItem(title: "打开快捷便签", action: #selector(openNotesTab), keyEquivalent: "")
        openNotes.target = self
        menu.addItem(openNotes)

        menu.addItem(.separator())

        // Preview alert toast submenu so user can test all 3 toast styles anytime
        let previewItem = NSMenuItem(title: "预览灵动岛提醒效果", action: nil, keyEquivalent: "")
        let previewMenu = NSMenu()
        let testLive = NSMenuItem(title: "预览：运行中刘海 Google 动效", action: #selector(previewGoogleLive), keyEquivalent: "")
        testLive.target = self
        previewMenu.addItem(testLive)
        previewMenu.addItem(.separator())
        let testSuccess = NSMenuItem(title: "预览：任务完成提醒（绿）", action: #selector(previewSuccessToast), keyEquivalent: "")
        testSuccess.target = self
        previewMenu.addItem(testSuccess)
        let testApproval = NSMenuItem(title: "预览：等待同意/选择提醒（琥珀）", action: #selector(previewApprovalToast), keyEquivalent: "")
        testApproval.target = self
        previewMenu.addItem(testApproval)
        let testError = NSMenuItem(title: "预览：任务失败提醒（红）", action: #selector(previewErrorToast), keyEquivalent: "")
        testError.target = self
        previewMenu.addItem(testError)
        previewMenu.addItem(.separator())
        let testPower = NSMenuItem(title: "预览：充电连接动效", action: #selector(previewPowerHUD), keyEquivalent: "")
        testPower.target = self
        previewMenu.addItem(testPower)
        let testAirPods = NSMenuItem(title: "预览：AirPods 耳机连接动效", action: #selector(previewAirPodsHUD), keyEquivalent: "")
        testAirPods.target = self
        previewMenu.addItem(testAirPods)
        let testVolume = NSMenuItem(title: "预览：音量调节动效", action: #selector(previewVolumeHUD), keyEquivalent: "")
        testVolume.target = self
        previewMenu.addItem(testVolume)
        previewItem.submenu = previewMenu
        menu.addItem(previewItem)

        menu.addItem(.separator())

        let sysEventsItem = NSMenuItem(title: "系统实时动效（充电 / 耳机 / 音量）", action: #selector(toggleSystemEvents), keyEquivalent: "")
        sysEventsItem.target = self
        menu.addItem(sysEventsItem)
        self.systemEventsToggleMenuItem = sysEventsItem

        let liveAnimItem = NSMenuItem(title: "任务运行时显示刘海动效", action: #selector(toggleLiveNotchAnimation), keyEquivalent: "")
        liveAnimItem.target = self
        menu.addItem(liveAnimItem)
        self.liveAnimToggleMenuItem = liveAnimItem

        let soundItem = NSMenuItem(title: "提醒提示音", action: #selector(toggleAlertSound), keyEquivalent: "")
        soundItem.target = self
        menu.addItem(soundItem)
        self.soundToggleMenuItem = soundItem

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        self.launchAtLoginMenuItem = loginItem

        menu.addItem(.separator())

        let clearClip = NSMenuItem(title: "清空剪贴板历史", action: #selector(clearClipboardHistory), keyEquivalent: "")
        clearClip.target = self
        menu.addItem(clearClip)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 NotchIsland", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        self.statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        metricsMonitor.refresh()
        launchAtLogin.refreshStatus()

        let snap = metricsMonitor.snapshot
        let memStr = "\(snap.usagePercent)% (\(SystemMetricsMonitor.formatBytes(snap.usedBytes)))"
        let swapStr = SystemMetricsMonitor.formatBytes(snap.swapUsedBytes)
        summaryMenuItem?.title = "内存 \(memStr) · Swap \(swapStr)"

        if let session = agyMonitor.primarySession {
            agySummaryMenuItem?.title = "Antigravity: \(session.status.displayLabel) · \(session.workspace)"
        } else {
            agySummaryMenuItem?.title = "Antigravity: 待命中"
        }

        if let isExpanded = notchController?.state.isExpanded, isExpanded {
            toggleMenuItem?.title = "收起灵动岛"
        } else {
            toggleMenuItem?.title = "展开 / 固定灵动岛"
        }

        launchAtLoginMenuItem?.state = launchAtLogin.isEnabled ? .on : .off
        soundToggleMenuItem?.state = agyMonitor.soundEnabled ? .on : .off
        liveAnimToggleMenuItem?.state = (notchController?.liveNotchAnimationEnabled ?? true) ? .on : .off
        systemEventsToggleMenuItem?.state = systemEventsMonitor.isEnabled ? .on : .off
    }

    @objc private func toggleIsland() {
        notchController?.toggleManualExpand()
    }

    @objc private func openAgyTab() {
        notchController?.openTab(.agy, pin: true)
    }

    @objc private func openClipboardTab() {
        notchController?.openTab(.clipboard, pin: true)
    }

    @objc private func previewGoogleLive() {
        notchController?.previewGoogleLiveActivity()
    }

    @objc private func toggleLiveNotchAnimation() {
        notchController?.liveNotchAnimationEnabled.toggle()
    }

    @objc private func openShelfTab() {
        notchController?.openTab(.shelf, pin: true)
    }

    @objc private func openNotesTab() {
        notchController?.openTab(.notes, pin: true)
    }

    @objc private func previewSuccessToast() {
        notchController?.triggerPreviewAlert(kind: .success)
    }

    @objc private func previewApprovalToast() {
        notchController?.triggerPreviewAlert(kind: .approval)
    }

    @objc private func previewErrorToast() {
        notchController?.triggerPreviewAlert(kind: .error)
    }

    @objc private func previewPowerHUD() {
        notchController?.previewSystemHUD(.powerConnected(percent: 82, watts: 67, timeToFullMinutes: 38))
    }

    @objc private func previewAirPodsHUD() {
        notchController?.previewSystemHUD(.audioDeviceChanged(name: "AirPods Pro", isBluetooth: true, isAirPods: true, batteryPercent: 94))
    }

    @objc private func previewVolumeHUD() {
        notchController?.previewSystemHUD(.volume(level: 0.68, isMuted: false))
    }

    @objc private func toggleSystemEvents() {
        systemEventsMonitor.isEnabled.toggle()
    }

    @objc private func toggleAlertSound() {
        agyMonitor.soundEnabled.toggle()
    }

    @objc private func toggleLaunchAtLogin() {
        launchAtLogin.toggle()
    }

    @objc private func clearClipboardHistory() {
        clipboardMonitor.clearAll()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
