import AppKit
import SwiftUI

/// Floating dark-glass mini task window dock positioned cleanly beneath the physical notch.
/// Uses pre-rendered non-lazy rows (zero scroll hitch), strict 1-app-per-card layout (5×2 = 10 apps at a glance),
/// and a silky staggered spring entrance animation.
struct MiniTaskDockView: View {
    @ObservedObject var manager: WindowTaskManager
    @ObservedObject var updater: AppUpdaterService
    let isPresented: Bool
    let maxWidth: CGFloat
    let onActivateWindow: (DesktopWindowItem) -> Void
    let onExpandFullIsland: () -> Void

    @State private var hoveredID: UInt64?

    private let cardWidth: CGFloat = 110
    private let cardHeight: CGFloat = 76
    private let gridSpacing: CGFloat = 8
    private let horizontalPadding: CGFloat = 12
    private let maxColumns: Int = 5

    private var columnCount: Int {
        let count = manager.windows.count
        guard count > 0 else { return 1 }
        return min(count, maxColumns)
    }

    private var rowCount: Int {
        let count = manager.windows.count
        guard count > 0 else { return 1 }
        return count > maxColumns ? 2 : 1
    }

    private var computedDockWidth: CGFloat {
        let count = manager.windows.count
        guard count > 0 else { return 310 }
        let cols = columnCount
        let contentWidth = CGFloat(cols) * cardWidth + CGFloat(max(0, cols - 1)) * gridSpacing + horizontalPadding * 2
        return min(max(contentWidth, 310), maxWidth)
    }

    private var gridViewportHeight: CGFloat {
        rowCount == 1 ? (cardHeight + 6) : (cardHeight * 2 + gridSpacing + 8)
    }

    private var rowSlices: [[(index: Int, item: DesktopWindowItem)]] {
        let enumerated = Array(manager.windows.enumerated()).map { (index: $0.offset, item: $0.element) }
        var rows: [[(index: Int, item: DesktopWindowItem)]] = []
        var i = 0
        while i < enumerated.count {
            let end = min(i + maxColumns, enumerated.count)
            rows.append(Array(enumerated[i..<end]))
            i = end
        }
        return rows
    }

