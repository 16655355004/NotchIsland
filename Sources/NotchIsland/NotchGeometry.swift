import AppKit

enum DisplayPlacementMode: String, CaseIterable {
    case builtInNotchPreferred
    case followMouseScreen

    var displayName: String {
        switch self {
        case .builtInNotchPreferred: return "固定在内建刘海屏"
        case .followMouseScreen: return "跟随鼠标所在屏幕"
        }
    }
}

enum LiveNotchAnimationStyle: String, CaseIterable {
    case notchHalo
    case sideEars

    var displayName: String {
        switch self {
        case .notchHalo: return "环绕刘海流光"
        case .sideEars: return "刘海两侧（左 Logo + 右进度环）"
        }
    }
}

struct NotchGeometry: Equatable {
    let screenFrame: NSRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasPhysicalNotch: Bool

    // Full expanded Dynamic Island card dimensions (balanced widescreen with roomy left/right top ears)
    let expandedWidth: CGFloat = 628
    let expandedHeight: CGFloat = 392

    // Floating Mini Task Dock dimensions (sits directly beneath the physical notch without expanding the island)
    let taskDockMaxWidth: CGFloat = 608
    let taskDockTopGap: CGFloat = 8
    let taskDockSingleRowHeight: CGFloat = 132
    let taskDockTwoRowHeight: CGFloat = 218

    // Compact Live Activity Notch Ears dimensions (ultra-slim ears flanking physical camera notch)
    var liveActivityWidth: CGFloat { notchWidth + 84 }
    var liveActivityTimerWidth: CGFloat { notchWidth + 108 }
    var liveActivityHeight: CGFloat { max(notchHeight, 34) }

    // Concentric Around-Notch Halo dimensions (tight luminous rim wrapping physical camera notch)
    var liveActivityHaloWidth: CGFloat { notchWidth + 24 }
    var liveActivityHaloHeight: CGFloat { max(notchHeight, 34) + 6 }

    // Compact Alert Toast Pill dimensions (pops smoothly out of the notch on AGY events)
    let toastWidth: CGFloat = 420
    var toastHeight: CGFloat { max(notchHeight, 34) + 64 }

    // Compact Alcove-style System Event HUD dimensions (Power / Audio / Volume)
    let systemHUDWidth: CGFloat = 388
    var systemHUDHeight: CGFloat { max(notchHeight, 34) + 54 }

    // Transparent padding around the expanded card so drop shadows never clip
    let horizontalShadowPad: CGFloat = 22
    let bottomShadowPad: CGFloat = 28

    var panelWidth: CGFloat { max(expandedWidth, taskDockMaxWidth) + horizontalShadowPad * 2 }
    var panelHeight: CGFloat { expandedHeight + bottomShadowPad }

    var panelFrame: NSRect {
        // Align top edge +1pt into the top screen edge so Retina rounding never leaves a 1px gap
        NSRect(
            x: round(screenFrame.midX - panelWidth / 2),
            y: screenFrame.maxY - panelHeight + 1,
            width: panelWidth,
            height: panelHeight
        )
    }

