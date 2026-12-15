import SwiftUI

/// Authentic MacBook Dynamic Island shape: concave top shoulders flowing out of the top bezel,
/// and smooth convex bottom corners.
struct DynamicNotchShape: Shape {
    var topShoulderRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topShoulderRadius, bottomCornerRadius) }
        set {
            topShoulderRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = min(topShoulderRadius, rect.width / 4, rect.height / 3)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) / 2, rect.height / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Open-top border path matching `DynamicNotchShape` without drawing a top horizontal line at y = 0,
/// preventing a bright hairline seam along the MacBook's top bezel.
struct DynamicNotchBorderShape: Shape {
    var topShoulderRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topShoulderRadius, bottomCornerRadius) }
        set {
            topShoulderRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = min(topShoulderRadius, rect.width / 4, rect.height / 3)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) / 2, rect.height / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        return path
    }
}

struct NotchIslandView: View {
    @ObservedObject var state: IslandState
    let services: IslandServices

    let onSelectTab: (IslandTab) -> Void
    let onTogglePin: () -> Void
    let onTextEditingActivated: () -> Void
    let onTextEditingEnded: () -> Void
    let onShelfDragOutStateChanged: (Bool) -> Void
    let onToastTap: () -> Void
    let onToastDismiss: () -> Void
    let onDownloadOpenFile: () -> Void
    let onDownloadRevealFile: () -> Void
    let onDownloadOpenShelf: () -> Void
    let onDownloadDismiss: () -> Void
    let onSendToShelf: ([URL]) -> Void
    let onAskAgyFromClipboard: (String) -> Void
    let onQuickAppLaunched: () -> Void
    let onBeforeQuickAppPicker: () -> Void
    let onAfterQuickAppPicker: () -> Void
    let onActivateTaskWindow: (DesktopWindowItem) -> Void
    let onExpandFromTaskDock: () -> Void

    private var geo: NotchGeometry { state.geometry }

    private var isAgyLiveActive: Bool {
        services.agyMonitor.isActivelyWorking || services.agyChat.isStreaming || state.isPreviewingAgyLive
    }

    private var isNeedsApproval: Bool {
        services.agyMonitor.overallState == .needsApproval
    }

    private var isUsingHaloStyle: Bool {
        isAgyLiveActive && state.liveAnimationStyle == .notchHalo
    }

    private var currentLiveActivityWidth: CGFloat {
        if isUsingHaloStyle {
            return geo.liveActivityHaloWidth
        }
        return isAgyLiveActive ? geo.liveActivityWidth : geo.liveActivityTimerWidth
    }

    private var currentLiveActivityHeight: CGFloat {
        isUsingHaloStyle ? geo.liveActivityHaloHeight : geo.liveActivityHeight
    }

    /// Defensive display mode: never render an empty systemHUD or toast shell if its payload is already cleared.
    private var effectiveMode: IslandMode {
        switch state.mode {
        case .systemHUD:
            return state.activeSystemHUD != nil ? .systemHUD : .collapsed
        case .toast:
            return (state.activeAlert != nil || state.activeDownload != nil) ? .toast : .collapsed
        default:
            return state.mode
        }
    }

    private var currentWidth: CGFloat {
        switch effectiveMode {
        case .collapsed, .taskDock: return geo.notchWidth
        case .liveActivity: return currentLiveActivityWidth
        case .systemHUD: return geo.systemHUDWidth
        case .toast: return geo.toastWidth
        case .expanded: return geo.expandedWidth
        }
    }

    private var currentHeight: CGFloat {
        switch effectiveMode {
        case .collapsed, .taskDock: return geo.notchHeight
        case .liveActivity: return currentLiveActivityHeight
        case .systemHUD: return geo.systemHUDHeight
        case .toast: return geo.toastHeight
        case .expanded: return geo.expandedHeight
        }
    }