    var body: some View {
        VStack(spacing: 8) {
            // Compact header bar
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if let appLogo = BrandLogoLoader.appLogo() {
                        Image(nsImage: appLogo)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 16, height: 16)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: "macwindow.on.rectangle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(IslandTheme.blue)
                    }
                    Text("任务窗口")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                    if !manager.windows.isEmpty {
                        Text("· \(manager.windows.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                Spacer(minLength: 8)

                if let ready = updater.readyRelease {
                    Button(action: { updater.applyStagedUpdateAndRestart() }) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("重启 v\(ready.version)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(IslandTheme.greenBright))
                    }
                    .buttonStyle(.plain)
                    .help("新版本 v\(ready.version) 已自动下载校验完成，点击立即重启更新")
                }

                Button(action: { manager.refresh() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("刷新窗口列表")

                Button(action: onExpandFullIsland) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(IslandTheme.blue)
                        Text("灵动岛")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.085))
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.6))
                    )
                }
                .buttonStyle(.plain)
                .help("展开完整灵动岛面板")
            }
            .padding(.horizontal, horizontalPadding)

            // Non-lazy pre-rendered 5×2 icon grid for silky 120fps scrolling & staggered launch animation
            if manager.windows.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                    Text("当前没有可切换的应用窗口")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 76)
            } else if manager.windows.count <= maxColumns * 2 {
                // Fast path: <= 10 apps fit directly in 1–2 rows with zero ScrollView overhead
                gridContent
                    .frame(height: gridViewportHeight, alignment: .top)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    gridContent
                }
                .frame(height: gridViewportHeight)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(width: computedDockWidth)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.065, green: 0.070, blue: 0.088).opacity(0.95),
                            Color(red: 0.042, green: 0.045, blue: 0.058).opacity(0.96)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(IslandTheme.specularStroke(topOpacity: 0.22, bottomOpacity: 0.06), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.52), radius: 16, x: 0, y: 9)
        )
    }

    private var gridContent: some View {
        let topPad: CGFloat = 3
        return VStack(alignment: .leading, spacing: gridSpacing) {
            ForEach(Array(rowSlices.enumerated()), id: \.offset) { _, row in
                HStack(spacing: gridSpacing) {
                    ForEach(row, id: \.item.id) { entry in
                        MiniWindowIconTile(
                            item: entry.item,
                            appIcon: manager.icon(for: entry.item),
                            index: entry.index,
                            isPresented: isPresented,
                            isHovered: hoveredID == entry.item.id,
                            width: cardWidth,
                            height: cardHeight,
                            onSelect: { onActivateWindow(entry.item) },
                            onHideApp: { manager.hideApp(entry.item) },
                            onCloseWindow: { manager.closeWindow(entry.item) }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, topPad)
        .background(
            ScrollGridPointerTracker(
                itemCount: manager.windows.count,
                columns: columnCount,
                rowStride: cardHeight + gridSpacing,
                columnSpacing: gridSpacing,
                horizontalPadding: horizontalPadding,
                topPadding: topPad
            ) { hitIndex in
                if let hitIndex, hitIndex >= 0, hitIndex < manager.windows.count {
                    let hitID = manager.windows[hitIndex].id
                    if hoveredID != hitID { hoveredID = hitID }
                } else if hoveredID != nil {
                    hoveredID = nil
                }
            }
        )
    }
}

private struct MiniWindowIconTile: View {
    let item: DesktopWindowItem
    let appIcon: NSImage
    let index: Int
    let isPresented: Bool
    let isHovered: Bool
    let width: CGFloat
    let height: CGFloat
    let onSelect: () -> Void
    let onHideApp: () -> Void
    let onCloseWindow: () -> Void

    private var staggerDelay: Double {
        min(Double(index) * 0.018, 0.14)
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                        .scaleEffect(isHovered ? 1.09 : 1.0)

                    if item.isFrontmost {
                        Circle()
                            .fill(IslandTheme.blue)
                            .frame(width: 6, height: 6)
                            .offset(x: 4, y: -2)
                    }
                }

                VStack(spacing: 1) {
                    Text(item.appName)
                        .font(.system(size: 10.5, weight: item.isFrontmost ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(isHovered || item.isFrontmost ? 0.96 : 0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let sub = item.subtitle {
                        Text(item.displayTitle)
                            .font(.system(size: 8.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.46))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityLabel(sub)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        item.isFrontmost
                            ? IslandTheme.blue.opacity(isHovered ? 0.22 : 0.13)
                            : Color.white.opacity(isHovered ? 0.13 : 0.055)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(
                                item.isFrontmost
                                    ? IslandTheme.blue.opacity(isHovered ? 0.80 : 0.52)
                                    : Color.white.opacity(isHovered ? 0.26 : 0.08),
                                lineWidth: item.isFrontmost ? 0.9 : 0.6
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(MiniTilePressButtonStyle())
        .scaleEffect(isPresented ? (isHovered ? 1.03 : 1.0) : 0.84)
        .offset(y: isPresented ? 0 : -10)
        .opacity(isPresented ? 1.0 : 0.0)
        .animation(
            isPresented
                ? .spring(response: 0.30, dampingFraction: 0.76).delay(staggerDelay)
                : .easeOut(duration: 0.14),
            value: isPresented
        )
        .animation(.spring(response: 0.16, dampingFraction: 0.78), value: isHovered)
        .help(item.subtitle != nil ? "\(item.appName) — \(item.displayTitle)" : item.appName)
        .contextMenu {
            Button("切换至「\(item.appName)」") {
                onSelect()
            }
            Divider()
            Button("隐藏 \(item.appName)") {
                onHideApp()
            }
            if item.cgWindowID != nil {
                Button("关闭此窗口", role: .destructive) {
                    onCloseWindow()
                }
            }
        }
    }
}

private struct MiniTilePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
