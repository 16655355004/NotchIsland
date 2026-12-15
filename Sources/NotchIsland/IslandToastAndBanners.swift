import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dynamic Island Compact Alert Toast (pops out of physical notch on completion / approval / failure)
struct AlertToastBannerView: View {
    let alert: AgyAlertEvent
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let onTap: () -> Void
    let onDismiss: () -> Void

    private var isQuotaAlert: Bool {
        alert.conversationId.hasPrefix("quota-")
    }

    private var isChatGPTAlert: Bool {
        alert.conversationId.hasPrefix("chatgpt-") || alert.title.hasPrefix("ChatGPT")
    }

    private var accentColor: Color {
        IslandTheme.color(for: alert.kind)
    }

    private var iconName: String {
        if isQuotaAlert {
            switch alert.kind {
            case .success: return "arrow.clockwise.circle.fill"
            case .approval: return "gauge.with.dots.needle.33percent"
            case .error: return "exclamationmark.triangle.fill"
            }
        }
        switch alert.kind {
        case .success: return "checkmark.circle.fill"
        case .approval: return "hand.raised.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var cleanTitle: String {
        let stripped = alert.title
            .replacingOccurrences(of: "Antigravity ", with: "")
            .replacingOccurrences(of: "ChatGPT ", with: "")
            .trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty ? alert.title : stripped
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if isQuotaAlert {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text("模型额度")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.80))
                    } else if isChatGPTAlert {
                        if let logo = BrandLogoLoader.logo(for: .openai) {
                            Image(nsImage: logo)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 13.5, height: 13.5)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AIBrand.openai.accentColor)
                        }
                        Text("ChatGPT")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.80))
                    } else {
                        GeminiSparkleLogoView(phase: 0, size: 14, animated: false)
                        Text("Antigravity")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.76))
                    }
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
                        .font(.system(size: 10.2))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(alert.kind == .approval ? 2 : 1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(isQuotaAlert ? "查看额度" : (alert.kind == .approval ? "去处理" : "查看"))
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

// MARK: - Inline Alert Strip (when an alert arrives while the island is already expanded)
struct InlineAlertStrip: View {
    let alert: AgyAlertEvent
    let onTap: () -> Void
    let onDismiss: () -> Void

    private var isQuotaAlert: Bool {
        alert.conversationId.hasPrefix("quota-")
    }

    private var isChatGPTAlert: Bool {
        alert.conversationId.hasPrefix("chatgpt-") || alert.title.hasPrefix("ChatGPT")
    }

    private var accentColor: Color {
        IslandTheme.color(for: alert.kind)
    }

    private var iconName: String {
        if isQuotaAlert {
            switch alert.kind {
            case .success: return "arrow.clockwise.circle.fill"
            case .approval: return "gauge.with.dots.needle.33percent"
            case .error: return "exclamationmark.triangle.fill"
            }
        }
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

// MARK: - Global Live Task Pulse Strip (WYSIWYG task visibility while browsing any non-AGY tab)
struct GlobalLiveTaskStrip: View {
    @ObservedObject var agyMonitor: AntigravityMonitor
    let onOpenAgy: () -> Void
    let onFocusAntigravity: () -> Void

    var body: some View {
        if let session = agyMonitor.primarySession,
           agyMonitor.isActivelyWorking,
           (session.status == .running || session.status == .needsApproval) {
            let accent = IslandTheme.color(for: session.status)
            let activeSteps = session.steps.contains(where: { !$0.isDone }) ? session.steps : []
            let doneCount = activeSteps.filter(\.isDone).count
            let totalCount = activeSteps.count

            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let turnStart = agyMonitor.effectiveTurnStartedAt(for: session)
                let elapsedSec = max(0, Int(context.date.timeIntervalSince1970 - turnStart))
                let elapsedLabel = Self.formatDuration(elapsedSec)

                HStack(spacing: 8) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6.5, height: 6.5)
                        .shadow(color: accent.opacity(0.85), radius: 3)

                    Text(session.status == .needsApproval ? "等你确认" : session.workspace)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                        .lineLimit(1)

                    if agyMonitor.activeSessionCount > 1 {
                        Text("\(agyMonitor.activeSessionCount) 并行")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(IslandTheme.blue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(IslandTheme.blue.opacity(0.18)))
                    }

                    Text(session.focus.isEmpty ? (session.lastTool.isEmpty ? "正在执行任务…" : session.lastTool) : session.focus)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if totalCount > 0 {
                        Text("\(doneCount)/\(totalCount)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    } else if elapsedSec > 0 && elapsedSec < 36000 {
                        Text(elapsedLabel)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.45))
                    }

                    Button(action: session.status == .needsApproval ? onFocusAntigravity : onOpenAgy) {
                        Text(session.status == .needsApproval ? "去处理" : "查看")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(accent.opacity(0.18))
                                    .overlay(Capsule().stroke(accent.opacity(0.32), lineWidth: 0.6))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(accent.opacity(0.30), lineWidth: 0.65)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onTapGesture(perform: onOpenAgy)
            }
            .padding(.bottom, 7)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - Inline Self-Update Download / Install Banner
struct UpdateStatusInlineBanner: View {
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
                            .fill(IslandTheme.greenBright)
                            .frame(width: max(4, proxy.size.width * progress))
                    }
                }
                .frame(height: 4.5)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(IslandTheme.greenBright)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(IslandTheme.green.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(IslandTheme.green.opacity(0.32), lineWidth: 0.6))
            )
            .padding(.bottom, 7)

        case .verifying(let version):
            HStack(spacing: 7) {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
                Text("正在校验 SHA-256 与签名 (v\(version))…")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(IslandTheme.greenBright)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(IslandTheme.green.opacity(0.14))
            )
            .padding(.bottom, 7)

        case .readyToRestart(let release):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(IslandTheme.greenBright)
                Text("新版本 v\(release.version) 已下载校验完成")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(action: { updater.applyStagedUpdateAndRestart() }) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .bold))
                        Text("立即重启更新")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(IslandTheme.greenBright))
                }
                .buttonStyle(.plain)
                .help("立即替换为 v\(release.version) 并自动重启")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(IslandTheme.green.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(IslandTheme.greenBright.opacity(0.40), lineWidth: 0.6))
            )
            .padding(.bottom, 7)

        case .installing(let version):
            HStack(spacing: 7) {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
                Text("正在替换为 v\(version) 并重启…")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(IslandTheme.greenBright)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(IslandTheme.green.opacity(0.16))
            )
            .padding(.bottom, 7)

        case .failed(let msg):
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(IslandTheme.red)
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                Spacer()
                Button(action: { updater.checkForUpdates(userInitiated: true) }) {
                    Text("重试")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.blue)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(IslandTheme.red.opacity(0.13))
            )
            .padding(.bottom, 7)

        default:
            EmptyView()
        }
    }
}

