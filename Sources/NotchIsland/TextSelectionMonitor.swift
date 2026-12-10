import AppKit
import ApplicationServices
import Combine
import Foundation

struct CapturedTextSelection: Equatable {
    let text: String
    let anchorPoint: NSPoint
    let sourceBundleID: String?
    let sourceAppName: String?
}

/// Compliant, strictly opt-in global text selection monitor.
///
/// Privacy & Compliance Guarantees:
/// - Disabled by default; never triggers Accessibility prompts until the user explicitly consents.
/// - Never logs keystrokes; only observes mouse drag/double-click completion to read the active selection.
/// - Hard-skips secure password fields (`AXSecureTextField`) and common password managers.
/// - Prefers zero-side-effect `AXSelectedText`; only falls back to snapshot-and-restore `⌘C` when an app
///   (e.g. Electron / Chromium) does not expose Accessibility selected text, suppressing `ClipboardMonitor`
///   during the brief capture window so clipboard history is never polluted.
@MainActor
final class TextSelectionMonitor: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published private(set) var needsReauthorization: Bool = false
    @Published private(set) var userExcludedBundleIDs: Set<String> = []

    var onSelectionCaptured: ((CapturedTextSelection) -> Void)?
    var onDismissRequested: (() -> Void)?
    var shouldIgnoreClickAt: ((NSPoint) -> Bool)?

    private weak var clipboardMonitor: ClipboardMonitor?

    private let enabledKey = "com.dwh.NotchIsland.selectionAssistantEnabled"
    private let excludedAppsKey = "com.dwh.NotchIsland.selectionExcludedBundleIDs"

    private let builtInSensitiveBundleIDs: Set<String> = [
        "com.dwh.NotchIsland",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane"
    ]

    private var globalMouseMonitor: Any?
    private var globalDismissMonitor: Any?
    private var trustPollTimer: Timer?
    private var trustPollDeadline: Date?

    private var mouseDownLocation: NSPoint?
    private var mouseDownTime: TimeInterval = 0
    private var didDragSinceMouseDown: Bool = false
    private var pendingExtractTask: Task<Void, Never>?
    private var isSyntheticCopyInFlight = false

    init(clipboardMonitor: ClipboardMonitor) {
        self.clipboardMonitor = clipboardMonitor
        if let saved = UserDefaults.standard.stringArray(forKey: excludedAppsKey) {
            self.userExcludedBundleIDs = Set(saved)
        }
        self.isAccessibilityTrusted = AXIsProcessTrusted()

        // Restore previously opted-in state only if Accessibility permission is still granted;
        // otherwise flag `needsReauthorization` so the user gets a one-click restore cue and
        // automatic recovery as soon as permission is re-enabled.
        let savedEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        if savedEnabled && self.isAccessibilityTrusted {
            self.isEnabled = true
            self.needsReauthorization = false
            startMonitors()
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
                isEnabled = true
                startMonitors()
            }
        } else {
            if isEnabled {
                isEnabled = false
                stopMonitors()
            }
            needsReauthorization = savedEnabled
        }
    }

    func toggleWithPrivacyConsent() {
        if isEnabled {
            setEnabled(false)
            return
        }

        refreshTrustStatus()
        if isAccessibilityTrusted {
            setEnabled(true)
            return
        }

        let previouslyConsented = UserDefaults.standard.bool(forKey: enabledKey)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if previouslyConsented {
            alert.messageText = "需重新勾选「辅助功能」以恢复划词助手"
            alert.informativeText = """
            检测到应用签名发生变化（例如首次升级到稳定证书签名版），macOS 暂停了先前的辅助功能授权。

            请在打开的「辅助功能」列表中，将 NotchIsland 关闭再重新开启（或移除后重新勾选），勾选后划词助手会自动恢复；今后同证书更新将不再需要重新授权。
            """
            alert.addButton(withTitle: "打开辅助功能设置")
            alert.addButton(withTitle: "暂时关闭划词")
        } else {
            // Present transparent privacy consent dialog before requesting Accessibility permission
            alert.messageText = "启用划词助手需要「辅助功能」权限"
            alert.informativeText = """
            开启后，鼠标划选文字松手时会在光标旁弹出极简胶囊（复制 / 翻译 / 问 Gemini / 存便签）。

            隐私与合规承诺：
            • 气泡弹出 100% 本地离线完成，绝不后台静默上传划选内容
            • 自动跳过密码输入框与常见密码管理器，绝不记录键盘击键
            • 仅在你主动点击「翻译」或「问 Gemini」时，才将该段文字发送至已配置的翻译接口（有道智云）或本机官方 agy CLI 处理
            • 随时可在菜单栏关闭或在特定应用中一键屏蔽
            """
            alert.addButton(withTitle: "同意并前往授权")
            alert.addButton(withTitle: "暂不开启")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            if previouslyConsented {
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
            isAccessibilityTrusted = true
            isEnabled = true
            needsReauthorization = false
            UserDefaults.standard.set(true, forKey: enabledKey)
            startMonitors()
        } else {
            isEnabled = false
            needsReauthorization = false
            UserDefaults.standard.set(false, forKey: enabledKey)
            stopMonitors()
            onDismissRequested?()
        }
    }

    func toggleExclusion(for bundleID: String) {
        guard !bundleID.isEmpty, !builtInSensitiveBundleIDs.contains(bundleID) else { return }
        if userExcludedBundleIDs.contains(bundleID) {
            userExcludedBundleIDs.remove(bundleID)
        } else {
            userExcludedBundleIDs.insert(bundleID)
        }
        UserDefaults.standard.set(Array(userExcludedBundleIDs), forKey: excludedAppsKey)
    }

    func isExcluded(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return builtInSensitiveBundleIDs.contains(bundleID) || userExcludedBundleIDs.contains(bundleID)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func stop() {
        stopMonitors()
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        pendingExtractTask?.cancel()
        pendingExtractTask = nil
    }

    private func requestAccessibilityPermissionAndWait() {
        // Trigger macOS native prompt entry so NotchIsland appears in Privacy -> Accessibility list
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()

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

    private func startMonitors() {
        stopMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseEvent(event)
            }
        }

        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.rightMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Our own synthetic ⌘C keyDown is visible to this monitor; it must not cancel the capture.
                if self?.isSyntheticCopyInFlight == true { return }
                self?.pendingExtractTask?.cancel()
                self?.onDismissRequested?()
            }
        }
    }

    private func stopMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let globalDismissMonitor {
            NSEvent.removeMonitor(globalDismissMonitor)
            self.globalDismissMonitor = nil
        }
        pendingExtractTask?.cancel()
        pendingExtractTask = nil
    }

    private func handleMouseEvent(_ event: NSEvent) {
        let loc = NSEvent.mouseLocation

        // Ignore clicks occurring inside our own floating selection popup
        if shouldIgnoreClickAt?(loc) == true {
            return
        }

        switch event.type {
        case .leftMouseDown:
            pendingExtractTask?.cancel()
            onDismissRequested?()
            mouseDownLocation = loc
            mouseDownTime = Date().timeIntervalSinceReferenceDate
            didDragSinceMouseDown = false

        case .leftMouseDragged:
            if let start = mouseDownLocation {
                let dist = hypot(loc.x - start.x, loc.y - start.y)
                if dist >= 6 {
                    didDragSinceMouseDown = true
                }
            }

        case .leftMouseUp:
            let clickCount = event.clickCount
            let wasDrag = didDragSinceMouseDown
            let downTime = mouseDownTime
            mouseDownLocation = nil
            didDragSinceMouseDown = false

            // Only trigger on actual drag-selection or double/triple-click word/line selection
            let isLikelySelection = wasDrag || clickCount >= 2
            guard isLikelySelection else { return }

            // Ignore extremely long drags (e.g., dragging windows/files for > 8s)
            let duration = Date().timeIntervalSinceReferenceDate - downTime
            guard duration < 8.0 else { return }

            // Skip if an external file drag was just released
            guard !isExcludedFrontmostApp() else { return }

            let frontApp = NSWorkspace.shared.frontmostApplication
            let bundleID = frontApp?.bundleIdentifier
            let appName = frontApp?.localizedName

            pendingExtractTask?.cancel()
            pendingExtractTask = Task { [weak self] in
                // Small settle delay so target app finishes updating its selection range
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, let self, self.isEnabled else { return }

                // Ensure mouse button is still released
                guard NSEvent.pressedMouseButtons == 0 else { return }

                if let text = await self.extractSelectedText() {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, trimmed.count <= 4000 else { return }
                    let selection = CapturedTextSelection(
                        text: trimmed,
                        anchorPoint: loc,
                        sourceBundleID: bundleID,
                        sourceAppName: appName
                    )
                    self.onSelectionCaptured?(selection)
                }
            }

        default:
            break
        }
    }

    private func isExcludedFrontmostApp() -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return true }
        if frontApp.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        return isExcluded(bundleID: frontApp.bundleIdentifier)
    }

    /// Reads selected text via Accessibility first (zero clipboard side effects),
    /// falling back to a suppressed snapshot-and-restore `⌘C` for Electron/Chromium apps.
    private func extractSelectedText() async -> String? {
        guard AXIsProcessTrusted() else {
            refreshTrustStatus()
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)

        if focusErr == .success, let focusedObj = focusedRef {
            let element = focusedObj as! AXUIElement

            // Hard compliance guard: never read from secure password fields or non-text chrome controls
            if let role = copyStringAttribute(element, kAXRoleAttribute) {
                if role == "AXSecureTextField" || role == "AXScrollBar" || role == "AXButton" || role == "AXMenuItem" {
                    return nil
                }
            }
            if let subrole = copyStringAttribute(element, kAXSubroleAttribute),
               subrole == "AXSecureTextField" {
                return nil
            }

            // 1. Primary path: direct AXSelectedText (zero clipboard impact)
            if let selected = copyStringAttribute(element, kAXSelectedTextAttribute),
               !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return selected
            }
        }

        // 2. Fallback path: snapshot current pasteboard -> synthetic Cmd+C -> read -> restore
        return await extractViaSuppressedPasteboardCopy()
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success, let str = value as? String else { return nil }
        return str
    }

    private func extractViaSuppressedPasteboardCopy() async -> String? {
        let pb = NSPasteboard.general
        clipboardMonitor?.beginInternalSuppression()
        defer {
            clipboardMonitor?.endInternalSuppression()
        }

        // Snapshot all existing pasteboard items and their raw type payloads
        let snapshot: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }

        let beforeCount = pb.changeCount
        isSyntheticCopyInFlight = true
        defer {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                self?.isSyntheticCopyInFlight = false
            }
        }
        postSyntheticCommandC()

        // Wait briefly for the frontmost app to process Cmd+C
        try? await Task.sleep(for: .milliseconds(75))
        guard !Task.isCancelled else {
            restorePasteboard(pb, snapshot: snapshot)
            return nil
        }

        var capturedText: String?
        if pb.changeCount != beforeCount {
            let types = Set(pb.types ?? [])
            let hasConcealed = types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            if !hasConcealed {
                capturedText = pb.string(forType: .string)
            }
            restorePasteboard(pb, snapshot: snapshot)
        }

        return capturedText
    }

    private func postSyntheticCommandC() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCodeC: CGKeyCode = 8 // 'c' on ANSI layout
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func restorePasteboard(_ pb: NSPasteboard, snapshot: [[(NSPasteboard.PasteboardType, Data)]]) {
        pb.clearContents()
        guard !snapshot.isEmpty else { return }
        var restoredItems: [NSPasteboardItem] = []
        for entries in snapshot {
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            restoredItems.append(item)
        }
        pb.writeObjects(restoredItems)
    }
}