    /// Hover zone at top-center of the screen when completely hidden.
    /// Extends past `screenFrame.maxY` by +24pt so fast flicks clamped at top bezel always trigger.
    var collapsedTriggerRect: NSRect {
        let width = max(notchWidth + 48, 240)
        let height = max(notchHeight + 6, 40)
        return NSRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.maxY - height,
            width: width,
            height: height + 24
        )
    }

    /// Hit zone while showing compact alert toast pill (includes small hysteresis margin for auto-dismiss pause)
    var toastHitRect: NSRect {
        let margin: CGFloat = 10
        return NSRect(
            x: screenFrame.midX - toastWidth / 2 - margin,
            y: screenFrame.maxY - toastHeight - margin,
            width: toastWidth + margin * 2,
            height: toastHeight + margin + 24
        )
    }

    /// Tight visual interactive bounds of the compact alert / download toast pill.
    /// Everything outside this rect inside the fixed-size `NSPanel` passes mouse events through to underlying apps.
    var toastInteractiveRect: NSRect {
        NSRect(
            x: round(screenFrame.midX - toastWidth / 2),
            y: screenFrame.maxY - toastHeight + 1,
            width: toastWidth,
            height: toastHeight + 24
        )
    }

    /// Hit zone while showing floating Mini Task Dock beneath the notch (bridges seamlessly from top bezel)
    func taskDockHitRect(windowCount: Int) -> NSRect {
        let margin: CGFloat = 14
        let dockHeight = windowCount > 5 ? taskDockTwoRowHeight : taskDockSingleRowHeight
        let totalHeight = max(notchHeight, 34) + taskDockTopGap + dockHeight
        return NSRect(
            x: screenFrame.midX - taskDockMaxWidth / 2 - margin,
            y: screenFrame.maxY - totalHeight - margin,
            width: taskDockMaxWidth + margin * 2,
            height: totalHeight + margin + 24
        )
    }

    /// Tight visual interactive bounds of the floating Mini Task Dock card beneath the notch.
    func taskDockInteractiveRect(windowCount: Int) -> NSRect {
        let cols = max(1, min(windowCount, 5))
        let contentWidth = CGFloat(cols) * 110 + CGFloat(max(0, cols - 1)) * 8 + 24
        let width = windowCount > 0 ? min(max(contentWidth, 310), taskDockMaxWidth) : 310
        let dockTop = max(notchHeight, 34) + taskDockTopGap
        let dockHeight = windowCount > 5 ? taskDockTwoRowHeight : taskDockSingleRowHeight
        return NSRect(
            x: round(screenFrame.midX - width / 2),
            y: screenFrame.maxY - dockTop - dockHeight + 1,
            width: width,
            height: dockHeight
        )
    }

    /// Hit zone while fully expanded (includes small hysteresis margin for hover-collapse)
    var expandedHitRect: NSRect {
        let margin: CGFloat = 12
        return NSRect(
            x: screenFrame.midX - expandedWidth / 2 - margin,
            y: screenFrame.maxY - expandedHeight - margin,
            width: expandedWidth + margin * 2,
            height: expandedHeight + margin + 24
        )
    }

    /// Tight visual interactive bounds of the expanded Dynamic Island card (excludes transparent shadow padding).
    var expandedInteractiveRect: NSRect {
        NSRect(
            x: round(screenFrame.midX - expandedWidth / 2),
            y: screenFrame.maxY - expandedHeight + 1,
            width: expandedWidth,
            height: expandedHeight + 24
        )
    }

    static func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    static func resolve(
        for preferredScreen: NSScreen? = nil,
        mode: DisplayPlacementMode = .builtInNotchPreferred,
        mouseLocation: NSPoint = NSEvent.mouseLocation
    ) -> NotchGeometry {
        let screen: NSScreen?
        if let preferredScreen {
            screen = preferredScreen
        } else if mode == .followMouseScreen, let mouseScreen = screenContaining(point: mouseLocation) {
            screen = mouseScreen
        } else {
            screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main
                ?? NSScreen.screens.first
        }

        guard let screen else {
            return NotchGeometry(
                screenFrame: NSRect(x: 0, y: 0, width: 1512, height: 982),
                notchWidth: 184,
                notchHeight: 34,
                hasPhysicalNotch: false
            )
        }

        let safeTop = screen.safeAreaInsets.top
        let hasNotch = safeTop > 0

        var notchWidth: CGFloat = 184
        var notchHeight: CGFloat = hasNotch ? safeTop : 34

        if hasNotch,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            let computedWidth = screen.frame.width - leftArea.width - rightArea.width
            if computedWidth > 80 && computedWidth < 360 {
                notchWidth = computedWidth
            }
            notchHeight = max(safeTop, min(leftArea.height, 40))
        }

        return NotchGeometry(
            screenFrame: screen.frame,
            notchWidth: round(notchWidth),
            notchHeight: round(notchHeight),
            hasPhysicalNotch: hasNotch
        )
    }
}