    private var currentShape: DynamicNotchShape {
        switch effectiveMode {
        case .collapsed, .taskDock: return DynamicNotchShape(topShoulderRadius: 4, bottomCornerRadius: 8)
        case .liveActivity:
            return isUsingHaloStyle
                ? DynamicNotchShape(topShoulderRadius: 7, bottomCornerRadius: 13)
                : DynamicNotchShape(topShoulderRadius: 8, bottomCornerRadius: 11)
        case .systemHUD: return DynamicNotchShape(topShoulderRadius: 12, bottomCornerRadius: 21)
        case .toast: return DynamicNotchShape(topShoulderRadius: 12, bottomCornerRadius: 22)
        case .expanded: return DynamicNotchShape(topShoulderRadius: 14, bottomCornerRadius: 24)
        }
    }

    private var currentBorderShape: DynamicNotchBorderShape {
        switch effectiveMode {
        case .collapsed, .taskDock: return DynamicNotchBorderShape(topShoulderRadius: 4, bottomCornerRadius: 8)
        case .liveActivity:
            return isUsingHaloStyle
                ? DynamicNotchBorderShape(topShoulderRadius: 7, bottomCornerRadius: 13)
                : DynamicNotchBorderShape(topShoulderRadius: 8, bottomCornerRadius: 11)
        case .systemHUD: return DynamicNotchBorderShape(topShoulderRadius: 12, bottomCornerRadius: 21)
        case .toast: return DynamicNotchBorderShape(topShoulderRadius: 12, bottomCornerRadius: 22)
        case .expanded: return DynamicNotchBorderShape(topShoulderRadius: 14, bottomCornerRadius: 24)
        }
    }

    private var shellBorderColor: Color {
        if effectiveMode == .toast {
            if state.activeDownload != nil {
                return IslandTheme.blue.opacity(0.48)
            }
            if let alert = state.activeAlert {
                return IslandTheme.color(for: alert.kind).opacity(0.48)
            }
        }
        if effectiveMode == .systemHUD, let hud = state.activeSystemHUD {
            return systemHUDAccentColor(hud.kind).opacity(0.32)
        }
        if effectiveMode == .liveActivity {
            return isNeedsApproval ? IslandTheme.amber.opacity(0.55) : Color.white.opacity(0.08)
        }
        return Color.white.opacity(effectiveMode == .collapsed ? 0.0 : 0.14)
    }

    private var shellGlowColor: Color {
        if effectiveMode == .toast {
            if state.activeDownload != nil {
                return IslandTheme.blue.opacity(0.28)
            }
            if let alert = state.activeAlert {
                return IslandTheme.color(for: alert.kind).opacity(0.30)
            }
        }
        if effectiveMode == .systemHUD, let hud = state.activeSystemHUD {
            return systemHUDAccentColor(hud.kind).opacity(0.20)
        }
        if effectiveMode == .liveActivity {
            return isNeedsApproval ? IslandTheme.amber.opacity(0.32) : Color.clear
        }
        return Color.clear
    }

    private var shellShadowRadius: CGFloat {
        switch effectiveMode {
        case .collapsed, .expanded, .taskDock:
            return 0
        case .liveActivity:
            return isNeedsApproval ? 10 : 0
        case .toast, .systemHUD:
            return 10
        }
    }

