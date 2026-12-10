import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

private struct RunningAppMeta: Sendable {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let bundleURL: URL?
    let isHidden: Bool
}

private struct AXWindowMeta {
    let title: String
    let frame: CGRect
    let isMinimized: Bool
}

struct DesktopWindowItem: Identifiable, Equatable, Sendable {
    /// Positive `CGWindowID` for a specific window, or synthetic negative-mapped ID for a running app with no visible window.
    let id: UInt64
    let cgWindowID: CGWindowID?
    let pid: pid_t
    let appName: String
    let bundleIdentifier: String?
    let bundleURL: URL?
    let windowTitle: String
    let frame: CGRect
    let isMinimized: Bool
    let isFrontmost: Bool

    var displayTitle: String {
        let trimmed = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    var subtitle: String? {
        let trimmed = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == appName {
            return nil
        }
        return appName
    }
}

/// Discovers all running macOS desktop apps & windows (QQ, WeChat, Chrome, Gemini, Antigravity, IDEs, etc.)
/// off the main thread — works cleanly with Stage Manager, Spaces, hidden/Dock-only apps, and Electron apps.
@MainActor
final class WindowTaskManager: ObservableObject {
    @Published private(set) var windows: [DesktopWindowItem] = []

    private var iconCache: [String: NSImage] = [:]
    private var refreshTask: Task<Void, Never>?

    private static let excludedBundleIDs: Set<String> = [
        "com.dwh.NotchIsland",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.WindowManager",
        "com.apple.Spotlight",
        "com.apple.systemuiserver",
        "com.apple.loginwindow",
        "com.apple.ScreenSaver.Engine"
    ]

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func icon(for item: DesktopWindowItem) -> NSImage {
        let cacheKey = item.bundleIdentifier ?? "pid-\(item.pid)"
        if let cached = iconCache[cacheKey] {
            return cached
        }
        let img: NSImage
        if let app = NSRunningApplication(processIdentifier: item.pid), let appIcon = app.icon {
            img = appIcon
        } else if let url = item.bundleURL {
            img = NSWorkspace.shared.icon(forFile: url.path)
        } else if let bid = item.bundleIdentifier,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            img = NSWorkspace.shared.icon(forFile: appURL.path)
        } else {
            img = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        img.size = NSSize(width: 64, height: 64)
        iconCache[cacheKey] = img
        return img
    }

    /// Instant off-main-thread window & running-app discovery (~2ms).
    func refresh() {
        refreshTask?.cancel()

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1

        var appMetaList: [RunningAppMeta] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, app.processIdentifier != ownPID else { continue }
            if let bid = app.bundleIdentifier, Self.excludedBundleIDs.contains(bid) { continue }
            let name = app.localizedName ?? app.bundleIdentifier ?? "App"
            appMetaList.append(
                RunningAppMeta(
                    pid: app.processIdentifier,
                    name: name,
                    bundleID: app.bundleIdentifier,
                    bundleURL: app.bundleURL,
                    isHidden: app.isHidden
                )
            )
        }

        let capturedApps = appMetaList
        refreshTask = Task { [weak self] in
            let discovered = await Task.detached(priority: .userInitiated) {
                Self.enumerateDesktopWindows(runningApps: capturedApps, frontmostPID: frontPID)
            }.value

            guard !Task.isCancelled, let self else { return }
            self.windows = discovered
        }
    }

    func activate(_ item: DesktopWindowItem) {
        guard let app = NSRunningApplication(processIdentifier: item.pid) else {
            if let url = item.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }
        if app.isHidden {
            app.unhide()
        }

        if item.cgWindowID != nil, AXIsProcessTrusted() {
            Self.raiseSpecificAXWindow(for: item)
        }

        NSApp.yieldActivation(to: app)
        let activated = app.activate()

        // If the app had no open window (e.g. WeChat closed to Dock) or activate didn't surface a window,
        // trigger a Dock-style reopen via NSWorkspace.
        if item.cgWindowID == nil || !activated, let url = item.bundleURL ?? app.bundleURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
    }

    func closeWindow(_ item: DesktopWindowItem) {
        guard item.cgWindowID != nil, AXIsProcessTrusted() else { return }
        if Self.pressAXCloseButton(for: item) {
            windows.removeAll { $0.id == item.id }
        }
    }

