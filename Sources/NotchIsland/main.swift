import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let instanceGuard = SingleInstanceGuard()
    private var statusItem: NSStatusItem?
    private let services = IslandServices()
    private var notchController: NotchPanelController?
    private var selectionPopupController: SelectionPopupController?

    private var metricsMonitor: SystemMetricsMonitor { services.metrics }
    private var clipboardMonitor: ClipboardMonitor { services.clipboard }
    private var agyMonitor: AntigravityMonitor { services.agyMonitor }
    private var agyQuota: AntigravityQuotaService { services.agyQuota }
    private var agyEnv: AgyEnvironmentManager { services.agyEnv }
    private var updater: AppUpdaterService { services.updater }
    private var systemEventsMonitor: SystemEventsMonitor { services.systemEvents }
    private var downloadsMonitor: DownloadsMonitor { services.downloadsMonitor }
    private var focusTimer: FocusTimerManager { services.focusTimer }
    private var hotKeyManager: HotKeyManager { services.hotKeys }
    private var launchAtLogin: LaunchAtLoginManager { services.launchAtLogin }
    private var selectionMonitor: TextSelectionMonitor { services.selectionMonitor }

    private var summaryMenuItem: NSMenuItem?
    private var agySummaryMenuItem: NSMenuItem?
    private var toggleMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var soundToggleMenuItem: NSMenuItem?
    private var liveAnimToggleMenuItem: NSMenuItem?
    private var systemEventsToggleMenuItem: NSMenuItem?
    private var downloadsMonitorToggleMenuItem: NSMenuItem?
    private var quotaAlertsToggleMenuItem: NSMenuItem?
    private var hotKeyToggleMenuItem: NSMenuItem?
    private var followMouseScreenMenuItem: NSMenuItem?
    private var hoverDelayMenuItem: NSMenuItem?
    private var fullscreenPauseMenuItem: NSMenuItem?
    private var autoCheckUpdateMenuItem: NSMenuItem?
    private var checkUpdateMenuItem: NSMenuItem?
    private var hookSetupMenuItem: NSMenuItem?
    private var timerQuickMenuItem: NSMenuItem?
    private var selectionToggleMenuItem: NSMenuItem?
    private var selectionExcludeFrontAppMenuItem: NSMenuItem?
    private var youdaoConfigMenuItem: NSMenuItem?
    private var translationYoudaoMenuItem: NSMenuItem?
    private var translationAgyCliMenuItem: NSMenuItem?
    private var liveStyleHaloMenuItem: NSMenuItem?
    private var liveStyleSideEarsMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance enforcement: if another instance is already running, wake it up and exit cleanly.
        guard instanceGuard.acquirePrimaryInstanceLock() else {
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        let controller = NotchPanelController(services: services)
        controller.onQuitRequested = {
            NSApp.terminate(nil)
        }
        controller.start()
        self.notchController = controller
        self.selectionPopupController = SelectionPopupController(services: services, notchController: controller)

        // Refresh quota immediately once user consents to auto-install agy CLI
        agyEnv.onCliInstalled = { [weak self] in
            self?.agyQuota.markStale()
            self?.agyQuota.refresh(force: true)
        }

        // Release single-instance lock right before relaunching into updated app bundle
        updater.onBeforeRelaunchTerminate = { [weak self] in
            self?.instanceGuard.release()
        }
        updater.start()

        // Wake & expand existing island when user launches app a second time
        instanceGuard.observeReopenRequests { [weak self] in
            self?.notchController?.toggleManualExpand()
        }

        // Global zero-permission hotkeys
        hotKeyManager.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleIsland:
                self.notchController?.toggleManualExpand()
            case .openClipboard:
                self.notchController?.openTab(.clipboard, pin: true)
            case .openNotes:
                self.notchController?.openTab(.notes, pin: true)
            case .openAgy:
                self.notchController?.openTab(.agy, pin: true)
            }
        }
        hotKeyManager.start()

        setupStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.stop()
        selectionPopupController?.stop()
        notchController?.stop()
        instanceGuard.release()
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
            button.toolTip = "NotchIsland 灵动岛 (⌃⌥Space)"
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

        let toggle = NSMenuItem(title: "展开 / 固定灵动岛（⌃⌥Space）", action: #selector(toggleIsland), keyEquivalent: "i")
        toggle.target = self
        menu.addItem(toggle)
        self.toggleMenuItem = toggle

        let openAgy = NSMenuItem(title: "Antigravity 进度与对话（⇧⌥A）", action: #selector(openAgyTab), keyEquivalent: "")
        openAgy.target = self
        menu.addItem(openAgy)

        let openClipboard = NSMenuItem(title: "剪贴板历史（⇧⌥V）", action: #selector(openClipboardTab), keyEquivalent: "")
        openClipboard.target = self
        menu.addItem(openClipboard)

        let openShelf = NSMenuItem(title: "文件临时中转站", action: #selector(openShelfTab), keyEquivalent: "")
        openShelf.target = self
        menu.addItem(openShelf)

        let openNotes = NSMenuItem(title: "快捷便签（⇧⌥N）", action: #selector(openNotesTab), keyEquivalent: "")
        openNotes.target = self
        menu.addItem(openNotes)

        let quickTimer = NSMenuItem(title: "开始 25 分钟番茄专注", action: #selector(toggleQuickPomodoro), keyEquivalent: "")
        quickTimer.target = self
        menu.addItem(quickTimer)
        self.timerQuickMenuItem = quickTimer

        menu.addItem(.separator())

        let selectionToggle = NSMenuItem(title: "划词助手（复制 / 翻译 / 问 Gemini / 存便签）", action: #selector(toggleSelectionAssistant), keyEquivalent: "")
        selectionToggle.target = self
        menu.addItem(selectionToggle)
        self.selectionToggleMenuItem = selectionToggle

        let excludeFront = NSMenuItem(title: "在当前应用中暂停划词", action: #selector(toggleExcludeFrontmostApp), keyEquivalent: "")
        excludeFront.target = self
        menu.addItem(excludeFront)
        self.selectionExcludeFrontAppMenuItem = excludeFront

        let youdaoConfig = NSMenuItem(title: "配置有道翻译密钥…", action: #selector(configureYoudaoTranslation), keyEquivalent: "")
        youdaoConfig.target = self
        menu.addItem(youdaoConfig)
        self.youdaoConfigMenuItem = youdaoConfig

        let transEngineItem = NSMenuItem(title: "划词翻译引擎", action: nil, keyEquivalent: "")
        let transEngineMenu = NSMenu()
        let youdaoEngineItem = NSMenuItem(title: "有道智云（默认 · 极速）", action: #selector(selectYoudaoTranslationEngine), keyEquivalent: "")
        youdaoEngineItem.target = self
        transEngineMenu.addItem(youdaoEngineItem)
        self.translationYoudaoMenuItem = youdaoEngineItem

        let agyEngineItem = NSMenuItem(title: "官方 agy CLI", action: #selector(selectAgyCliTranslationEngine), keyEquivalent: "")
        agyEngineItem.target = self
        transEngineMenu.addItem(agyEngineItem)
        self.translationAgyCliMenuItem = agyEngineItem

        transEngineMenu.addItem(.separator())
        let youdaoSubConfig = NSMenuItem(title: "编辑有道应用 ID / 密钥…", action: #selector(configureYoudaoTranslation), keyEquivalent: "")
        youdaoSubConfig.target = self
        transEngineMenu.addItem(youdaoSubConfig)

        transEngineItem.submenu = transEngineMenu
        menu.addItem(transEngineItem)

        menu.addItem(.separator())

        let hookItem = NSMenuItem(title: "一键配置 Antigravity 实时 Hook", action: #selector(installAgyHook), keyEquivalent: "")
        hookItem.target = self
        menu.addItem(hookItem)
        self.hookSetupMenuItem = hookItem

        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(handleCheckOrInstallUpdate), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)
        self.checkUpdateMenuItem = updateItem

        // Task progress animation style selector
        let animStyleItem = NSMenuItem(title: "任务进度动画样式", action: nil, keyEquivalent: "")
        let animStyleMenu = NSMenu()
        let haloStyleItem = NSMenuItem(title: "环绕刘海流光（默认）", action: #selector(selectNotchHaloStyle), keyEquivalent: "")
        haloStyleItem.target = self
        animStyleMenu.addItem(haloStyleItem)
        self.liveStyleHaloMenuItem = haloStyleItem

        let sideEarsStyleItem = NSMenuItem(title: "刘海两侧（左 Logo + 右进度环）", action: #selector(selectSideEarsStyle), keyEquivalent: "")
        sideEarsStyleItem.target = self
        animStyleMenu.addItem(sideEarsStyleItem)
        self.liveStyleSideEarsMenuItem = sideEarsStyleItem
        animStyleItem.submenu = animStyleMenu
        menu.addItem(animStyleItem)

        // Preview alert toast submenu
        let previewItem = NSMenuItem(title: "预览灵动岛动效与提醒", action: nil, keyEquivalent: "")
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
        previewMenu.addItem(.separator())
        let testDownload = NSMenuItem(title: "预览：浏览器下载完成胶囊", action: #selector(previewDownloadToast), keyEquivalent: "")
        testDownload.target = self
        previewMenu.addItem(testDownload)
        let testQuota = NSMenuItem(title: "预览：模型额度阈值提醒胶囊", action: #selector(previewQuotaToast), keyEquivalent: "")
        testQuota.target = self
        previewMenu.addItem(testQuota)
        previewItem.submenu = previewMenu
        menu.addItem(previewItem)

        menu.addItem(.separator())

        // Preferences submenu to keep the main menu clean
        let prefsItem = NSMenuItem(title: "偏好设置", action: nil, keyEquivalent: "")
        let prefsMenu = NSMenu()

        let hotKeyItem = NSMenuItem(title: "启用全局快捷键（⌃⌥Space / ⇧⌥V/N/A）", action: #selector(toggleGlobalHotKeys), keyEquivalent: "")
        hotKeyItem.target = self
        prefsMenu.addItem(hotKeyItem)
        self.hotKeyToggleMenuItem = hotKeyItem

        let followScreenItem = NSMenuItem(title: "多屏时跟随鼠标所在屏幕", action: #selector(toggleFollowMouseScreen), keyEquivalent: "")
        followScreenItem.target = self
        prefsMenu.addItem(followScreenItem)
        self.followMouseScreenMenuItem = followScreenItem

        let hoverDelayItem = NSMenuItem(title: "顶部悬停防误触延迟（90ms）", action: #selector(toggleHoverDelay), keyEquivalent: "")
        hoverDelayItem.target = self
        prefsMenu.addItem(hoverDelayItem)
        self.hoverDelayMenuItem = hoverDelayItem

        let fullscreenItem = NSMenuItem(title: "全屏应用时暂停悬停展开", action: #selector(toggleFullscreenPause), keyEquivalent: "")
        fullscreenItem.target = self
        prefsMenu.addItem(fullscreenItem)
        self.fullscreenPauseMenuItem = fullscreenItem

        prefsMenu.addItem(.separator())

        let sysEventsItem = NSMenuItem(title: "系统实时动效（充电 / 耳机 / 音量）", action: #selector(toggleSystemEvents), keyEquivalent: "")
        sysEventsItem.target = self
        prefsMenu.addItem(sysEventsItem)
        self.systemEventsToggleMenuItem = sysEventsItem

        let downloadsItem = NSMenuItem(title: "浏览器下载完成后显示在灵动岛", action: #selector(toggleDownloadsMonitor), keyEquivalent: "")
        downloadsItem.target = self
        prefsMenu.addItem(downloadsItem)
        self.downloadsMonitorToggleMenuItem = downloadsItem

        let quotaAlertsItem = NSMenuItem(title: "模型额度阈值与重置提醒（50%/20%/10%/重置）", action: #selector(toggleQuotaAlerts), keyEquivalent: "")
        quotaAlertsItem.target = self
        prefsMenu.addItem(quotaAlertsItem)
        self.quotaAlertsToggleMenuItem = quotaAlertsItem

        let liveAnimItem = NSMenuItem(title: "刘海实时活动动效（AGY / 倒计时）", action: #selector(toggleLiveNotchAnimation), keyEquivalent: "")
        liveAnimItem.target = self
        prefsMenu.addItem(liveAnimItem)
        self.liveAnimToggleMenuItem = liveAnimItem

        let soundItem = NSMenuItem(title: "提醒提示音", action: #selector(toggleAlertSound), keyEquivalent: "")
        soundItem.target = self
        prefsMenu.addItem(soundItem)
        self.soundToggleMenuItem = soundItem

        prefsMenu.addItem(.separator())

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        prefsMenu.addItem(loginItem)
        self.launchAtLoginMenuItem = loginItem

        let autoUpdateItem = NSMenuItem(title: "自动检查更新", action: #selector(toggleAutoCheckUpdates), keyEquivalent: "")
        autoUpdateItem.target = self
        prefsMenu.addItem(autoUpdateItem)
        self.autoCheckUpdateMenuItem = autoUpdateItem

        prefsItem.submenu = prefsMenu
        menu.addItem(prefsItem)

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
        agyMonitor.checkHookStatus()
        agyEnv.refreshStatus()
        selectionMonitor.refreshTrustStatus()

        let snap = metricsMonitor.snapshot
        let memStr = "\(snap.usagePercent)% (\(SystemMetricsMonitor.formatBytes(snap.usedBytes)))"
        let swapStr = SystemMetricsMonitor.formatBytes(snap.swapUsedBytes)
        summaryMenuItem?.title = "内存 \(memStr) · CPU \(metricsMonitor.cpuUsagePercent)% · Swap \(swapStr)"

        if !agyEnv.isAntigravityAppInstalled {
            agySummaryMenuItem?.title = "Antigravity: 未安装客户端（点击 AGY 下载）"
        } else if !agyEnv.isCliInstalled {
            agySummaryMenuItem?.title = "Antigravity: 未安装 agy CLI（可在 AGY 页一键安装）"
        } else if let session = agyMonitor.primarySession {
            if agyMonitor.activeSessionCount > 1 {
                agySummaryMenuItem?.title = "Antigravity: \(agyMonitor.activeSessionCount) 个任务并行中 · \(session.workspace)"
            } else {
                agySummaryMenuItem?.title = "Antigravity: \(session.status.displayLabel) · \(session.workspace)"
            }
        } else {
            agySummaryMenuItem?.title = agyMonitor.isHookConfigured ? "Antigravity: 待命中（Hook 已就绪）" : "Antigravity: 未配置 Hook"
        }

        switch updater.status {
        case .available(let release):
            checkUpdateMenuItem?.title = "发现新版本 v\(release.version) · 立即更新"
        case .checking:
            checkUpdateMenuItem?.title = "正在检查更新…"
        case .downloading(let ver, let p):
            checkUpdateMenuItem?.title = "正在下载 v\(ver) (\(Int((p * 100).rounded()))%)…"
        case .installing(let ver):
            checkUpdateMenuItem?.title = "正在安装 v\(ver)…"
        case .upToDate:
            checkUpdateMenuItem?.title = "已是最新版本 (v\(updater.currentVersion)) ✓"
        case .failed:
            checkUpdateMenuItem?.title = "检查更新失败 · 点击重试"
        case .idle:
            checkUpdateMenuItem?.title = "检查更新… (当前 v\(updater.currentVersion))"
        }

        if let isExpanded = notchController?.state.isExpanded, isExpanded {
            toggleMenuItem?.title = "收起灵动岛（⌃⌥Space）"
        } else {
            toggleMenuItem?.title = "展开 / 固定灵动岛（⌃⌥Space）"
        }

        if focusTimer.isActive {
            timerQuickMenuItem?.title = "专注计时中 \(focusTimer.formattedRemaining)（点击重置）"
        } else {
            timerQuickMenuItem?.title = "开始 25 分钟番茄专注"
        }

        hookSetupMenuItem?.title = agyMonitor.isHookConfigured
            ? "重新同步 Antigravity 实时 Hook ✓"
            : "一键配置 Antigravity 实时 Hook"

        launchAtLoginMenuItem?.state = launchAtLogin.isEnabled ? .on : .off
        soundToggleMenuItem?.state = agyMonitor.soundEnabled ? .on : .off
        liveAnimToggleMenuItem?.state = (notchController?.liveNotchAnimationEnabled ?? true) ? .on : .off
        let currentStyle = notchController?.liveAnimationStyle ?? .notchHalo
        liveStyleHaloMenuItem?.state = currentStyle == .notchHalo ? .on : .off
        liveStyleSideEarsMenuItem?.state = currentStyle == .sideEars ? .on : .off
        systemEventsToggleMenuItem?.state = systemEventsMonitor.isEnabled ? .on : .off
        downloadsMonitorToggleMenuItem?.state = downloadsMonitor.isEnabled ? .on : .off
        quotaAlertsToggleMenuItem?.state = agyQuota.alertsEnabled ? .on : .off
        hotKeyToggleMenuItem?.state = hotKeyManager.isEnabled ? .on : .off
        followMouseScreenMenuItem?.state = (notchController?.displayPlacementMode == .followMouseScreen) ? .on : .off
        hoverDelayMenuItem?.state = (notchController?.hoverDelayEnabled ?? true) ? .on : .off
        fullscreenPauseMenuItem?.state = (notchController?.pauseHoverInFullscreen ?? true) ? .on : .off
        autoCheckUpdateMenuItem?.state = updater.autoCheckEnabled ? .on : .off
        selectionToggleMenuItem?.state = selectionMonitor.isEnabled ? .on : .off
        youdaoConfigMenuItem?.title = services.selectionTranslator.hasYoudaoCredentials
            ? "配置有道翻译密钥（已配置 ✓）"
            : "配置有道翻译密钥（待填密钥）"
        let currentTransProvider = services.selectionTranslator.provider
        translationYoudaoMenuItem?.state = currentTransProvider == .youdao ? .on : .off
        translationAgyCliMenuItem?.state = currentTransProvider == .agyCli ? .on : .off

        if let frontApp = NSWorkspace.shared.frontmostApplication,
           let bundleID = frontApp.bundleIdentifier,
           bundleID != Bundle.main.bundleIdentifier {
            let appName = frontApp.localizedName ?? bundleID
            let excluded = selectionMonitor.isExcluded(bundleID: bundleID)
            selectionExcludeFrontAppMenuItem?.title = excluded ? "恢复在「\(appName)」中划词" : "在「\(appName)」中禁用划词"
            selectionExcludeFrontAppMenuItem?.isHidden = !selectionMonitor.isEnabled
            selectionExcludeFrontAppMenuItem?.isEnabled = true
        } else {
            selectionExcludeFrontAppMenuItem?.isHidden = true
        }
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

    @objc private func openShelfTab() {
        notchController?.openTab(.shelf, pin: true)
    }

    @objc private func openNotesTab() {
        notchController?.openTab(.notes, pin: true)
    }

    @objc private func toggleQuickPomodoro() {
        if focusTimer.isActive {
            focusTimer.reset()
        } else {
            focusTimer.start(minutes: 25)
        }
    }

    @objc private func toggleSelectionAssistant() {
        selectionMonitor.toggleWithPrivacyConsent()
    }

    @objc private func toggleExcludeFrontmostApp() {
        guard let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        selectionMonitor.toggleExclusion(for: bundleID)
    }

    @objc private func configureYoudaoTranslation() {
        services.selectionTranslator.presentYoudaoConfigDialog()
    }

    @objc private func selectYoudaoTranslationEngine() {
        services.selectionTranslator.setProvider(.youdao)
        if !services.selectionTranslator.hasYoudaoCredentials {
            services.selectionTranslator.presentYoudaoConfigDialog()
        }
    }

    @objc private func selectAgyCliTranslationEngine() {
        services.selectionTranslator.setProvider(.agyCli)
    }

    @objc private func installAgyHook() {
        agyMonitor.installHook()
        notchController?.openTab(.agy, pin: true)
    }

    @objc private func handleCheckOrInstallUpdate() {
        if let release = updater.availableRelease {
            notchController?.openTab(.overview, pin: true)
            updater.downloadAndInstall(release)
        } else {
            updater.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func toggleAutoCheckUpdates() {
        updater.autoCheckEnabled.toggle()
    }

    @objc private func previewGoogleLive() {
        notchController?.previewGoogleLiveActivity()
    }

    @objc private func selectNotchHaloStyle() {
        guard let controller = notchController else { return }
        controller.liveAnimationStyle = .notchHalo
        if !agyMonitor.isActivelyWorking && !services.agyChat.isStreaming {
            controller.previewGoogleLiveActivity()
        }
    }

    @objc private func selectSideEarsStyle() {
        guard let controller = notchController else { return }
        controller.liveAnimationStyle = .sideEars
        if !agyMonitor.isActivelyWorking && !services.agyChat.isStreaming {
            controller.previewGoogleLiveActivity()
        }
    }

    @objc private func toggleLiveNotchAnimation() {
        notchController?.liveNotchAnimationEnabled.toggle()
    }

    @objc private func toggleGlobalHotKeys() {
        hotKeyManager.isEnabled.toggle()
    }

    @objc private func toggleFollowMouseScreen() {
        guard let controller = notchController else { return }
        controller.displayPlacementMode = controller.displayPlacementMode == .followMouseScreen
            ? .builtInNotchPreferred
            : .followMouseScreen
    }

    @objc private func toggleHoverDelay() {
        notchController?.hoverDelayEnabled.toggle()
    }

    @objc private func toggleFullscreenPause() {
        notchController?.pauseHoverInFullscreen.toggle()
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

    @objc private func previewDownloadToast() {
        notchController?.previewDownloadToast()
    }

    @objc private func previewQuotaToast() {
        notchController?.previewQuotaAlert()
    }

    @objc private func toggleSystemEvents() {
        systemEventsMonitor.isEnabled.toggle()
    }

    @objc private func toggleDownloadsMonitor() {
        downloadsMonitor.isEnabled.toggle()
    }

    @objc private func toggleQuotaAlerts() {
        agyQuota.alertsEnabled.toggle()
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