    private var shellShadowYOffset: CGFloat {
        switch effectiveMode {
        case .collapsed, .expanded, .taskDock:
            return 0
        case .liveActivity:
            return isNeedsApproval ? 2 : 0
        case .toast, .systemHUD:
            return 4
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .allowsHitTesting(false)

            currentShape
                .fill(Color.black)
                .frame(width: currentWidth, height: currentHeight)
                .overlay(alignment: .top) {
                    if state.isShellVisible {
                        if state.mode == .liveActivity {
                            if !isUsingHaloStyle {
                                GoogleNotchLiveActivityView(
                                    agyMonitor: services.agyMonitor,
                                    agyChat: services.agyChat,
                                    focusTimer: services.focusTimer,
                                    notchWidth: geo.notchWidth,
                                    notchHeight: geo.notchHeight,
                                    isPreviewing: state.isPreviewingAgyLive,
                                    previewStartedAt: state.previewLiveStartedAt
                                )
                                .frame(width: currentLiveActivityWidth, height: geo.liveActivityHeight, alignment: .top)
                            }
                        } else if state.mode != .expanded, let hud = state.activeSystemHUD {
                            SystemEventHUDView(
                                event: hud,
                                notchWidth: geo.notchWidth,
                                notchHeight: geo.notchHeight
                            )
                            .frame(width: geo.systemHUDWidth, height: geo.systemHUDHeight, alignment: .top)
                            .scaleEffect(
                                x: state.mode == .systemHUD ? 1.0 : max(geo.notchWidth / geo.systemHUDWidth, 0.48),
                                y: state.mode == .systemHUD ? 1.0 : max(geo.notchHeight / geo.systemHUDHeight, 0.36),
                                anchor: .top
                            )
                            .opacity(state.mode == .systemHUD ? 1.0 : 0.0)
                        } else if state.mode != .expanded, let download = state.activeDownload {
                            DownloadToastBannerView(
                                download: download,
                                notchWidth: geo.notchWidth,
                                notchHeight: geo.notchHeight,
                                onDragStarted: { onShelfDragOutStateChanged(true) },
                                onDragEnded: { onShelfDragOutStateChanged(false) },
                                onOpenFile: onDownloadOpenFile,
                                onRevealFile: onDownloadRevealFile,
                                onOpenShelf: onDownloadOpenShelf,
                                onDismiss: onDownloadDismiss
                            )
                            .frame(width: geo.toastWidth, height: geo.toastHeight, alignment: .top)
                            .scaleEffect(
                                x: state.mode == .toast ? 1.0 : max(geo.notchWidth / geo.toastWidth, 0.48),
                                y: state.mode == .toast ? 1.0 : max(geo.notchHeight / geo.toastHeight, 0.34),
                                anchor: .top
                            )
                            .opacity(state.mode == .toast ? 1.0 : 0.0)
                        } else if state.mode != .expanded, let alert = state.activeAlert {
                            AlertToastBannerView(
                                alert: alert,
                                notchWidth: geo.notchWidth,
                                notchHeight: geo.notchHeight,
                                onTap: onToastTap,
                                onDismiss: onToastDismiss
                            )
                            .frame(width: geo.toastWidth, height: geo.toastHeight, alignment: .top)
                            .scaleEffect(
                                x: state.mode == .toast ? 1.0 : max(geo.notchWidth / geo.toastWidth, 0.48),
                                y: state.mode == .toast ? 1.0 : max(geo.notchHeight / geo.toastHeight, 0.34),
                                anchor: .top
                            )
                            .opacity(state.mode == .toast ? 1.0 : 0.0)
                        } else {
                            expandedContent
                                .frame(width: geo.expandedWidth, height: geo.expandedHeight, alignment: .top)
                                .scaleEffect(
                                    x: state.mode == .expanded ? 1.0 : max(geo.notchWidth / geo.expandedWidth, 0.42),
                                    y: state.mode == .expanded ? 1.0 : max(geo.notchHeight / geo.expandedHeight, 0.10),
                                    anchor: .top
                                )
                                .opacity(state.mode == .expanded ? 1.0 : 0.0)
                        }
                    }
                }
                .clipShape(currentShape)
                .overlay {
                    if state.isShellVisible && effectiveMode == .liveActivity && isUsingHaloStyle {
                        NotchHaloProgressOverlay(
                            agyMonitor: services.agyMonitor,
                            agyChat: services.agyChat,
                            topShoulderRadius: 7,
                            bottomCornerRadius: 13,
                            isPreviewing: state.isPreviewingAgyLive,
                            previewStartedAt: state.previewLiveStartedAt
                        )
                    } else {
                        currentBorderShape
                            .stroke(shellBorderColor, lineWidth: (effectiveMode == .toast || (effectiveMode == .liveActivity && isNeedsApproval)) ? 1.0 : 0.75)
                    }
                }
                .shadow(
                    color: shellGlowColor,
                    radius: shellShadowRadius,
                    x: 0,
                    y: shellShadowYOffset
                )
                .opacity(state.isShellVisible && effectiveMode != .taskDock ? 1.0 : 0.0)
                .allowsHitTesting(effectiveMode == .expanded || effectiveMode == .toast)

            // Floating Mini Task Window Dock positioned directly beneath the notch without expanding the island
            if state.isShellVisible {
                MiniTaskDockView(
                    manager: services.windowTasks,
                    updater: services.updater,
                    isPresented: state.mode == .taskDock,
                    maxWidth: geo.taskDockMaxWidth,
                    onActivateWindow: onActivateTaskWindow,
                    onExpandFullIsland: onExpandFromTaskDock
                )
                .padding(.top, max(geo.notchHeight, 34) + geo.taskDockTopGap)
                .scaleEffect(
                    x: state.mode == .taskDock ? 1.0 : 0.86,
                    y: state.mode == .taskDock ? 1.0 : 0.78,
                    anchor: .top
                )
                .offset(y: state.mode == .taskDock ? 0 : -24)
                .opacity(state.mode == .taskDock ? 1.0 : 0.0)
                .allowsHitTesting(state.mode == .taskDock)
            }
        }
        .frame(width: geo.panelWidth, height: geo.panelHeight, alignment: .top)
    }