    func hideApp(_ item: DesktopWindowItem) {
        guard let app = NSRunningApplication(processIdentifier: item.pid) else { return }
        app.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.refresh()
        }
    }

    // MARK: - Window & Running-App Discovery (Off-Main)

    nonisolated private static func enumerateDesktopWindows(
        runningApps: [RunningAppMeta],
        frontmostPID: pid_t
    ) -> [DesktopWindowItem] {
        let appMetaByPID = Dictionary(uniqueKeysWithValues: runningApps.map { ($0.pid, $0) })
        let rawList = (CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []

        let axTrusted = AXIsProcessTrusted()
        var axWindowsByPID: [pid_t: [AXWindowMeta]] = [:]
        if axTrusted {
            for app in runningApps {
                let list = readStandardAXWindows(for: app.pid)
                if !list.isEmpty {
                    axWindowsByPID[app.pid] = list
                }
            }
        }

        // Collect candidate windows in z-order without discarding Stage Manager / cross-space windows
        var candidates: [DesktopWindowItem] = []
        var seenWindowIDs = Set<CGWindowID>()

        for entry in rawList {
            guard let pidNum = entry[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            let pid = pid_t(pidNum.int32Value)
            guard let meta = appMetaByPID[pid] else { continue }

            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }

            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let idNum = entry[kCGWindowNumber as String] as? NSNumber else { continue }
            let windowID = CGWindowID(idNum.uint32Value)
            guard !seenWindowIDs.contains(windowID) else { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            guard frame.width >= 150, frame.height >= 100 else { continue }

            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            var rawTitle = ((entry[kCGWindowName as String] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // Use AX ONLY to enrich missing titles and detect true Dock minimization
            // (never reject Stage Manager / Chrome / WeChat windows when AX frame differs)
            var isMinimized = false
            if let axList = axWindowsByPID[pid] {
                if let matched = matchAXWindow(frame: frame, title: rawTitle, in: axList) {
                    if rawTitle.isEmpty && !matched.title.isEmpty {
                        rawTitle = matched.title
                    }
                    isMinimized = matched.isMinimized
                }
            }

            // Skip off-screen untitled Electron/Chromium helper surfaces unless the app is hidden
            if !isOnScreen && rawTitle.isEmpty && !meta.isHidden {
                continue
            }

            seenWindowIDs.insert(windowID)
            candidates.append(
                DesktopWindowItem(
                    id: UInt64(windowID),
                    cgWindowID: windowID,
                    pid: pid,
                    appName: meta.name,
                    bundleIdentifier: meta.bundleID,
                    bundleURL: meta.bundleURL,
                    windowTitle: rawTitle,
                    frame: frame,
                    isMinimized: isMinimized,
                    isFrontmost: false
                )
            )
        }

        // Strict 1-app-per-card deduplication (by PID and bundleIdentifier) so WeChat/QQ/Electron
        // apps never produce duplicate tiles, picking the best visible window title for each app.
        var result: [DesktopWindowItem] = []
        var representedPIDs = Set<pid_t>()
        var representedBundleIDs = Set<String>()

        // Put frontmost app first, then non-minimized in z-order, then minimized
        let ordered = candidates.sorted { lhs, rhs in
            let lFront = lhs.pid == frontmostPID && !lhs.isMinimized
            let rFront = rhs.pid == frontmostPID && !rhs.isMinimized
            if lFront != rFront { return lFront }
            if lhs.isMinimized != rhs.isMinimized { return !lhs.isMinimized }
            let lHasTitle = !lhs.windowTitle.isEmpty && lhs.windowTitle != lhs.appName
            let rHasTitle = !rhs.windowTitle.isEmpty && rhs.windowTitle != rhs.appName
            if lhs.pid == rhs.pid && lHasTitle != rHasTitle { return lHasTitle }
            return false
        }

        for item in ordered {
            guard !representedPIDs.contains(item.pid) else { continue }
            if let bid = item.bundleIdentifier, representedBundleIDs.contains(bid) { continue }

            representedPIDs.insert(item.pid)
            if let bid = item.bundleIdentifier {
                representedBundleIDs.insert(bid)
            }

            let isFront = item.pid == frontmostPID && !item.isMinimized
            result.append(
                DesktopWindowItem(
                    id: item.id,
                    cgWindowID: item.cgWindowID,
                    pid: item.pid,
                    appName: item.appName,
                    bundleIdentifier: item.bundleIdentifier,
                    bundleURL: item.bundleURL,
                    windowTitle: item.windowTitle,
                    frame: item.frame,
                    isMinimized: item.isMinimized,
                    isFrontmost: isFront
                )
            )
        }

        // Fallback: ensure every running Dock app (e.g., WeChat closed to Dock, Chrome/Gemini in Stage Manager
        // or on another Space) still appears as a single clean switchable card.
        for app in runningApps {
            guard !representedPIDs.contains(app.pid) else { continue }
            if let bid = app.bundleID, representedBundleIDs.contains(bid) { continue }
            // Skip Finder if it has no open windows
            if app.bundleID == "com.apple.finder" { continue }

            representedPIDs.insert(app.pid)
            if let bid = app.bundleID {
                representedBundleIDs.insert(bid)
            }

            let axTitle = axWindowsByPID[app.pid]?.first(where: { !$0.title.isEmpty })?.title ?? ""
            let isMin = axWindowsByPID[app.pid]?.first?.isMinimized ?? false
            let syntheticID: UInt64 = (1 << 62) | UInt64(UInt32(bitPattern: app.pid))

            result.append(
                DesktopWindowItem(
                    id: syntheticID,
                    cgWindowID: nil,
                    pid: app.pid,
                    appName: app.name,
                    bundleIdentifier: app.bundleID,
                    bundleURL: app.bundleURL,
                    windowTitle: axTitle,
                    frame: .zero,
                    isMinimized: isMin,
                    isFrontmost: app.pid == frontmostPID
                )
            )
        }

        return Array(result.prefix(20))
    }

    // MARK: - Accessibility Helpers

    nonisolated private static func readStandardAXWindows(for pid: pid_t) -> [AXWindowMeta] {
        let appEl = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement] else {
            return []
        }

        var result: [AXWindowMeta] = []
        for win in axWindows {
            let role = axStringAttribute(win, kAXRoleAttribute) ?? ""
            guard role == (kAXWindowRole as String) else { continue }

            let subrole = axStringAttribute(win, kAXSubroleAttribute) ?? ""
            guard subrole.isEmpty || subrole == (kAXStandardWindowSubrole as String) else { continue }

            let frame = axFrame(win) ?? .zero
            let title = (axStringAttribute(win, kAXTitleAttribute) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var minRef: CFTypeRef?
            let isMin = (AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success)
                && ((minRef as? Bool) ?? false)

            result.append(AXWindowMeta(title: title, frame: frame, isMinimized: isMin))
        }
        return result
    }

    nonisolated private static func matchAXWindow(frame: CGRect, title: String, in axList: [AXWindowMeta]) -> AXWindowMeta? {
        if !title.isEmpty {
            if let exactTitle = axList.first(where: { $0.title == title }) {
                return exactTitle
            }
        }
        if axList.count == 1 {
            return axList[0]
        }
        guard let closest = axList.min(by: { frameDistance($0.frame, frame) < frameDistance($1.frame, frame) }) else {
            return nil
        }
        return frameDistance(closest.frame, frame) < 160 ? closest : nil
    }

    nonisolated private static func findMatchingAXWindow(for item: DesktopWindowItem) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(item.pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement], !axWindows.isEmpty else {
            return nil
        }

        let targetTitle = item.windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetTitle.isEmpty {
            if let exact = axWindows.first(where: { (axStringAttribute($0, kAXTitleAttribute) ?? "") == targetTitle }) {
                return exact
            }
        }

        if item.frame != .zero {
            var bestWin: AXUIElement?
            var bestDist = CGFloat.greatestFiniteMagnitude
            for win in axWindows {
                if let f = axFrame(win) {
                    let d = frameDistance(f, item.frame)
                    if d < bestDist {
                        bestDist = d
                        bestWin = win
                    }
                }
            }
            if let bestWin { return bestWin }
        }
        return axWindows.first
    }

    nonisolated private static func raiseSpecificAXWindow(for item: DesktopWindowItem) {
        guard let win = findMatchingAXWindow(for: item) else { return }
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let isMin = minimizedRef as? Bool, isMin {
            AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(win, kAXRaiseAction as CFString)
    }

    nonisolated private static func pressAXCloseButton(for item: DesktopWindowItem) -> Bool {
        guard let win = findMatchingAXWindow(for: item) else { return false }
        var closeBtnRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute as CFString, &closeBtnRef) == .success,
              let closeBtn = closeBtnRef else {
            return false
        }
        let closeEl = closeBtn as! AXUIElement
        return AXUIElementPerformAction(closeEl, kAXPressAction as CFString) == .success
    }

    nonisolated private static func axStringAttribute(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    nonisolated private static func axFrame(_ el: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    nonisolated private static func frameDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.origin.x - b.origin.x) + abs(a.origin.y - b.origin.y) + abs(a.width - b.width) + abs(a.height - b.height)
    }
}
