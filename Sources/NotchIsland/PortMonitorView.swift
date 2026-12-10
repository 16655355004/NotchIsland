import SwiftUI

struct PortMonitorView: View {
    @ObservedObject var monitor: PortMonitor

    @State private var devOnly: Bool = true
    @State private var hoveredID: String?
    @State private var armedKillID: String?
    @State private var disarmTask: Task<Void, Never>?

    private var filteredPorts: [ListeningPortEntry] {
        if devOnly {
            return monitor.ports.filter(\.isDevLikely)
        }
        return monitor.ports
    }

    private var devCount: Int {
        monitor.ports.filter(\.isDevLikely).count
    }

    var body: some View {
        VStack(spacing: 8) {
            // Top bar: filter pills + refresh
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    filterPill(title: "开发常用", count: devCount, selected: devOnly) {
                        devOnly = true
                    }
                    filterPill(title: "全部监听", count: monitor.ports.count, selected: !devOnly) {
                        devOnly = false
                    }
                }

                Spacer()

                if let banner = monitor.statusBanner {
                    Text(banner)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 0.28, green: 0.90, blue: 0.56))
                        .lineLimit(1)
                        .transition(.opacity)
                }

                Button(action: { monitor.refresh() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .rotationEffect(.degrees(monitor.isScanning ? 360 : 0))
                            .animation(
                                monitor.isScanning
                                    ? .linear(duration: 0.7).repeatForever(autoreverses: false)
                                    : .default,
                                value: monitor.isScanning
                            )
                        Text("刷新")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            // Port list
            if filteredPorts.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: devOnly ? "checkmark.seal" : "network.slash")
                        .font(.system(size: 22))
                        .foregroundStyle(Color(red: 0.28, green: 0.88, blue: 0.62).opacity(0.65))
                    Text(devOnly ? "暂无占用的常见开发端口" : "未扫描到监听中的 TCP 端口")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    if devOnly && !monitor.ports.isEmpty {
                        Button(action: { devOnly = false }) {
                            Text("查看全部 \(monitor.ports.count) 个监听端口")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color(red: 0.42, green: 0.78, blue: 1.0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.07), lineWidth: 0.6)
                        )
                )
            } else {
                let portRowHeight: CGFloat = 44
                let portRowSpacing: CGFloat = 5
                let portTopPad: CGFloat = 2
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: portRowSpacing) {
                        ForEach(filteredPorts) { entry in
                            PortEntryRow(
                                entry: entry,
                                isHovered: hoveredID == entry.id,
                                isCopied: monitor.copiedPortID == entry.id,
                                isKillArmed: armedKillID == entry.id,
                                onCopyURL: { monitor.copyURL(for: entry) },
                                onOpenURL: { monitor.openURL(for: entry) },
                                onKill: {
                                    if armedKillID == entry.id {
                                        disarmTask?.cancel()
                                        armedKillID = nil
                                        monitor.killEntry(entry)
                                    } else {
                                        armedKillID = entry.id
                                        disarmTask?.cancel()
                                        disarmTask = Task {
                                            try? await Task.sleep(for: .seconds(2.5))
                                            guard !Task.isCancelled else { return }
                                            if armedKillID == entry.id {
                                                armedKillID = nil
                                            }
                                        }
                                    }
                                }
                            )
                            .frame(height: portRowHeight)
                        }
                    }
                    .padding(.vertical, portTopPad)
                    .background(
                        ScrollListPointerTracker(
                            itemCount: filteredPorts.count,
                            rowStride: portRowHeight + portRowSpacing,
                            topPadding: portTopPad
                        ) { hitIndex in
                            if let hitIndex, hitIndex >= 0, hitIndex < filteredPorts.count {
                                let hitID = filteredPorts[hitIndex].id
                                if hoveredID != hitID { hoveredID = hitID }
                            } else if hoveredID != nil {
                                hoveredID = nil
                            }
                        }
                    )
                }
            }
        }
        .onAppear {
            monitor.refresh()
        }
    }

    private func filterPill(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .opacity(0.75)
            }
            .foregroundStyle(selected ? .white : .white.opacity(0.5))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(selected ? Color.white.opacity(0.15) : Color.white.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
    }
}

private struct PortEntryRow: View {
    let entry: ListeningPortEntry
    let isHovered: Bool
    let isCopied: Bool
    let isKillArmed: Bool
    let onCopyURL: () -> Void
    let onOpenURL: () -> Void
    let onKill: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            // Glowing Port Pill (click to copy localhost URL)
            Button(action: onCopyURL) {
                Text(":\(entry.port)")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(entry.isDevLikely ? Color(red: 0.42, green: 0.84, blue: 1.0) : Color.white.opacity(0.78))
                    .frame(width: 60)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(entry.isDevLikely ? Color(red: 0.28, green: 0.72, blue: 1.0).opacity(0.15) : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("点击复制 \(entry.localURLString)")

            VStack(alignment: .leading, spacing: 1.5) {
                Text(entry.processName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)

                Text("PID \(entry.pid) · \(entry.address)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Fixed-width trailing action buttons (zero layout shift on hover)
            HStack(spacing: 4) {
                Button(action: onOpenURL) {
                    Image(systemName: "safari")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0).opacity(0.85))
                        .frame(width: 21, height: 21)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("在浏览器中打开 \(entry.localURLString)")

                Button(action: onCopyURL) {
                    Image(systemName: isCopied ? "checkmark" : "link")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isCopied ? Color(red: 0.28, green: 0.90, blue: 0.56) : .white.opacity(0.6))
                        .frame(width: 21, height: 21)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("复制 \(entry.localURLString)")

                if entry.isSystemProtected {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.28))
                        .frame(width: 44, height: 21)
                        .help("系统关键进程受保护")
                } else {
                    Button(action: onKill) {
                        HStack(spacing: 2.5) {
                            if !isKillArmed {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            Text(isKillArmed ? "确认?" : "清理")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(isKillArmed ? Color.white : Color(red: 1.0, green: 0.45, blue: 0.48))
                        .frame(width: 44, height: 21)
                        .background(
                            Capsule()
                                .fill(
                                    isKillArmed
                                        ? Color(red: 1.0, green: 0.28, blue: 0.34).opacity(0.85)
                                        : Color(red: 1.0, green: 0.30, blue: 0.35).opacity(isHovered ? 0.26 : 0.14)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(isKillArmed ? "再次点击立即结束进程 PID \(entry.pid)" : "结束进程 PID \(entry.pid) 释放端口 :\(entry.port)")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.10) : Color.white.opacity(0.045))
        )
    }
}