    private var expandedContent: some View {
        VStack(spacing: 0) {
            TopEarHeaderView(
                agyMonitor: services.agyMonitor,
                agyQuota: services.agyQuota,
                focusTimer: services.focusTimer,
                updater: services.updater,
                selectionMonitor: services.selectionMonitor,
                notchWidth: geo.notchWidth,
                notchHeight: geo.notchHeight,
                isPinned: state.isPinned,
                onSelectQuota: {
                    services.agyQuota.pendingOpenQuotaTab = true
                    onSelectTab(.agy)
                },
                onSelectTimer: { onSelectTab(.overview) },
                onTogglePin: onTogglePin
            )

            TabSwitcherBar(
                activeTab: state.activeTab,
                fileShelf: services.fileShelf,
                agyMonitor: services.agyMonitor,
                onSelect: onSelectTab
            )
            .padding(.top, 5)
            .padding(.bottom, 8)

            // Inline self-update progress / error bar
            UpdateStatusInlineBanner(updater: services.updater)

            // Inline download or alert banner when an event arrives while already expanded
            if let download = state.activeDownload {
                InlineDownloadStrip(
                    download: download,
                    onDragStarted: { onShelfDragOutStateChanged(true) },
                    onDragEnded: { onShelfDragOutStateChanged(false) },
                    onOpenFile: onDownloadOpenFile,
                    onOpenShelf: onDownloadOpenShelf,
                    onDismiss: onDownloadDismiss
                )
                .padding(.bottom, 7)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if let alert = state.activeAlert {
                InlineAlertStrip(
                    alert: alert,
                    onTap: onToastTap,
                    onDismiss: onToastDismiss
                )
                .padding(.bottom, 7)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if state.activeTab != .agy {
                // WYSIWYG live task strip so users know AGY status even while using Overview/Clipboard/Shelf/Notes
                GlobalLiveTaskStrip(
                    agyMonitor: services.agyMonitor,
                    onOpenAgy: { onSelectTab(.agy) },
                    onFocusAntigravity: { services.agyMonitor.focusSession(services.agyMonitor.primarySession) }
                )
            }

            // Main tab viewport
            Group {
                switch state.activeTab {
                case .shortcuts:
                    QuickAppsView(
                        store: services.quickApps,
                        onAppLaunched: onQuickAppLaunched,
                        onBeforeModal: onBeforeQuickAppPicker,
                        onAfterModal: onAfterQuickAppPicker
                    )
                case .overview:
                    SystemOverviewTabView(
                        metrics: services.metrics,
                        portMonitor: services.portMonitor,
                        focusTimer: services.focusTimer
                    )
                case .agy:
                    AntigravityHubView(
                        monitor: services.agyMonitor,
                        chat: services.agyChat,
                        quota: services.agyQuota,
                        env: services.agyEnv,
                        onEditingActivated: onTextEditingActivated,
                        onEditingEnded: onTextEditingEnded
                    )
                case .clipboard:
                    ClipboardTabView(
                        clipboard: services.clipboard,
                        onEditingActivated: onTextEditingActivated,
                        onEditingEnded: onTextEditingEnded,
                        onSendToShelf: onSendToShelf,
                        onAskAgy: onAskAgyFromClipboard
                    )
                case .shelf:
                    FileShelfView(
                        store: services.fileShelf,
                        downloadsMonitor: services.downloadsMonitor,
                        isExternalDragTargeted: state.isExternalFileDragTargeted,
                        onDragOutStateChanged: onShelfDragOutStateChanged
                    )
                case .notes:
                    QuickNotesView(
                        store: services.notes,
                        onEditingActivated: onTextEditingActivated,
                        onEditingEnded: onTextEditingEnded
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
    }

    private func systemHUDAccentColor(_ kind: SystemHUDKind) -> Color {
        switch kind {
        case .powerConnected: return IslandTheme.green
        case .powerDisconnected: return IslandTheme.blue
        case .lowBattery: return IslandTheme.red
        case .audioDeviceChanged(_, let isBT, _, _): return isBT ? IslandTheme.blue : Color.white.opacity(0.6)
        case .volume(_, let isMuted): return isMuted ? IslandTheme.red : Color.white.opacity(0.7)
        }
    }
}

// MARK: - 6-Tab Segmented Switcher with Fluid matchedGeometryEffect Highlight
private struct TabSwitcherBar: View {
    let activeTab: IslandTab
    @ObservedObject var fileShelf: FileShelfStore
    @ObservedObject var agyMonitor: AntigravityMonitor
    let onSelect: (IslandTab) -> Void

    @Namespace private var tabNamespace

    private var agyDotColor: Color? {
        switch agyMonitor.overallState {
        case .needsApproval: return IslandTheme.amber
        case .running: return IslandTheme.blue
        case .error: return IslandTheme.red
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(IslandTab.allCases.enumerated()), id: \.element.id) { index, tab in
                let isSelected = tab == activeTab
                Button(action: {
                    withAnimation(IslandMotion.tabSwitch) {
                        onSelect(tab)
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))

                        if tab == .shelf && !fileShelf.items.isEmpty {
                            Text("\(fileShelf.items.count)")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.88))
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 0.5)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? IslandTheme.blue : Color.white.opacity(0.18))
                                )
                        } else if tab == .agy, let dot = agyDotColor {
                            Circle()
                                .fill(dot)
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: dot.opacity(0.9), radius: 2.5)
                        }
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.19), Color.white.opacity(0.10)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(IslandTheme.specularStroke(topOpacity: 0.18, bottomOpacity: 0.04), lineWidth: 0.6)
                                )
                                .matchedGeometryEffect(id: "activeIslandTab", in: tabNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(tab.rawValue)（⌘\(index + 1)）")
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
        )
    }
}

