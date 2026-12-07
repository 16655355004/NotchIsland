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
    let metrics: SystemMetricsMonitor
    let clipboard: ClipboardMonitor
    let fileShelf: FileShelfStore
    let notes: NotesStore
    let agyMonitor: AntigravityMonitor
    let agyChat: AntigravityChatService
    let agyQuota: AntigravityQuotaService
    let agyEnv: AgyEnvironmentManager
    let updater: AppUpdaterService
    let portMonitor: PortMonitor
    let focusTimer: FocusTimerManager

    let onSelectTab: (IslandTab) -> Void
    let onTogglePin: () -> Void
    let onQuit: () -> Void
    let onTextEditingActivated: () -> Void
    let onTextEditingEnded: () -> Void
    let onShelfDragOutStateChanged: (Bool) -> Void
    let onToastTap: () -> Void
    let onToastDismiss: () -> Void
    let onSendToShelf: ([URL]) -> Void
    let onAskAgyFromClipboard: (String) -> Void

    private var geo: NotchGeometry { state.geometry }

    private var isAgyLiveActive: Bool {
        agyMonitor.isActivelyWorking || agyChat.isStreaming || state.isPreviewingAgyLive
    }

    private var currentLiveActivityWidth: CGFloat {
        isAgyLiveActive ? geo.liveActivityWidth : geo.liveActivityTimerWidth
    }

    private var currentWidth: CGFloat {
        switch state.mode {
        case .collapsed: return geo.notchWidth
        case .liveActivity: return currentLiveActivityWidth
        case .systemHUD: return geo.systemHUDWidth
        case .toast: return geo.toastWidth
        case .expanded: return geo.expandedWidth
        }
    }

    private var currentHeight: CGFloat {
        switch state.mode {
        case .collapsed: return geo.notchHeight
        case .liveActivity: return geo.liveActivityHeight
        case .systemHUD: return geo.systemHUDHeight
        case .toast: return geo.toastHeight
        case .expanded: return geo.expandedHeight
        }
    }

    private var currentShape: DynamicNotchShape {
        switch state.mode {
        case .collapsed:
            return DynamicNotchShape(topShoulderRadius: 4, bottomCornerRadius: 8)
        case .liveActivity:
            return DynamicNotchShape(topShoulderRadius: 8, bottomCornerRadius: 11)
        case .systemHUD:
            return DynamicNotchShape(topShoulderRadius: 12, bottomCornerRadius: 21)
        case .toast:
            return DynamicNotchShape(topShoulderRadius: 12, bottomCornerRadius: 22)
        case .expanded:
            return DynamicNotchShape(topShoulderRadius: 14, bottomCornerRadius: 24)
        }
    }

    private var currentBorderShape: DynamicNotchBorderShape {
        switch state.mode {
        case .collapsed:
            return DynamicNotchBorderShape(topShoulderRadius: 4, bottomCornerRadius: 8)
        case .liveActivity:
            return DynamicNotchBorderShape(topShoulderRadius: 8, bottomCornerRadius: 11)
        case .systemHUD:
            return DynamicNotchBorderShape(topShoulderRadius: 12, bottomCornerRadius: 21)
        case .toast:
            return DynamicNotchBorderShape(topShoulderRadius: 12, bottomCornerRadius: 22)
        case .expanded:
            return DynamicNotchBorderShape(topShoulderRadius: 14, bottomCornerRadius: 24)
        }
    }

    private var shellBorderColor: Color {
        if state.mode == .toast, let alert = state.activeAlert {
            return alertAccentColor(alert.kind).opacity(0.45)
        }
        if state.mode == .systemHUD, let hud = state.activeSystemHUD {
            return systemHUDAccentColor(hud.kind).opacity(0.32)
        }
        if state.mode == .liveActivity {
            return Color.white.opacity(0.08)
        }
        return Color.white.opacity(state.mode == .collapsed ? 0.0 : 0.13)
    }

    private var shellGlowColor: Color {
        if state.mode == .toast, let alert = state.activeAlert {
            return alertAccentColor(alert.kind).opacity(0.32)
        }
        if state.mode == .systemHUD, let hud = state.activeSystemHUD {
            return systemHUDAccentColor(hud.kind).opacity(0.22)
        }
        if state.mode == .liveActivity {
            return Color.black.opacity(0.35)
        }
        return Color.black.opacity(state.mode == .collapsed ? 0.0 : 0.58)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            // Keep `currentShape` directly framed by animated `(currentWidth, currentHeight)` and host
            // contents in `.overlay` + `.clipShape` so expand & retract animate as one solid unit.
            currentShape
                .fill(
                    LinearGradient(
                        colors: [Color.black, Color.black, Color(red: 0.04, green: 0.045, blue: 0.065)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: currentWidth, height: currentHeight)
                .overlay(alignment: .top) {
                    if state.isShellVisible {
                        if state.mode == .liveActivity {
                            GoogleNotchLiveActivityView(
                                agyMonitor: agyMonitor,
                                agyChat: agyChat,
                                focusTimer: focusTimer,
                                notchWidth: geo.notchWidth,
                                notchHeight: geo.notchHeight,
                                isPreviewing: state.isPreviewingAgyLive,
                                previewStartedAt: state.previewLiveStartedAt
                            )
                            .frame(width: currentLiveActivityWidth, height: geo.liveActivityHeight, alignment: .top)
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
                .overlay(
                    currentBorderShape
                        .stroke(shellBorderColor, lineWidth: state.mode == .toast ? 1.0 : 0.75)
                )
                .shadow(
                    color: shellGlowColor,
                    radius: state.mode == .collapsed ? 0 : (state.mode == .liveActivity ? 8 : 18),
                    x: 0,
                    y: state.mode == .collapsed ? 0 : (state.mode == .liveActivity ? 3 : 10)
                )
                .opacity(state.isShellVisible ? 1.0 : 0.0)
                .allowsHitTesting(state.mode == .expanded || state.mode == .toast)
        }
        .frame(width: geo.panelWidth, height: geo.panelHeight, alignment: .top)
    }

    private var expandedContent: some View {
        VStack(spacing: 0) {
            TopEarHeaderView(
                metrics: metrics,
                agyMonitor: agyMonitor,
                focusTimer: focusTimer,
                updater: updater,
                notchWidth: geo.notchWidth,
                notchHeight: geo.notchHeight,
                isPinned: state.isPinned,
                onSelectAgy: { onSelectTab(.agy) },
                onSelectTimer: { onSelectTab(.overview) },
                onTogglePin: onTogglePin,
                onQuit: onQuit
            )

            TabSwitcherBar(
                activeTab: state.activeTab,
                fileShelf: fileShelf,
                agyMonitor: agyMonitor,
                onSelect: onSelectTab
            )
            .padding(.top, 5)
            .padding(.bottom, 8)

            // Compact inline update progress / error banner when actively updating
            UpdateStatusInlineBanner(updater: updater)

            // Inline alert banner when an alert arrives while already expanded
            if let alert = state.activeAlert {
                InlineAlertStrip(
                    alert: alert,
                    onTap: onToastTap,
                    onDismiss: onToastDismiss
                )
                .padding(.bottom, 7)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Main tab viewport
            Group {
                switch state.activeTab {
                case .overview:
                    HStack(alignment: .top, spacing: 10) {
                        MemoryAndSwapCardView(metrics: metrics)
                            .frame(width: 222)
                            .frame(maxHeight: .infinity)
                        OverviewBottomSectionView(metrics: metrics, portMonitor: portMonitor, focusTimer: focusTimer)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .agy:
                    AntigravityHubView(
                        monitor: agyMonitor,
                        chat: agyChat,
                        quota: agyQuota,
                        env: agyEnv,
                        onEditingActivated: onTextEditingActivated,
                        onEditingEnded: onTextEditingEnded
                    )
                case .clipboard:
                    ClipboardTabView(
                        clipboard: clipboard,
                        onEditingActivated: onTextEditingActivated,
                        onEditingEnded: onTextEditingEnded,
                        onSendToShelf: onSendToShelf,
                        onAskAgy: onAskAgyFromClipboard
                    )
                case .shelf:
                    FileShelfView(
                        store: fileShelf,
                        isExternalDragTargeted: state.isExternalFileDragTargeted,
                        onDragOutStateChanged: onShelfDragOutStateChanged
                    )
                case .notes:
                    QuickNotesView(
                        store: notes,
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

    private func alertAccentColor(_ kind: AgyAlertKind) -> Color {
        switch kind {
        case .success: return Color(red: 0.22, green: 0.88, blue: 0.58)
        case .approval: return Color(red: 1.0, green: 0.74, blue: 0.22)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        }
    }

    private func systemHUDAccentColor(_ kind: SystemHUDKind) -> Color {
        switch kind {
        case .powerConnected: return Color(red: 0.22, green: 0.88, blue: 0.56)
        case .powerDisconnected: return Color(red: 0.45, green: 0.78, blue: 1.0)
        case .lowBattery: return Color(red: 1.0, green: 0.36, blue: 0.38)
        case .audioDeviceChanged(_, let isBT, _, _): return isBT ? Color(red: 0.32, green: 0.76, blue: 1.0) : Color.white.opacity(0.6)
        case .volume(_, let isMuted): return isMuted ? Color(red: 1.0, green: 0.38, blue: 0.40) : Color.white.opacity(0.7)
        }
    }
}

// MARK: - Dynamic Island Compact Alert Toast (pops out of physical notch on completion / approval / failure)
private struct AlertToastBannerView: View {
    let alert: AgyAlertEvent
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let onTap: () -> Void
    let onDismiss: () -> Void

    private var accentColor: Color {
        switch alert.kind {
        case .success: return Color(red: 0.22, green: 0.88, blue: 0.58)
        case .approval: return Color(red: 1.0, green: 0.74, blue: 0.22)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        }
    }

    private var iconName: String {
        switch alert.kind {
        case .success: return "checkmark.circle.fill"
        case .approval: return "hand.raised.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var cleanTitle: String {
        let stripped = alert.title
            .replacingOccurrences(of: "Antigravity ", with: "")
            .trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty ? alert.title : stripped
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top ear spacer flanking the physical notch — inset well clear of the concave shoulders
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    GeminiSparkleLogoView(phase: 0, size: 14, animated: false)
                    Text("Antigravity")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer().frame(width: notchWidth)

                HStack(spacing: 4) {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: max(notchHeight, 34))

            // Main radiant alert content row
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.18))
                        .frame(width: 32, height: 32)
                    Image(systemName: iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .shadow(color: accentColor.opacity(0.45), radius: 4)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(cleanTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(alert.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(alert.kind == .approval ? "去处理" : "查看")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(accentColor.opacity(0.18))
                            .overlay(Capsule().stroke(accentColor.opacity(0.35), lineWidth: 0.7))
                    )
            }
            .padding(.top, 5)
            .padding(.bottom, 11)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
        .padding(.horizontal, 24)
    }
}

private struct InlineAlertStrip: View {
    let alert: AgyAlertEvent
    let onTap: () -> Void
    let onDismiss: () -> Void

    private var accentColor: Color {
        switch alert.kind {
        case .success: return Color(red: 0.22, green: 0.88, blue: 0.58)
        case .approval: return Color(red: 1.0, green: 0.74, blue: 0.22)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        }
    }

    private var iconName: String {
        switch alert.kind {
        case .success: return "checkmark.circle.fill"
        case .approval: return "hand.raised.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(alert.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accentColor.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(accentColor.opacity(0.35), lineWidth: 0.7)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onTap)
    }
}

// MARK: - 5-Tab Segmented Switcher
private struct TabSwitcherBar: View {
    let activeTab: IslandTab
    @ObservedObject var fileShelf: FileShelfStore
    @ObservedObject var agyMonitor: AntigravityMonitor
    let onSelect: (IslandTab) -> Void

    private var agyDotColor: Color? {
        switch agyMonitor.overallState {
        case .needsApproval: return Color(red: 1.0, green: 0.74, blue: 0.22)
        case .running: return Color(red: 0.42, green: 0.78, blue: 1.0)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(IslandTab.allCases) { tab in
                let isSelected = tab == activeTab
                Button(action: { onSelect(tab) }) {
                    HStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))

                        if tab == .shelf && !fileShelf.items.isEmpty {
                            Text("\(fileShelf.items.count)")
                                .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.85))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color(red: 0.42, green: 0.80, blue: 1.0) : Color.white.opacity(0.18))
                                )
                        } else if tab == .agy, let dot = agyDotColor {
                            Circle()
                                .fill(dot)
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: dot.opacity(0.9), radius: 2)
                        }
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.54))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                isSelected
                                    ? AnyShapeStyle(LinearGradient(
                                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.11)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ))
                                    : AnyShapeStyle(Color.clear)
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                )
        )
    }
}

// MARK: - Isolated Subview: Top Ear Header
private struct TopEarHeaderView: View {
    @ObservedObject var metrics: SystemMetricsMonitor
    @ObservedObject var agyMonitor: AntigravityMonitor
    @ObservedObject var focusTimer: FocusTimerManager
    @ObservedObject var updater: AppUpdaterService
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let isPinned: Bool
    let onSelectAgy: () -> Void
    let onSelectTimer: () -> Void
    let onTogglePin: () -> Void
    let onQuit: () -> Void

    private var pressureColor: Color {
        switch metrics.snapshot.pressure {
        case .normal: return Color(red: 0.22, green: 0.85, blue: 0.56)
        case .warning: return Color(red: 1.0, green: 0.72, blue: 0.20)
        case .critical: return Color(red: 1.0, green: 0.33, blue: 0.36)
        }
    }

    private var agyStatusColor: Color {
        switch agyMonitor.overallState {
        case .running: return Color(red: 0.42, green: 0.78, blue: 1.0)
        case .needsApproval, .warning: return Color(red: 1.0, green: 0.74, blue: 0.22)
        case .completed: return Color(red: 0.22, green: 0.85, blue: 0.56)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        case .canceled, .idle: return Color.white.opacity(0.32)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(pressureColor)
                        .frame(width: 6.5, height: 6.5)

                    Text("MEM \(metrics.snapshot.usagePercent)%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.88))
                }

                Button(action: onSelectAgy) {
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(agyStatusColor)
                            .frame(width: 5.5, height: 5.5)
                        Text("AGY")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("查看 Antigravity 状态与对话")

                if focusTimer.isActive {
                    Button(action: onSelectTimer) {
                        HStack(spacing: 3) {
                            Image(systemName: focusTimer.isPaused ? "pause.fill" : "timer")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(focusTimer.isPaused ? Color(red: 1.0, green: 0.76, blue: 0.25) : Color(red: 0.34, green: 0.86, blue: 1.0))
                            Text(focusTimer.formattedRemaining)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.88))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(red: 0.34, green: 0.86, blue: 1.0).opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("查看或控制专注倒计时")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()
                .frame(width: notchWidth)

            HStack(spacing: 5) {
                if let release = updater.availableRelease {
                    Button(action: { updater.downloadAndInstall(release) }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("v\(release.version)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(Color(red: 0.24, green: 0.92, blue: 0.60))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.18, green: 0.80, blue: 0.54).opacity(0.18))
                                .overlay(Capsule().stroke(Color(red: 0.26, green: 0.90, blue: 0.60).opacity(0.45), lineWidth: 0.6))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("发现新版本 v\(release.version)，点击立即下载并自动更新重启")
                }

                Button(action: { agyMonitor.soundEnabled.toggle() }) {
                    Image(systemName: agyMonitor.soundEnabled ? "bell.fill" : "bell.slash")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(agyMonitor.soundEnabled ? Color.white.opacity(0.75) : Color.white.opacity(0.35))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(agyMonitor.soundEnabled ? "已开启提示音（点击静音）" : "已静音（点击开启提示音）")

                Button(action: onTogglePin) {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isPinned ? Color.white : Color.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isPinned ? Color.white.opacity(0.20) : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help(isPinned ? "取消固定" : "固定展开")

                Button(action: onQuit) {
                    Image(systemName: "power")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("退出灵动岛")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: max(notchHeight, 34))
    }
}

private struct UpdateStatusInlineBanner: View {
    @ObservedObject var updater: AppUpdaterService

    var body: some View {
        switch updater.status {
        case .downloading(let version, let progress):
            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
                Text("正在下载 v\(version)…")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(Color(red: 0.26, green: 0.90, blue: 0.60))
                            .frame(width: max(4, proxy.size.width * progress))
                    }
                }
                .frame(height: 4.5)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color(red: 0.28, green: 0.92, blue: 0.62))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(red: 0.18, green: 0.80, blue: 0.54).opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color(red: 0.26, green: 0.88, blue: 0.60).opacity(0.32), lineWidth: 0.6))
            )
            .padding(.bottom, 7)

        case .installing(let version):
            HStack(spacing: 7) {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
                Text("正在校验 SHA-256 并安装 v\(version)，稍后自动重启…")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 0.36, green: 0.92, blue: 0.66))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(red: 0.18, green: 0.80, blue: 0.54).opacity(0.16))
            )
            .padding(.bottom, 7)

        case .failed(let msg):
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.44))
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                Spacer()
                Button(action: { updater.checkForUpdates(userInitiated: true) }) {
                    Text("重试")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.32, blue: 0.36).opacity(0.13))
            )
            .padding(.bottom, 7)

        default:
            EmptyView()
        }
    }
}