// MARK: - Browser Download Completed Dynamic Island Pill (Draggable directly off the notch!)
struct DownloadToastBannerView: View {
    let download: DownloadedFileEvent
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let onDragStarted: () -> Void
    let onDragEnded: () -> Void
    let onOpenFile: () -> Void
    let onRevealFile: () -> Void
    let onOpenShelf: () -> Void
    let onDismiss: () -> Void

    private let accentColor = IslandTheme.blue

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 5.5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text("下载完成")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.80))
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

            HStack(spacing: 9) {
                NativeFileDragHandle(
                    urls: download.isPreview ? [] : [download.url],
                    onDragStarted: onDragStarted,
                    onDragEnded: onDragEnded
                ) {
                    HStack(spacing: 9) {
                        Image(nsImage: fileIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(download.fileName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            HStack(spacing: 5) {
                                Text(download.fileSizeText)
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.58))
                                Text("· 按住可直接拖出")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(accentColor.opacity(0.85))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .frame(maxWidth: .infinity, minHeight: 36)
                .onTapGesture(perform: onOpenShelf)

                HStack(spacing: 5) {
                    Button(action: onRevealFile) {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.80))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help("在 Finder 中显示")

                    Button(action: onOpenFile) {
                        Text("打开")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule()
                                    .fill(accentColor.opacity(0.18))
                                    .overlay(Capsule().stroke(accentColor.opacity(0.36), lineWidth: 0.7))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 22)
    }

    private var fileIcon: NSImage {
        if !download.isPreview && FileManager.default.fileExists(atPath: download.url.path) {
            return NSWorkspace.shared.icon(forFile: download.url.path)
        }
        let ext = (download.fileName as NSString).pathExtension
        if let utType = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: utType)
        }
        return NSWorkspace.shared.icon(for: .data)
    }
}

// MARK: - Inline Download Strip (when a download finishes while the island is already expanded)
struct InlineDownloadStrip: View {
    let download: DownloadedFileEvent
    let onDragStarted: () -> Void
    let onDragEnded: () -> Void
    let onOpenFile: () -> Void
    let onOpenShelf: () -> Void
    let onDismiss: () -> Void

    private let accentColor = IslandTheme.blue

    var body: some View {
        HStack(spacing: 8) {
            NativeFileDragHandle(
                urls: download.isPreview ? [] : [download.url],
                onDragStarted: onDragStarted,
                onDragEnded: onDragEnded
            ) {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("已下载：\(download.fileName)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(download.fileSizeText) · 已加入中转站，按住可直接拖出")
                            .font(.system(size: 9.2))
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .frame(maxWidth: .infinity, minHeight: 26)
            .onTapGesture(perform: onOpenShelf)

            Button(action: onOpenFile) {
                Text("打开")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(accentColor.opacity(0.18)))
            }
            .buttonStyle(.plain)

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
    }
}