// MARK: - Top Ear Header
private struct TopEarHeaderView: View {
    @ObservedObject var agyMonitor: AntigravityMonitor
    @ObservedObject var agyQuota: AntigravityQuotaService
    @ObservedObject var focusTimer: FocusTimerManager
    @ObservedObject var updater: AppUpdaterService
    @ObservedObject var selectionMonitor: TextSelectionMonitor
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let isPinned: Bool
    let onSelectQuota: () -> Void
    let onSelectTimer: () -> Void
    let onTogglePin: () -> Void

    private var primaryFiveHourBucket: AgyQuotaBucket? {
        if let gemini = agyQuota.groups.first(where: { $0.isGeminiGroup }),
           let fh = gemini.fiveHourBucket {
            return fh
        }
        return agyQuota.groups.compactMap(\.fiveHourBucket).first
    }

    private var primaryWeeklyBucket: AgyQuotaBucket? {
        if let gemini = agyQuota.groups.first(where: { $0.isGeminiGroup }),
           let wk = gemini.weeklyBucket {
            return wk
        }
        return agyQuota.groups.compactMap(\.weeklyBucket).first
    }

    private func formatFiveHourReset(_ bucket: AgyQuotaBucket?, now: Date) -> String {
        guard let bucket else { return "--" }
        guard let reset = bucket.resetDate, bucket.hasValidResetDate else {
            return bucket.remainingPercent >= 100 ? "满额" : "--"
        }
        let delta = Int(reset.timeIntervalSince(now))
        if delta <= 0 { return "即将刷新" }
        let hours = delta / 3_600
        let mins = (delta % 3_600) / 60
        if hours > 0 {
            return mins > 0 ? "\(hours)h\(mins)m" : "\(hours)h"
        }
        return "\(max(1, mins))m"
    }