// MARK: - Isolated Subview: Widescreen Left Column Memory & Swap Card + One-Click Clean
private struct MemoryAndSwapCardView: View {
    @ObservedObject var metrics: SystemMetricsMonitor

    private var pressureColor: Color {
        switch metrics.snapshot.pressure {
        case .normal: return Color(red: 0.22, green: 0.85, blue: 0.56)
        case .warning: return Color(red: 1.0, green: 0.72, blue: 0.20)
        case .critical: return Color(red: 1.0, green: 0.33, blue: 0.36)
        }
    }

    private var swapAccentColor: Color {
        let swapGB = Double(metrics.snapshot.swapUsedBytes) / 1_073_741_824.0
        if swapGB >= 4.0 {
            return Color(red: 1.0, green: 0.42, blue: 0.36)
        } else if swapGB >= 1.0 {
            return Color(red: 1.0, green: 0.76, blue: 0.25)
        } else {
            return Color(red: 0.35, green: 0.74, blue: 1.0)
        }
    }

    var body: some View {
        let snap = metrics.snapshot
        VStack(spacing: 10) {
            // Top Gauge + Total Summary
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 6.5)

                    Circle()
                        .trim(from: 0, to: snap.usageRatio)
                        .stroke(
                            AngularGradient(
                                colors: [pressureColor.opacity(0.72), pressureColor],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 6.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.40), value: snap.usageRatio)

                    VStack(spacing: 0) {
                        Text("\(snap.usagePercent)%")
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                        Text("内存")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.48))
                    }
                }
                .frame(width: 60, height: 60)

                VStack(alignment: .leading, spacing: 5) {
                    Text(SystemMetricsMonitor.formatBytes(snap.usedBytes))
                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("总计 \(SystemMetricsMonitor.formatBytes(snap.totalBytes))")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.50))

                    Text("压力 \(snap.pressure.rawValue)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(pressureColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(pressureColor.opacity(0.16)))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // 2x2 Memory Breakdown Grid
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    miniStatTile(label: "App", value: SystemMetricsMonitor.formatBytes(snap.appBytes))
                    miniStatTile(label: "联动", value: SystemMetricsMonitor.formatBytes(snap.wiredBytes))
                }
                HStack(spacing: 6) {
                    miniStatTile(label: "压缩", value: SystemMetricsMonitor.formatBytes(snap.compressedBytes))
                    miniStatTile(label: "缓存", value: SystemMetricsMonitor.formatBytes(snap.cachedBytes))
                }
            }

            // Live CPU + Network Speed + Mini Memory Trend Sparkline
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "cpu")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))
                    Text("\(metrics.cpuUsagePercent)%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.86))
                }

                Text("·")
                    .foregroundStyle(.white.opacity(0.28))

                HStack(spacing: 2.5) {
                    Text("↓\(SystemMetricsMonitor.formatSpeed(metrics.netDownloadBytesPerSec))")
                        .foregroundStyle(Color(red: 0.30, green: 0.90, blue: 0.62).opacity(0.88))
                    Text("↑\(SystemMetricsMonitor.formatSpeed(metrics.netUploadBytesPerSec))")
                        .foregroundStyle(Color(red: 0.50, green: 0.78, blue: 1.0).opacity(0.85))
                }
                .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)

                Spacer(minLength: 0)

                if metrics.history.count >= 2 {
                    MemorySparklineView(points: metrics.history, color: pressureColor)
                        .frame(width: 34, height: 14)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.04))
            )

            // Swap Row
            VStack(spacing: 5) {
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.arrow.right.square.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(swapAccentColor)
                        Text("Swap")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    Spacer()

                    if snap.swapTotalBytes > 0 {
                        Text("\(SystemMetricsMonitor.formatBytes(snap.swapUsedBytes)) / \(SystemMetricsMonitor.formatBytes(snap.swapTotalBytes))")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.90))
                    } else {
                        Text("0 MB · 未使用")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.09))
                        Capsule()
                            .fill(swapAccentColor)
                            .frame(width: max(snap.swapUsedBytes > 0 ? 4 : 0, proxy.size.width * snap.swapRatio))
                            .animation(.easeOut(duration: 0.35), value: snap.swapRatio)
                    }
                }
                .frame(height: 4)
            }

            Spacer(minLength: 0)

            // Full-width One-Click Memory Cleaner Button + Feedback
            VStack(spacing: 5) {
                if let msg = metrics.cleanResultMessage {
                    Text(msg)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.34, green: 0.92, blue: 0.66))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }

                Button(action: { metrics.reclaimMemory() }) {
                    HStack(spacing: 5) {
                        if metrics.isCleaning {
                            ProgressView()
                                .scaleEffect(0.45)
                                .frame(width: 11, height: 11)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .bold))
                        }
                        Text(metrics.isCleaning ? "正在整理缓存…" : "一键清理内存")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(metrics.isCleaning ? .white.opacity(0.75) : Color(red: 0.24, green: 0.92, blue: 0.64))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.18, green: 0.80, blue: 0.56).opacity(0.24),
                                        Color(red: 0.24, green: 0.68, blue: 1.0).opacity(0.18)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color(red: 0.26, green: 0.88, blue: 0.62).opacity(0.40), lineWidth: 0.7)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(metrics.isCleaning)
                .help("安全释放闲置与可回收内存缓存")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.075), lineWidth: 0.6)
                )
        )
    }

    private func miniStatTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
    }
}

