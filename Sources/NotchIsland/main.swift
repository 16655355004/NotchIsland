import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let instanceGuard = SingleInstanceGuard()
    private var statusItem: NSStatusItem?
    private let services = IslandServices()
    private var notchController: NotchPanelController?
    private var statusMenuController: StatusMenuController?
    private var selectionPopupController: SelectionPopupController?

    private var agyQuota: AntigravityQuotaService { services.agyQuota }
    private var agyEnv: AgyEnvironmentManager { services.agyEnv }
    private var updater: AppUpdaterService { services.updater }
    private var hotKeyManager: HotKeyManager { services.hotKeys }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance enforcement: if another instance is already running, wake it up and exit cleanly.
        guard instanceGuard.acquirePrimaryInstanceLock() else {
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        let controller = NotchPanelController(services: services)
        controller.start()
        self.notchController = controller
        self.selectionPopupController = SelectionPopupController(services: services, notchController: controller)

        let menuController = StatusMenuController(services: services, notchController: controller)
        menuController.onQuitRequested = {
            NSApp.terminate(nil)
        }
        self.statusMenuController = menuController

        // Refresh quota immediately once user consents to auto-install agy CLI
        agyEnv.onCliInstalled = { [weak self] in
            self?.agyQuota.markStale()
            self?.agyQuota.refresh(force: true)
        }

        // Stop any in-app agy CLI chat stream before manual account switching
        agyQuota.onBeforeAccountSwitch = { [weak self] in
            self?.services.agyChat.stopGeneration()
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
        services.duoStatusBar.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if notchController?.state.mode != .expanded {
            notchController?.toggleManualExpand()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusMenuController?.stop()
        hotKeyManager.stop()
        selectionPopupController?.stop()
        notchController?.stop()
        instanceGuard.release()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "NotchIsland.MainMenu"
        item.isVisible = true
        if let button = item.button {
            if let rawLogo = BrandLogoLoader.appLogo() {
                let targetSize = NSSize(width: 18, height: 18)
                let statusIcon = NSImage(size: targetSize, flipped: false) { rect in
                    NSGraphicsContext.current?.imageInterpolation = .high
                    // Slightly overscan to trim AppIcon.icns outer shadow margin for crisp optical sizing
                    let drawRect = rect.insetBy(dx: -1.5, dy: -1.5)
                    rawLogo.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                    return true
                }
                statusIcon.isTemplate = false
                statusIcon.accessibilityDescription = "NotchIsland"
                button.image = statusIcon
            } else {
                let fallback = NSImage(
                    systemSymbolName: "rectangle.topthird.inset.filled",
                    accessibilityDescription: "NotchIsland"
                )
                fallback?.isTemplate = true
                button.image = fallback
            }
            // Avoid macOS menu bar tooltip residue bug (toolTip can get stuck floating on screen)
            button.toolTip = nil
            button.target = self
            button.action = #selector(toggleStatusMenu(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    @objc private func toggleStatusMenu(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        statusMenuController?.toggle(relativeTo: button)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