    private func formatWeeklyReset(_ bucket: AgyQuotaBucket?, now: Date) -> String {
        guard let bucket else { return "--" }
        guard let reset = bucket.resetDate, bucket.hasValidResetDate else {
            return bucket.remainingPercent >= 100 ? "满额" : "--"
        }
        let delta = Int(reset.timeIntervalSince(now))
        if delta <= 0 { return "即将刷新" }
        let days = delta / 86_400
        let hours = (delta % 86_400) / 3_600
        let mins = (delta % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)天\(hours)h" : "\(days)天"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)h\(mins)m" : "\(hours)h"
        }
        return "\(max(1, mins))m"
    }

    private func bucketColor(_ bucket: AgyQuotaBucket?) -> Color {
        guard let bucket else { return .white.opacity(0.45) }
        if bucket.remainingPercent <= 15 { return IslandTheme.red }
        if bucket.remainingPercent <= 35 { return IslandTheme.amber }
        return IslandTheme.blue
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let now = context.date
                    let fh = primaryFiveHourBucket
                    let wk = primaryWeeklyBucket
                    let fhText = formatFiveHourReset(fh, now: now)
                    let wkText = formatWeeklyReset(wk, now: now)
                    let tooltip = [
                        agyQuota.accountEmail.map { "当前 CLI 账号：\($0)" },
                        fh.map { bucket in
                            let exact = bucket.exactResetClockText(relativeTo: now).map { "刷新于 \($0)" } ?? bucket.resetCountdownText(relativeTo: now)
                            return "5h 额度剩余 \(bucket.remainingPercent)% · \(exact)"
                        },
                        wk.map { bucket in
                            let exact = bucket.exactResetClockText(relativeTo: now).map { "刷新于 \($0)" } ?? bucket.resetCountdownText(relativeTo: now)
                            return "周额度剩余 \(bucket.remainingPercent)% · \(exact)"
                        }
                    ].compactMap { $0 }.joined(separator: "\n")

                    Button(action: onSelectQuota) {
                        HStack(spacing: 5) {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(bucketColor(fh))
                                    .frame(width: 4.5, height: 4.5)
                                Text("5h")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.62))
                                Text(fhText)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.90))
                                    .lineLimit(1)
                            }

                            Rectangle()
                                .fill(Color.white.opacity(0.14))
                                .frame(width: 0.7, height: 10)

                            HStack(spacing: 3) {
                                Circle()
                                    .fill(bucketColor(wk))
                                    .frame(width: 4.5, height: 4.5)
                                Text("周")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.62))
                                Text(wkText)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.90))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.065))
                                .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.5))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(tooltip.isEmpty ? "点击查看模型额度与刷新时间" : tooltip)
                }

                if focusTimer.isActive {
                    Button(action: onSelectTimer) {
                        HStack(spacing: 3) {
                            Image(systemName: focusTimer.isPaused ? "pause.fill" : "timer")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(focusTimer.isPaused ? IslandTheme.amber : IslandTheme.blue)
                            Text(focusTimer.formattedRemaining)
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.90))
                                .contentTransition(.numericText())
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(IslandTheme.blue.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("查看或控制专注倒计时")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()
                .frame(width: notchWidth)

            HStack(spacing: 5) {
                if let ready = updater.readyRelease {
                    Button(action: { updater.applyStagedUpdateAndRestart() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("重启 v\(ready.version)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(IslandTheme.greenBright)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("新版本 v\(ready.version) 已在后台下载校验完成，点击立即重启更新")
                } else if let release = updater.availableRelease {
                    Button(action: { updater.downloadAndStage(release, silent: false) }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("v\(release.version)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(IslandTheme.greenBright)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(IslandTheme.green.opacity(0.18))
                                .overlay(Capsule().stroke(IslandTheme.greenBright.opacity(0.45), lineWidth: 0.6))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("发现新版本 v\(release.version)，点击下载准备更新（下载后手动点击重启）")
                }

                Button(action: { selectionMonitor.toggleWithPrivacyConsent() }) {
                    let needsReauth = selectionMonitor.needsReauthorization && !selectionMonitor.isEnabled
                    let dotColor: Color = selectionMonitor.isEnabled
                        ? IslandTheme.blue
                        : (needsReauth ? IslandTheme.amber : Color.white.opacity(0.34))
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 5, height: 5)
                            .shadow(color: (selectionMonitor.isEnabled || needsReauth) ? dotColor.opacity(0.85) : .clear, radius: 2.5)
                        Text(needsReauth ? "划词!" : "划词")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(
                                selectionMonitor.isEnabled
                                    ? .white.opacity(0.94)
                                    : (needsReauth ? IslandTheme.amber : .white.opacity(0.66))
                            )
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(
                                selectionMonitor.isEnabled
                                    ? IslandTheme.blue.opacity(0.22)
                                    : (needsReauth ? IslandTheme.amber.opacity(0.16) : Color.white.opacity(0.06))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        selectionMonitor.isEnabled
                                            ? IslandTheme.blue.opacity(0.45)
                                            : (needsReauth ? IslandTheme.amber.opacity(0.45) : Color.clear),
                                        lineWidth: 0.6
                                    )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(
                    selectionMonitor.isEnabled
                        ? "划词助手已开启（点击关闭）"
                        : (selectionMonitor.needsReauthorization
                            ? "辅助功能权限需重新勾选，点击一键恢复（升级稳定签名后后续更新免重复授权）"
                            : "点击开启划词助手（复制 / 翻译 / 问 Gemini / 存便签）")
                )

                Button(action: { agyMonitor.soundEnabled.toggle() }) {
                    Image(systemName: agyMonitor.soundEnabled ? "bell.fill" : "bell.slash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(agyMonitor.soundEnabled ? Color.white.opacity(0.80) : Color.white.opacity(0.42))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(agyMonitor.soundEnabled ? "已开启提示音（点击静音）" : "已静音（点击开启提示音）")

                Button(action: onTogglePin) {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isPinned ? Color.white : Color.white.opacity(0.62))
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isPinned ? Color.white.opacity(0.20) : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help(isPinned ? "取消固定（Esc 可随时收起）" : "固定展开")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: max(notchHeight, 34))
    }
}