// MARK: - Overview Right Column: Top Memory Usage Ranking <-> Port Quick Inspector <-> Focus Timer
private struct OverviewBottomSectionView: View {
    enum SubSection {
        case memoryRanking
        case ports
        case timer
    }

    @ObservedObject var metrics: SystemMetricsMonitor
    @ObservedObject var portMonitor: PortMonitor
    @ObservedObject var focusTimer: FocusTimerManager
    @State private var selected: SubSection = .memoryRanking

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    subTabPill(
                        title: "内存排行",
                        icon: "flame.fill",
                        badge: metrics.topApps.isEmpty ? nil : "\(metrics.topApps.count)",
                        active: selected == .memoryRanking
                    ) {
                        selected = .memoryRanking
                        metrics.refreshTopApps()
                    }

                    subTabPill(
                        title: "端口",
                        icon: "network",
                        badge: portMonitor.ports.isEmpty ? nil : "\(portMonitor.ports.filter(\.isDevLikely).count)",
                        active: selected == .ports
                    ) {
                        selected = .ports
                        portMonitor.refresh()
                    }

                    subTabPill(
                        title: "专注",
                        icon: "timer",
                        badge: focusTimer.isActive ? focusTimer.formattedRemaining : nil,
                        active: selected == .timer
                    ) {
                        selected = .timer
                    }
                }

                Spacer()

                if selected == .memoryRanking {
                    Button(action: { metrics.refreshTopApps() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("刷新进程占用")
                }
            }
            .padding(.horizontal, 2)

            switch selected {
            case .memoryRanking:
                TopAppsMemoryListView(metrics: metrics)
            case .ports:
                PortMonitorView(monitor: portMonitor)
            case .timer:
                FocusTimerView(timer: focusTimer)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func subTabPill(title: String, icon: String, badge: String?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                        .opacity(0.75)
                }
            }
            .foregroundStyle(active ? .white : .white.opacity(0.5))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(active ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
    }
}

