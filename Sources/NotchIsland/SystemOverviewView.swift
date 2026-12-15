import AppKit
import SwiftUI

// MARK: - Widescreen System Overview Tab (Left: Memory/CPU/Net/Swap · Right: Top Apps / Ports / Focus Timer)
struct SystemOverviewTabView: View {
    let metrics: SystemMetricsMonitor
    let portMonitor: PortMonitor
    let focusTimer: FocusTimerManager

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MemoryAndSwapCardView(metrics: metrics)
                .frame(width: 222)
                .frame(maxHeight: .infinity)
            OverviewRightSectionView(
                metrics: metrics,
                portMonitor: portMonitor,
                focusTimer: focusTimer
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Left Column: Memory Ring + Breakdown + CPU/Net/Sparkline + Swap + One-Click Reclaim
private struct MemoryAndSwapCardView: View {
    @ObservedObject var metrics: SystemMetricsMonitor

    private var pressureColor: Color {
        IslandTheme.color(for: metrics.snapshot.pressure)
    }

    private var swapAccentColor: Color {
        let swapGB = Double(metrics.snapshot.swapUsedBytes) / 1_073_741_824.0
        if swapGB >= 4.0 { return IslandTheme.red }
        if swapGB >= 1.0 { return IslandTheme.amber }
        return IslandTheme.blue
    }

    var body: some View {
        let snap = metrics.snapshot
        VStack(spacing: 9) {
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
                            .contentTransition(.numericText())
                            .animation(.snappy(duration: 0.25), value: snap.usagePercent)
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
                        .contentTransition(.numericText())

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
                HStack(spacing: 3.5) {
                    Image(systemName: "cpu")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(IslandTheme.blue)
                    Text("\(metrics.cpuUsagePercent)%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.88))
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.25), value: metrics.cpuUsagePercent)
                }

                Text("·")
                    .foregroundStyle(.white.opacity(0.28))

                HStack(spacing: 2.5) {
                    Text("↓\(SystemMetricsMonitor.formatSpeed(metrics.netDownloadBytesPerSec))")
                        .foregroundStyle(IslandTheme.greenBright.opacity(0.88))
                    Text("↑\(SystemMetricsMonitor.formatSpeed(metrics.netUploadBytesPerSec))")
                        .foregroundStyle(IslandTheme.blue.opacity(0.85))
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
                    .fill(Color.white.opacity(0.045))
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
                        .foregroundStyle(IslandTheme.greenBright)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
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
                    .foregroundStyle(metrics.isCleaning ? .white.opacity(0.75) : IslandTheme.greenBright)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        IslandTheme.green.opacity(0.24),
                                        IslandTheme.blue.opacity(0.18)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(IslandTheme.green.opacity(0.40), lineWidth: 0.7)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(metrics.isCleaning)
                .help("安全释放闲置缓存，并自动为微信/QQ 等可瘦身应用清理附属子进程（主程序不掉线）")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxHeight: .infinity)
        .islandGlassCard(cornerRadius: 14)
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

// MARK: - Right Column: Memory Ranking <-> Port Inspector <-> Focus Timer
private struct OverviewRightSectionView: View {
    enum SubSection: Hashable {
        case memoryRanking
        case ports
        case timer
    }

    @ObservedObject var metrics: SystemMetricsMonitor
    @ObservedObject var portMonitor: PortMonitor
    @ObservedObject var focusTimer: FocusTimerManager
    @State private var selected: SubSection = .memoryRanking
    @Namespace private var subTabNamespace

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    subTabPill(
                        id: .memoryRanking,
                        title: "内存排行",
                        icon: "flame.fill",
                        badge: metrics.topApps.isEmpty ? nil : "\(metrics.topApps.count)"
                    ) {
                        withAnimation(IslandMotion.tabSwitch) {
                            selected = .memoryRanking
                        }
                        metrics.refreshTopApps()
                    }

                    subTabPill(
                        id: .ports,
                        title: "端口",
                        icon: "network",
                        badge: portMonitor.ports.isEmpty ? nil : "\(portMonitor.ports.filter(\.isDevLikely).count)"
                    ) {
                        withAnimation(IslandMotion.tabSwitch) {
                            selected = .ports
                        }
                        portMonitor.refresh()
                    }

                    subTabPill(
                        id: .timer,
                        title: "专注",
                        icon: "timer",
                        badge: focusTimer.isActive ? focusTimer.formattedRemaining : nil
                    ) {
                        withAnimation(IslandMotion.tabSwitch) {
                            selected = .timer
                        }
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

    private func subTabPill(id: SubSection, title: String, icon: String, badge: String?, action: @escaping () -> Void) -> some View {
        let active = selected == id
        return Button(action: action) {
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
            .foregroundStyle(active ? .white : .white.opacity(0.50))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .background {
                if active {
                    Capsule()
                        .fill(Color.white.opacity(0.15))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                        .matchedGeometryEffect(id: "overviewSubPill", in: subTabNamespace)
                } else {
                    Capsule()
                        .fill(Color.white.opacity(0.05))
                }
            }
        }
        .buttonStyle(.plain)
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
            .islandGlassCard(cornerRadius: 12)
        } else {
            let memRowHeight: CGFloat = 38
            let memRowSpacing: CGFloat = 4
            let memTopPad: CGFloat = 2
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: memRowSpacing) {
                    ForEach(metrics.topApps) { app in
                        AppMemoryRowView(
                            app: app,
                            icon: metrics.icon(for: app),
                            isHovered: hoveredID == app.id,
                            isQuitArmed: armedQuitID == app.id,
                            isTrimming: metrics.trimmingAppID == app.id || (metrics.isCleaning && app.canTrim),
                            onTrim: {
                                armedQuitID = nil
                                metrics.trimApp(app)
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
                        .frame(height: memRowHeight)
                    }
                }
                .padding(.vertical, memTopPad)
                .background(
                    ScrollListPointerTracker(
                        itemCount: metrics.topApps.count,
                        rowStride: memRowHeight + memRowSpacing,
                        topPadding: memTopPad
                    ) { hitIndex in
                        if let hitIndex, hitIndex >= 0, hitIndex < metrics.topApps.count {
                            let hitID = metrics.topApps[hitIndex].id
                            if hoveredID != hitID { hoveredID = hitID }
                        } else if hoveredID != nil {
                            hoveredID = nil
                        }
                    }
                )
            }
        }
    }
}

private struct AppMemoryRowView: View {
    let app: AppMemoryUsage
    let icon: NSImage
    let isHovered: Bool
    let isQuitArmed: Bool
    let isTrimming: Bool
    let onTrim: () -> Void
    let onQuit: () -> Void

    private var barColor: Color {
        if app.ratio >= 0.22 { return IslandTheme.red }
        if app.ratio >= 0.10 { return IslandTheme.amber }
        if app.ratio >= 0.05 { return IslandTheme.blue }
        return IslandTheme.green
    }

    var body: some View {
        let showDualActions = app.canTrim && (isHovered || isQuitArmed || isTrimming)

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

                    if app.canTrim {
                        Text("可瘦身")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(IslandTheme.greenBright.opacity(0.92))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 0.5)
                            .background(Capsule().fill(IslandTheme.green.opacity(0.16)))
                    }
                }

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .scaleEffect(x: max(0.04, min(app.ratio * 2.2, 1.0)), y: 1.0, anchor: .leading)
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .trailing) {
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

                        if !app.isProtected && !app.canTrim {
                            quitButton
                                .opacity((isHovered || isQuitArmed) ? 1 : 0)
                                .allowsHitTesting(isHovered || isQuitArmed)
                        }
                    }
                    .frame(width: 44, alignment: .trailing)
                }
                .opacity(showDualActions ? 0 : 1)
                .allowsHitTesting(!showDualActions)

                if app.canTrim {
                    HStack(spacing: 4) {
                        Button(action: onTrim) {
                            HStack(spacing: 2.5) {
                                if isTrimming {
                                    ProgressView()
                                        .scaleEffect(0.38)
                                        .frame(width: 9, height: 9)
                                }
                                Text(isTrimming ? "瘦身…" : "瘦身")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(IslandTheme.greenBright)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(IslandTheme.green.opacity(0.22))
                                    .overlay(Capsule().stroke(IslandTheme.green.opacity(0.36), lineWidth: 0.5))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isTrimming)
                        .help("安全清理 \(app.trimLabel ?? "附属子进程")（约 \(SystemMetricsMonitor.formatBytes(app.trimmableBytes))，主程序不掉线）")

                        quitButton
                    }
                    .opacity(showDualActions ? 1 : 0)
                    .allowsHitTesting(showDualActions)
                }
            }
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? IslandTheme.rowHoverFill : IslandTheme.rowFill)
        )
    }

    private var quitButton: some View {
        Button(action: onQuit) {
            Text(isQuitArmed ? "确认?" : "关闭")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isQuitArmed ? Color.white : Color(red: 1.0, green: 0.44, blue: 0.48))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(
                        isQuitArmed
                            ? IslandTheme.red.opacity(0.88)
                            : IslandTheme.red.opacity(0.22)
                    )
                )
        }
        .buttonStyle(.plain)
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