private struct MemorySparklineView: View {
    let points: [Double]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let minVal = max(0, (points.min() ?? 0) - 0.08)
            let maxVal = min(1, max(minVal + 0.12, (points.max() ?? 1) + 0.04))
            let span = max(0.05, maxVal - minVal)

            Path { path in
                for (index, value) in points.enumerated() {
                    let x = points.count > 1 ? w * CGFloat(index) / CGFloat(points.count - 1) : w
                    let norm = min(max((value - minVal) / span, 0), 1)
                    let y = h * (1.0 - CGFloat(norm))
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct TopAppsMemoryListView: View {
    @ObservedObject var metrics: SystemMetricsMonitor
    @State private var hoveredID: String?
    @State private var armedQuitID: String?
    @State private var disarmTask: Task<Void, Never>?

    var body: some View {
        if metrics.topApps.isEmpty {
            VStack(spacing: 5) {
                ProgressView()
                    .scaleEffect(0.6)
                Text("正在统计各应用内存占用…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.035))
            )
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(metrics.topApps) { app in
                        AppMemoryRowView(
                            app: app,
                            icon: metrics.icon(for: app),
                            isHovered: hoveredID == app.id,
                            isQuitArmed: armedQuitID == app.id,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredID = app.id
                                } else if hoveredID == app.id {
                                    hoveredID = nil
                                }
                            },
                            onQuit: {
                                if armedQuitID == app.id {
                                    disarmTask?.cancel()
                                    armedQuitID = nil
                                    metrics.quitApp(app)
                                } else {
                                    armedQuitID = app.id
                                    disarmTask?.cancel()
                                    disarmTask = Task {
                                        try? await Task.sleep(for: .seconds(2.5))
                                        guard !Task.isCancelled else { return }
                                        if armedQuitID == app.id {
                                            armedQuitID = nil
                                        }
                                    }
                                }
                            }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct AppMemoryRowView: View {
    let app: AppMemoryUsage
    let icon: NSImage
    let isHovered: Bool
    let isQuitArmed: Bool
    let onHoverChanged: (Bool) -> Void
    let onQuit: () -> Void

    private var barColor: Color {
        if app.ratio >= 0.22 { return Color(red: 1.0, green: 0.36, blue: 0.40) }
        if app.ratio >= 0.10 { return Color(red: 1.0, green: 0.72, blue: 0.22) }
        if app.ratio >= 0.05 { return Color(red: 0.35, green: 0.74, blue: 1.0) }
        return Color(red: 0.24, green: 0.86, blue: 0.58)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(app.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if app.processCount > 1 {
                        Text("\(app.processCount)")
                            .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(4, proxy.size.width * min(app.ratio * 2.2, 1.0)))
                    }
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Fixed-width trailing metrics / two-tap quit slot (zero layout shift on hover)
            HStack(spacing: 6) {
                Text(SystemMetricsMonitor.formatBytes(app.bytes))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 54, alignment: .trailing)

                ZStack(alignment: .trailing) {
                    Text(app.percentText)
                        .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(barColor.opacity(0.95))
                        .opacity((isHovered || isQuitArmed) && !app.isProtected ? 0 : 1)

                    if !app.isProtected {
                        Button(action: onQuit) {
                            Text(isQuitArmed ? "确认?" : "关闭")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isQuitArmed ? Color.white : Color(red: 1.0, green: 0.44, blue: 0.48))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(
                                        isQuitArmed
                                            ? Color(red: 1.0, green: 0.28, blue: 0.34).opacity(0.85)
                                            : Color(red: 1.0, green: 0.30, blue: 0.36).opacity(0.22)
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .opacity((isHovered || isQuitArmed) ? 1 : 0)
                        .allowsHitTesting(isHovered || isQuitArmed)
                        .help(
                            isQuitArmed
                                ? (app.isCLIProcess && app.processCount > 1
                                    ? "再次点击将终止全部 \(app.processCount) 个 \(app.name) 进程"
                                    : "再次点击确认关闭 \(app.name)")
                                : (app.isCLIProcess && app.processCount > 1
                                    ? "将终止全部 \(app.processCount) 个 \(app.name) 进程（需点击两次确认）"
                                    : "优雅退出 \(app.name) 释放内存")
                        )
                    }
                }
                .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.10) : Color.white.opacity(0.04))
        )
        .onHover(perform: onHoverChanged)
    }
}
