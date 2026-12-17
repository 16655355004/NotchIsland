import AppKit
import SwiftUI

// MARK: - Native IME-Safe Chat Input Field (Enter sends, Shift+Enter newline, safe with Chinese Pinyin IME)
struct MacChatInputField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let isDisabled: Bool
    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = FocusForwardingScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder

        let tv = ChatComposerTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        tv.delegate = context.coordinator
        tv.onMouseDownActivate = onEditingActivated
        tv.onSubmit = onSubmit
        tv.placeholderString = placeholder
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        tv.textColor = NSColor.white.withAlphaComponent(0.94)
        tv.insertionPointColor = NSColor(calibratedRed: 0.52, green: 0.68, blue: 1.0, alpha: 1.0)
        tv.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.45, green: 0.42, blue: 1.0, alpha: 0.35),
            .foregroundColor: NSColor.white
        ]
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.minSize = NSSize(width: 0, height: 30)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude)
        tv.string = text
        tv.isEditable = !isDisabled

        scrollView.documentView = tv
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? ChatComposerTextView else { return }
        tv.onMouseDownActivate = onEditingActivated
        tv.onSubmit = onSubmit
        tv.placeholderString = placeholder
        tv.isEditable = !isDisabled

        if !tv.hasMarkedText(), tv.string != text {
            tv.string = text
            tv.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacChatInputField

        init(_ parent: MacChatInputField) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.onEditingActivated()
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onEditingEnded()
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? ChatComposerTextView else { return }
            if !tv.hasMarkedText() {
                parent.text = tv.string
            }
            tv.needsDisplay = true
        }
    }
}

private final class FocusForwardingScrollView: NSScrollView {
    override func layout() {
        super.layout()
        if let tv = documentView as? ChatComposerTextView {
            let targetSize = contentSize
            if targetSize.width > 0 && targetSize.height > 0 {
                tv.minSize = targetSize
                if tv.frame.width != targetSize.width || tv.frame.height < targetSize.height {
                    tv.frame.size = NSSize(width: targetSize.width, height: max(tv.frame.height, targetSize.height))
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let tv = documentView as? ChatComposerTextView, tv.isEditable {
            tv.activateAndFocusFromClick()
        }
        super.mouseDown(with: event)
    }
}

final class ChatComposerTextView: NSTextView {
    var onMouseDownActivate: (() -> Void)?
    var onSubmit: (() -> Void)?
    var placeholderString: String = ""

    override var acceptsFirstResponder: Bool { isEditable }

    func activateAndFocusFromClick() {
        guard isEditable else { return }
        onMouseDownActivate?()
        focusAndShowCursor()
        DispatchQueue.main.async { [weak self] in
            self?.focusAndShowCursor()
        }
    }

    private func focusAndShowCursor() {
        guard isEditable, let win = window else { return }
        if !win.isKeyWindow {
            win.makeKeyAndOrderFront(nil)
        }
        if win.firstResponder !== self {
            win.makeFirstResponder(self)
        }
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        activateAndFocusFromClick()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        let shiftHeld = event.modifierFlags.contains(.shift)
        if isReturn && !shiftHeld && !hasMarkedText() {
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.white.withAlphaComponent(0.32)
            ]
            let inset = textContainerInset
            let pad = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + pad,
                y: inset.height,
                width: bounds.width - (inset.width + pad) * 2,
                height: bounds.height - inset.height * 2
            )
            placeholderString.draw(in: rect, withAttributes: attrs)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            case "v": pasteAsPlainText(nil); return true
            case "x": cut(nil); return true
            case "z": undoManager?.undo(); return true
            default: break
            }
        } else if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Main Antigravity Hub View (Live Desktop Session Viewer + Model Quota)
struct AntigravityHubView: View {
    enum SubMode: String, CaseIterable {
        case sessions = "实时会话"
        case quota = "模型额度"
    }

    @ObservedObject var monitor: AntigravityMonitor
    @ObservedObject var chat: AntigravityChatService
    @ObservedObject var quota: AntigravityQuotaService
    @ObservedObject var env: AgyEnvironmentManager

    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void

    @State private var subMode: SubMode = .sessions
    @State private var draftPrompt: String = ""
    @State private var isThinkingExpanded: Bool = false
    @State private var isTaskLogCollapsed: Bool = false
    @State private var isConfirmingCliInstall: Bool = false
    @State private var showSlashPalette: Bool = false
    @AppStorage("com.dwh.NotchIsland.agyStepsCollapsed") private var isStepsSidebarCollapsed: Bool = false
    @Namespace private var subModeNamespace

    var body: some View {
        VStack(spacing: 8) {
            subModeHeaderBar

            if env.needsAnySetup || env.isInstallingCli || env.installErrorMessage != nil || env.installSucceededNotice != nil {
                environmentSetupStrip
            }

            switch subMode {
            case .sessions:
                liveSessionViewer
            case .quota:
                quotaOverviewSection
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            env.refreshStatus()
            monitor.checkHookStatus()
            monitor.refreshSelectedTranscript(force: true)
            if env.isCliInstalled {
                quota.refreshIfStale()
            }
            consumePendingDraftIfNeeded()
            consumePendingQuotaOpenIfNeeded()
        }
        .onChange(of: chat.pendingDraftPrompt) { _, _ in
            consumePendingDraftIfNeeded()
        }
        .onChange(of: quota.pendingOpenQuotaTab) { _, _ in
            consumePendingQuotaOpenIfNeeded()
        }
    }

    private func consumePendingQuotaOpenIfNeeded() {
        if quota.pendingOpenQuotaTab {
            quota.pendingOpenQuotaTab = false
            withAnimation(IslandMotion.tabSwitch) {
                subMode = .quota
            }
            onEditingEnded()
            quota.refreshIfStale()
        }
    }

    private func consumePendingDraftIfNeeded() {
        if let staged = chat.pendingDraftPrompt, !staged.isEmpty {
            chat.pendingDraftPrompt = nil
            chat.shouldAutoSendPendingPrompt = false
        }
    }

    // MARK: - Compact Environment Readiness & Consent CLI Auto-Install Banner
    @ViewBuilder
    private var environmentSetupStrip: some View {
        if let notice = env.installSucceededNotice {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.24, green: 0.90, blue: 0.58))
                Text(notice)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Button(action: { env.openTerminalForAgyLogin() }) {
                    Text("如未登录点此打开 agy")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.18, green: 0.80, blue: 0.54).opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(red: 0.24, green: 0.88, blue: 0.58).opacity(0.32), lineWidth: 0.65)
                    )
            )
        } else if env.isInstallingCli {
            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.55)
                    .frame(width: 14, height: 14)

                VStack(alignment: .leading, spacing: 1) {
                    Text("正在安装官方 agy CLI…")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(env.installStatusText.isEmpty ? "正在执行 antigravity.google/cli/install.sh" : env.installStatusText)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: { env.cancelCliInstall() }) {
                    Text("取消")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.46, blue: 0.48))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(red: 1.0, green: 0.30, blue: 0.36).opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.30, green: 0.56, blue: 1.0).opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(red: 0.42, green: 0.72, blue: 1.0).opacity(0.32), lineWidth: 0.65)
                    )
            )
        } else if isConfirmingCliInstall {
            HStack(spacing: 8) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))

                VStack(alignment: .leading, spacing: 1) {
                    Text("确认安装官方 agy CLI？")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("将执行官方脚本：curl -fsSL https://antigravity.google/cli/install.sh | bash")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: { isConfirmingCliInstall = false }) {
                    Text("取消")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)

                Button(action: {
                    isConfirmingCliInstall = false
                    env.installCliWithUserConsent()
                }) {
                    Text("同意并安装")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(
                                LinearGradient(
                                    colors: [Color(red: 0.32, green: 0.62, blue: 1.0), Color(red: 0.24, green: 0.80, blue: 0.60)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.24, green: 0.56, blue: 1.0).opacity(0.15))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(red: 0.42, green: 0.78, blue: 1.0).opacity(0.38), lineWidth: 0.7)
                    )
            )
        } else {
            let missingApp = !env.isAntigravityAppInstalled
            let missingCli = !env.isCliInstalled
            let bannerColor = missingApp
                ? Color(red: 1.0, green: 0.72, blue: 0.22)
                : (env.installErrorMessage != nil ? Color(red: 1.0, green: 0.38, blue: 0.40) : Color(red: 0.42, green: 0.78, blue: 1.0))

            HStack(spacing: 8) {
                Image(systemName: missingApp ? "exclamationmark.triangle.fill" : "terminal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(bannerColor)

                VStack(alignment: .leading, spacing: 1) {
                    if let err = env.installErrorMessage {
                        Text(err)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.74, blue: 0.74))
                            .lineLimit(1)
                    } else if missingApp && missingCli {
                        Text("未检测到 Antigravity 客户端与 agy CLI")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("安装 Antigravity 后即可开启实时进度同步、快捷对话与模型额度监控")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    } else if missingApp {
                        Text("未检测到 Antigravity 桌面客户端")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("前往官网下载安装后，即可体验桌面端实时任务监控与刘海进度环")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    } else {
                        Text("未检测到官方 agy CLI")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("安装后即可在灵动岛直接使用「快捷对话」与「模型额度」查询")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if missingApp {
                    Button(action: { env.openAntigravityDownloadPage() }) {
                        Text("下载 Antigravity")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color(red: 1.0, green: 0.76, blue: 0.24)))
                    }
                    .buttonStyle(.plain)
                }

                if missingCli {
                    Button(action: { isConfirmingCliInstall = true }) {
                        Text("安装 CLI")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(Color(red: 0.30, green: 0.64, blue: 1.0).opacity(0.75))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button(action: { env.refreshStatus() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("重新检测安装状态")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(bannerColor.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(bannerColor.opacity(0.32), lineWidth: 0.65)
                    )
            )
        }
    }

    // MARK: - Top Sub-Mode Switcher
    private var headerActiveBrand: AIBrand {
        let session = monitor.displayedSession
        let transcriptModel = (monitor.activeTranscript?.sessionID == session?.id)
            ? monitor.activeTranscript?.latestModel
            : nil
        let modelName = (transcriptModel?.isEmpty == false) ? transcriptModel : session?.model
        return AIBrand.resolve(modelName: modelName, source: session?.source)
    }

    private var primaryFiveHourBucket: AgyQuotaBucket? {
        if let gemini = quota.groups.first(where: { $0.isGeminiGroup }),
           let fh = gemini.fiveHourBucket {
            return fh
        }
        return quota.groups.compactMap(\.fiveHourBucket).first
    }

    private var primaryWeeklyBucket: AgyQuotaBucket? {
        if let gemini = quota.groups.first(where: { $0.isGeminiGroup }),
           let wk = gemini.weeklyBucket {
            return wk
        }
        return quota.groups.compactMap(\.weeklyBucket).first
    }

    private func formatCompactFiveHourReset(_ bucket: AgyQuotaBucket?, now: Date) -> String {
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

    private func formatCompactWeeklyReset(_ bucket: AgyQuotaBucket?, now: Date) -> String {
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

    private func bucketDotColor(_ bucket: AgyQuotaBucket?) -> Color {
        guard let bucket else { return .white.opacity(0.45) }
        if bucket.remainingPercent <= 15 { return IslandTheme.red }
        if bucket.remainingPercent <= 35 { return IslandTheme.amber }
        return IslandTheme.blue
    }

    private var quotaResetCountdownPill: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let fh = primaryFiveHourBucket
            let wk = primaryWeeklyBucket
            let fhText = formatCompactFiveHourReset(fh, now: now)
            let wkText = formatCompactWeeklyReset(wk, now: now)
            let tooltip = [
                quota.accountEmail.map { "当前 CLI 账号：\($0)" },
                fh.map { bucket in
                    let exact = bucket.exactResetClockText(relativeTo: now).map { "刷新于 \($0)" } ?? bucket.resetCountdownText(relativeTo: now)
                    return "5h 额度剩余 \(bucket.remainingPercent)% · \(exact)"
                },
                wk.map { bucket in
                    let exact = bucket.exactResetClockText(relativeTo: now).map { "刷新于 \($0)" } ?? bucket.resetCountdownText(relativeTo: now)
                    return "周额度剩余 \(bucket.remainingPercent)% · \(exact)"
                }
            ].compactMap { $0 }.joined(separator: "\n")

            Button(action: {
                withAnimation(IslandMotion.tabSwitch) {
                    subMode = .quota
                }
                onEditingEnded()
                quota.refreshIfStale()
            }) {
                HStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(bucketDotColor(fh))
                            .frame(width: 4.5, height: 4.5)
                        Text("5h")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.56))
                        Text(fhText)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                    }

                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 0.7, height: 9)

                    HStack(spacing: 3) {
                        Circle()
                            .fill(bucketDotColor(wk))
                            .frame(width: 4.5, height: 4.5)
                        Text("周")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.56))
                        Text(wkText)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.055))
                        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                )
            }
            .buttonStyle(.plain)
            .help(tooltip.isEmpty ? "点击查看模型额度与刷新时间" : tooltip)
        }
    }

    private var subModeHeaderBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(SubMode.allCases, id: \.self) { mode in
                    let selected = subMode == mode
                    Button(action: {
                        withAnimation(IslandMotion.tabSwitch) {
                            subMode = mode
                        }
                        onEditingEnded()
                        if mode == .sessions {
                            monitor.refreshSelectedTranscript(force: true)
                        } else if mode == .quota {
                            quota.refreshIfStale()
                        }
                    }) {
                        HStack(spacing: 4.5) {
                            if mode == .sessions, let aiLogo = BrandLogoLoader.logo(for: headerActiveBrand) {
                                Image(nsImage: aiLogo)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(width: 11.5, height: 11.5)
                            } else {
                                Image(systemName: iconForSubMode(mode))
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            Text(mode.rawValue)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            if mode == .quota, let pct = quota.headlineRemainingPercent {
                                Text("\(pct)%")
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(selected ? .white : quotaColor(percent: pct))
                                    .contentTransition(.numericText())
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 0.5)
                                    .background(
                                        Capsule().fill(selected ? Color.white.opacity(0.18) : quotaColor(percent: pct).opacity(0.16))
                                    )
                            }
                        }
                        .foregroundStyle(selected ? .white : .white.opacity(0.52))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(IslandTheme.accentGradient)
                                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "agySubModePill", in: subModeNamespace)
                            } else {
                                Capsule().fill(Color.white.opacity(0.05))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            // Compact 5h / Weekly reset countdown pill housed right next to Model Quota
            if !quota.groups.isEmpty {
                quotaResetCountdownPill
            }

            Spacer()

            if subMode == .sessions {
                HStack(spacing: 5) {
                    if let hookMsg = monitor.hookStatusMessage {
                        Text(hookMsg)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color(red: 0.28, green: 0.90, blue: 0.60))
                            .lineLimit(1)
                    } else if !monitor.isHookConfigured {
                        Button(action: { monitor.installHook() }) {
                            HStack(spacing: 3) {
                                Image(systemName: "wrench.and.screwdriver.fill")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text("一键配置 Hook")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(Color(red: 1.0, green: 0.80, blue: 0.30))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color(red: 1.0, green: 0.74, blue: 0.22).opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .help("自动将只读状态 Hook 注册到 ~/.gemini/config/hooks.json")
                    } else if monitor.isChatGPTAppInstalled && !monitor.isChatGPTHookConfigured {
                        Button(action: { monitor.installChatGPTHook() }) {
                            HStack(spacing: 3) {
                                if let logo = BrandLogoLoader.logo(for: .openai) {
                                    Image(nsImage: logo)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 9.5, height: 9.5)
                                } else {
                                    Image(systemName: "bolt.badge.checkmark")
                                        .font(.system(size: 8.5, weight: .semibold))
                                }
                                Text("接入 ChatGPT")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(AIBrand.openai.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(AIBrand.openai.accentColor.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .help("自动将只读状态 Hook 注册到 ~/.codex/hooks.json，同步桌面版 ChatGPT 任务进度")
                    }

                    if monitor.displayedSession != nil {
                        Button(action: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                isStepsSidebarCollapsed.toggle()
                            }
                        }) {
                            HStack(spacing: 3) {
                                Image(systemName: isStepsSidebarCollapsed ? "sidebar.left" : "rectangle.leadinghalf.inset.filled")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(isStepsSidebarCollapsed ? "展开步骤" : "全宽阅读")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(isStepsSidebarCollapsed ? IslandTheme.blue : .white.opacity(0.76))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(isStepsSidebarCollapsed ? IslandTheme.blue.opacity(0.16) : Color.white.opacity(0.08))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(isStepsSidebarCollapsed ? "展开左侧步骤清单栏" : "收起左侧步骤栏，扩大右侧对话阅读区")
                    }

                    Button(action: { monitor.focusSession(monitor.displayedSession) }) {
                        let focusTitle: String = {
                            if monitor.displayedSession?.isFromChatGPT == true { return "切回 ChatGPT" }
                            if monitor.displayedSession?.isFromAgySpark == true { return "切回 AGYSpark" }
                            return "切回窗口"
                        }()
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 9, weight: .semibold))
                            Text(focusTitle)
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.82))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                TimelineView(.periodic(from: .now, by: 15.0)) { ctx in
                    HStack(spacing: 5) {
                        if let email = quota.accountEmail, !email.isEmpty {
                            HStack(spacing: 3.5) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(IslandTheme.blue.opacity(0.90))
                                Text(email)
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: 132, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.065))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.5))
                            )
                            .help("当前 agy CLI 登录账号：\(email)\n若与客户端不一致，可先点「切号」清理残留 CLI 进程后再手动切换")
                        }

                        Text(quota.isLoading ? "同步中…" : quota.relativeUpdatedText(relativeTo: ctx.date))
                            .font(.system(size: 9.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))

                        Button(action: { quota.prepareForAccountSwitch() }) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text(quota.isPreparingSwitch ? "清理中" : "切号")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(IslandTheme.amber)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(IslandTheme.amber.opacity(0.14))
                                    .overlay(Capsule().stroke(IslandTheme.amber.opacity(0.30), lineWidth: 0.5))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(quota.isPreparingSwitch)
                        .help("检测并关闭残留的 agy CLI 进程，同时暂停后台自动刷新 5 分钟，方便你安全手动切换账号")

                        Button(action: { quota.refresh(force: true) }) {
                            HStack(spacing: 3.5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9, weight: .semibold))
                                    .rotationEffect(.degrees(quota.isLoading ? 360 : 0))
                                    .animation(
                                        quota.isLoading
                                            ? .linear(duration: 0.75).repeatForever(autoreverses: false)
                                            : .default,
                                        value: quota.isLoading
                                    )
                                Text("刷新")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(.white.opacity(0.84))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                        .disabled(quota.isLoading)
                        .help("通过官方 agy usage --json 立即刷新当前登录账号的额度")
                    }
                }
            }
        }
    }

    // MARK: - SubMode 1: Adaptive Live Read-Only Antigravity Session Viewer (Dynamic AI Logo + Collapsible Steps)
    private var liveSessionViewer: some View {
        let session = monitor.displayedSession
        let transcript = monitor.activeTranscript?.sessionID == session?.id ? monitor.activeTranscript : nil
        let backgroundLog = monitor.activeBackgroundLog?.sessionID == session?.id ? monitor.activeBackgroundLog : nil
        let rawSteps = !(transcript?.steps.isEmpty ?? true) ? (transcript?.steps ?? []) : (session?.steps ?? [])
        let effectiveSteps: [AgyStepItem] = {
            guard session?.status == .completed else { return rawSteps }
            return rawSteps.map { step in
                step.isInProgress ? AgyStepItem(title: step.title, status: "done") : step
            }
        }()
        let stateColor = colorForState(session?.status ?? .idle)
        let activeModelName: String? = {
            if let tm = transcript?.latestModel, !tm.isEmpty { return tm }
            if let sm = session?.model, !sm.isEmpty { return sm }
            return nil
        }()
        let activeBrand = AIBrand.resolve(modelName: activeModelName, source: session?.source)
        let brandLogo = BrandLogoLoader.logo(for: activeBrand)

        return Group {
            if let session {
                let focusText: String = {
                    if !session.focus.isEmpty { return session.focus }
                    if let f = transcript?.latestFocus, !f.isEmpty { return f }
                    return session.title.isEmpty ? "等待任务更新…" : session.title
                }()

                if isStepsSidebarCollapsed {
                    // FULL-WIDTH READING MODE: Slim top summary/progress strip + 100% full-width conversation with AI logo backdrop
                    VStack(spacing: 7) {
                        compactSessionHeaderBar(
                            session: session,
                            transcript: transcript,
                            effectiveSteps: effectiveSteps,
                            focusText: focusText,
                            stateColor: stateColor,
                            activeBrand: activeBrand,
                            brandLogo: brandLogo
                        )

                        sessionConversationPanel(
                            session: session,
                            transcript: transcript,
                            backgroundLog: backgroundLog,
                            activeBrand: activeBrand,
                            brandLogo: brandLogo
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // ADAPTIVE 2-COLUMN MODE: Compact 168pt (no steps) / 192pt (with steps) left sidebar + spacious right conversation
                    let leftWidth: CGFloat = effectiveSteps.isEmpty ? 168 : 192
                    HStack(alignment: .top, spacing: 9) {
                        // LEFT COLUMN: Dynamic AI Brand Logo + Status + Adaptive Steps Checklist + Session Switcher
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                // Dynamic Official AI Logo (Gemini / Claude) with live status badge
                                ZStack(alignment: .bottomTrailing) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(activeBrand.accentColor.opacity(0.16))
                                            .frame(width: 22, height: 22)
                                        if let brandLogo {
                                            Image(nsImage: brandLogo)
                                                .resizable()
                                                .interpolation(.high)
                                                .aspectRatio(contentMode: .fit)
                                                .frame(width: 14, height: 14)
                                        } else {
                                            Circle()
                                                .fill(stateColor)
                                                .frame(width: 8, height: 8)
                                        }
                                    }

                                    Circle()
                                        .fill(stateColor)
                                        .frame(width: 6.5, height: 6.5)
                                        .overlay(Circle().stroke(Color.black, lineWidth: 1))
                                        .offset(x: 2, y: 2)
                                }

                                VStack(alignment: .leading, spacing: 0.5) {
                                    HStack(spacing: 4) {
                                        Text(session.effectiveStatusLabel)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(stateColor)
                                            .lineLimit(1)

                                        Spacer(minLength: 2)

                                        if session.status == .running || session.status == .needsApproval {
                                            Button(action: { monitor.dismissActiveSessionState(session.id) }) {
                                                Image(systemName: "stop.circle")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.45))
                                            }
                                            .buttonStyle(.plain)
                                            .help("手动结束当前进行中状态（如已撤回对话）")
                                        }

                                        sessionTimeLabel(session: session)
                                    }

                                    let modelBadge: String = {
                                        if let badge = transcript?.formattedModelBadge, !badge.isEmpty { return badge }
                                        return AgyTranscriptSnapshot.humanizeModelName(session.model)
                                    }()
                                    Text(modelBadge.isEmpty ? session.workspace : "\(session.workspace) · \(modelBadge)")
                                        .font(.system(size: 9.2, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.64))
                                        .lineLimit(1)
                                }
                            }

                            // Current live focus
                            Text(focusText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(session.status == .needsApproval ? Color(red: 1.0, green: 0.80, blue: 0.35) : .white.opacity(0.92))
                                .lineLimit(2)

                            // Token, Cache Hit Ratio & Tool micro metadata
                            HStack(spacing: 4) {
                                if let tok = transcript?.formattedTokens, !tok.isEmpty {
                                    let highCtx = transcript?.isHighContext == true
                                    HStack(spacing: 3) {
                                        Text(tok)
                                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(highCtx ? IslandTheme.amber : .white.opacity(0.58))
                                        if let cachePct = transcript?.cacheHitPercent {
                                            Text("缓存\(cachePct)%")
                                                .font(.system(size: 8, weight: .semibold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(IslandTheme.greenBright.opacity(0.88))
                                        }
                                    }
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule().fill(highCtx ? IslandTheme.amber.opacity(0.14) : Color.white.opacity(0.065))
                                    )
                                    .help(transcript?.tokenBreakdownTooltip ?? "")
                                }
                                if !session.lastTool.isEmpty {
                                    Text(session.lastTool)
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.48))
                                        .lineLimit(1)
                                }
                            }

                            // Steps progress bar + ascending checklist
                            if !effectiveSteps.isEmpty {
                                let doneCount = effectiveSteps.filter(\.isDone).count
                                let ratio = Double(doneCount) / Double(effectiveSteps.count)

                                Rectangle()
                                    .fill(Color.white.opacity(0.07))
                                    .frame(height: 0.6)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        GeometryReader { proxy in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.white.opacity(0.09))
                                                Capsule()
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [activeBrand.accentColor, stateColor],
                                                            startPoint: .leading,
                                                            endPoint: .trailing
                                                        )
                                                    )
                                                    .frame(width: max(6, proxy.size.width * ratio))
                                                    .animation(.easeOut(duration: 0.3), value: ratio)
                                            }
                                        }
                                        .frame(height: 4)

                                        Text("\(doneCount)/\(effectiveSteps.count)")
                                            .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.72))
                                    }

                                    ScrollViewReader { stepProxy in
                                        ScrollView(.vertical, showsIndicators: false) {
                                            VStack(alignment: .leading, spacing: 3.5) {
                                                ForEach(Array(effectiveSteps.enumerated()), id: \.offset) { index, step in
                                                    HStack(alignment: .top, spacing: 4.5) {
                                                        Image(systemName: stepIcon(step))
                                                            .font(.system(size: 8.5, weight: .semibold))
                                                            .foregroundStyle(stepColor(step))
                                                            .padding(.top, 1.5)
                                                        Text("\(index + 1). \(step.title)")
                                                            .font(.system(size: 9.8, weight: step.isInProgress ? .semibold : .regular))
                                                            .foregroundStyle(step.isInProgress ? .white : (step.isDone ? .white.opacity(0.58) : .white.opacity(0.42)))
                                                            .lineLimit(2)
                                                    }
                                                    .id(index)
                                                }
                                            }
                                        }
                                        .onAppear {
                                            if let activeIdx = effectiveSteps.firstIndex(where: \.isInProgress) {
                                                stepProxy.scrollTo(activeIdx, anchor: .center)
                                            }
                                        }
                                        .onChange(of: effectiveSteps) { _, updated in
                                            if let activeIdx = updated.firstIndex(where: \.isInProgress) {
                                                withAnimation(.easeOut(duration: 0.2)) {
                                                    stepProxy.scrollTo(activeIdx, anchor: .center)
                                                }
                                            }
                                        }
                                    }
                                }
                                .frame(maxHeight: .infinity)
                            } else {
                                Spacer(minLength: 0)
                            }

                            // Compact multi-session selector at bottom of left column
                            if monitor.sessions.count > 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.07))
                                    .frame(height: 0.6)

                                VStack(alignment: .leading, spacing: 3.5) {
                                    if monitor.activeSessionCount > 1 {
                                        HStack(spacing: 4) {
                                            Circle()
                                                .fill(IslandTheme.blue)
                                                .frame(width: 5, height: 5)
                                            Text("\(monitor.activeSessionCount) 并行 · 切换")
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .foregroundStyle(IslandTheme.blue.opacity(0.92))
                                        }
                                    }

                                    WheelFriendlyHorizontalScrollView {
                                        HStack(spacing: 4) {
                                            ForEach(monitor.sessions.prefix(8)) { item in
                                                let selected = item.id == session.id
                                                let dot = colorForState(item.status)
                                                let isLive = item.status == .running || item.status == .needsApproval
                                                let itemBrand = AIBrand.resolve(modelName: item.model, source: item.source)
                                                Button(action: { monitor.selectSession(item.id) }) {
                                                    HStack(spacing: 3.5) {
                                                        Circle()
                                                            .fill(dot)
                                                            .frame(width: 5, height: 5)
                                                        if let itemLogo = BrandLogoLoader.logo(for: itemBrand) {
                                                            Image(nsImage: itemLogo)
                                                                .resizable()
                                                                .interpolation(.high)
                                                                .aspectRatio(contentMode: .fit)
                                                                .frame(width: 9, height: 9)
                                                                .opacity(selected ? 0.95 : 0.72)
                                                        }
                                                        Text(item.title.isEmpty ? item.workspace : item.title)
                                                            .font(.system(size: 9, weight: selected ? .semibold : .regular))
                                                            .foregroundStyle(selected ? .white : .white.opacity(isLive ? 0.78 : 0.55))
                                                            .lineLimit(1)
                                                            .frame(maxWidth: 78, alignment: .leading)
                                                    }
                                                    .padding(.horizontal, 6.5)
                                                    .padding(.vertical, 3)
                                                    .background(
                                                        Capsule()
                                                            .fill(selected ? Color.white.opacity(0.14) : (isLive ? dot.opacity(0.12) : Color.white.opacity(0.05)))
                                                            .overlay(
                                                                Capsule().stroke(selected ? dot.opacity(0.55) : (isLive ? dot.opacity(0.28) : Color.clear), lineWidth: 0.6)
                                                            )
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                                .help("\(item.providerDisplayName) · \(item.title.isEmpty ? item.workspace : item.title)")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 9)
                        .frame(width: leftWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [activeBrand.accentColor.opacity(0.10), Color.white.opacity(0.035)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(activeBrand.accentColor.opacity(0.24), lineWidth: 0.7)
                                )
                        )

                        // RIGHT COLUMN: Latest Thinking + Reversed Conversation Timeline with Dynamic AI Logo Background
                        sessionConversationPanel(
                            session: session,
                            transcript: transcript,
                            backgroundLog: backgroundLog,
                            activeBrand: activeBrand,
                            brandLogo: brandLogo
                        )
                    }
                }
            } else {
                VStack(spacing: 9) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 24))
                        .foregroundStyle(Color(red: 0.56, green: 0.54, blue: 1.0).opacity(0.7))
                    Text(monitor.isHookConfigured ? "已接入 Antigravity 官方 Hook" : "尚未配置 Antigravity 实时同步 Hook")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    Text(
                        monitor.isHookConfigured
                            ? "桌面端或 CLI 运行任务时，这里会实时展示进度、步骤清单、思考过程与对话记录"
                            : "一键注册只读观察脚本到 ~/.gemini/config/hooks.json，即可开启刘海动效与任务进度同步"
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                    if !monitor.isHookConfigured {
                        Button(action: { monitor.installHook() }) {
                            HStack(spacing: 5) {
                                Image(systemName: "bolt.badge.checkmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("一键启用实时同步 Hook")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.45, green: 0.44, blue: 1.0), Color(red: 0.24, green: 0.72, blue: 1.0)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                )
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func sessionTimeLabel(session: AgySessionStatus) -> some View {
        if session.status == .running {
            TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                let turnStart = monitor.effectiveTurnStartedAt(for: session)
                let sec = max(0, Int(ctx.date.timeIntervalSince1970 - turnStart))
                if sec < 36000 {
                    Text(String(format: "%02d:%02d", sec / 60, sec % 60))
                        .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(IslandTheme.blue.opacity(0.85))
                        .contentTransition(.numericText())
                } else {
                    Text(session.relativeUpdatedText)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
        } else {
            Text(session.relativeUpdatedText)
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.white.opacity(0.42))
        }
    }

    private func compactSessionHeaderBar(
        session: AgySessionStatus,
        transcript: AgyTranscriptSnapshot?,
        effectiveSteps: [AgyStepItem],
        focusText: String,
        stateColor: Color,
        activeBrand: AIBrand,
        brandLogo: NSImage?
    ) -> some View {
        let doneCount = effectiveSteps.filter(\.isDone).count
        let activeStepTitle = effectiveSteps.first(where: \.isInProgress)?.title ?? effectiveSteps.last?.title

        return HStack(spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                if let brandLogo {
                    Image(nsImage: brandLogo)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 15, height: 15)
                } else {
                    Circle().fill(stateColor).frame(width: 8, height: 8)
                }
                Circle()
                    .fill(stateColor)
                    .frame(width: 5.5, height: 5.5)
                    .overlay(Circle().stroke(Color.black, lineWidth: 0.9))
                    .offset(x: 2, y: 2)
            }

            Text(session.effectiveStatusLabel)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(stateColor)
                .lineLimit(1)

            Text("· \(session.workspace)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.74))
                .lineLimit(1)

            if !effectiveSteps.isEmpty {
                Button(action: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        isStepsSidebarCollapsed = false
                    }
                }) {
                    HStack(spacing: 4) {
                        Text("\(doneCount)/\(effectiveSteps.count) 步")
                            .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(activeBrand.accentColor)
                        if let activeStepTitle, !activeStepTitle.isEmpty {
                            Text(activeStepTitle)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(activeBrand.accentColor.opacity(0.14))
                            .overlay(Capsule().stroke(activeBrand.accentColor.opacity(0.28), lineWidth: 0.5))
                    )
                }
                .buttonStyle(.plain)
                .help("点击展开完整步骤清单")
            } else {
                Text(focusText)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if let tok = transcript?.formattedTokens, !tok.isEmpty {
                let cacheSuffix = transcript?.cacheHitPercent.map { " · 缓存\($0)%" } ?? ""
                Text(tok + cacheSuffix)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(transcript?.isHighContext == true ? IslandTheme.amber : .white.opacity(0.48))
                    .help(transcript?.tokenBreakdownTooltip ?? "")
            }

            sessionTimeLabel(session: session)

            if monitor.sessions.count > 1 {
                Menu {
                    ForEach(monitor.sessions.prefix(8)) { item in
                        Button(action: { monitor.selectSession(item.id) }) {
                            Text((item.id == session.id ? "✓ " : "") + "[\(item.providerDisplayName)] " + (item.title.isEmpty ? item.workspace : item.title))
                        }
                    }
                } label: {
                    HStack(spacing: 2.5) {
                        Text("\(monitor.sessions.count) 会话")
                            .font(.system(size: 9, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.09)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(activeBrand.accentColor.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(activeBrand.accentColor.opacity(0.22), lineWidth: 0.6)
                )
        )
    }

    private func sessionConversationPanel(
        session: AgySessionStatus,
        transcript: AgyTranscriptSnapshot?,
        backgroundLog: AgyBackgroundTaskLog?,
        activeBrand: AIBrand,
        brandLogo: NSImage?
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 7) {
                // Live Background Command Output Tail (pure read-only tail of tasks/task-*.log)
                if let bgLog = backgroundLog {
                    let isLiveLog = session.isWaitingBackground || bgLog.isRecentlyActive
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isLiveLog ? IslandTheme.greenBright : IslandTheme.blue)
                                .frame(width: 5.5, height: 5.5)
                            Text(isLiveLog ? "后台命令实时输出" : "最近后台日志")
                                .font(.system(size: 9.8, weight: .semibold))
                                .foregroundStyle(isLiveLog ? IslandTheme.greenBright : .white.opacity(0.75))
                            Text(bgLog.fileName)
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                                .lineLimit(1)
                            Spacer()
                            Button(action: { NSWorkspace.shared.open(bgLog.logURL) }) {
                                Text("打开")
                                    .font(.system(size: 8.8, weight: .semibold))
                                    .foregroundStyle(IslandTheme.blue)
                            }
                            .buttonStyle(.plain)
                            .help("打开完整后台任务日志文件")

                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    isTaskLogCollapsed.toggle()
                                }
                            }) {
                                Image(systemName: isTaskLogCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .buttonStyle(.plain)
                        }

                        if !isTaskLogCollapsed {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(bgLog.tailLines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 9.2, design: .monospaced))
                                        .foregroundStyle(
                                            line.localizedCaseInsensitiveContains("error:") || line.localizedCaseInsensitiveContains("failed")
                                                ? Color(red: 1.0, green: 0.56, blue: 0.56)
                                                : Color(red: 0.78, green: 0.92, blue: 0.86).opacity(0.88)
                                        )
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.62))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke((isLiveLog ? IslandTheme.green : IslandTheme.blue).opacity(0.32), lineWidth: 0.65)
                            )
                    )
                }

                // Current-Turn Changed Files Strip (click to open, Option-click to reveal in Finder)
                let mergedChangedFiles: [AgyChangedFile] = {
                    if let tFiles = transcript?.changedFiles, !tFiles.isEmpty {
                        return tFiles
                    }
                    if let sFiles = session.changedFiles, !sFiles.isEmpty {
                        return sFiles
                    }
                    return []
                }()
                if !mergedChangedFiles.isEmpty {
                    let files = mergedChangedFiles
                    HStack(spacing: 5) {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.badge.gearshape")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(IslandTheme.blue)
                            Text("本轮改动 \(files.count)")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.68))
                        }

                        WheelFriendlyHorizontalScrollView {
                            HStack(spacing: 4) {
                                ForEach(files) { file in
                                    Button(action: {
                                        if NSEvent.modifierFlags.contains(.option) {
                                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                                        } else {
                                            NSWorkspace.shared.open(file.url)
                                        }
                                    }) {
                                        HStack(spacing: 3) {
                                            Circle()
                                                .fill(file.isCreated ? IslandTheme.greenBright : IslandTheme.blue)
                                                .frame(width: 4.5, height: 4.5)
                                            Text(file.fileName)
                                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.84))
                                                .lineLimit(1)
                                            if file.editCount > 1 {
                                                Text("×\(file.editCount)")
                                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white.opacity(0.45))
                                            }
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule()
                                                .fill(Color.black.opacity(0.48))
                                                .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.5))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help("\(file.path)\n点击打开 · 按住 ⌥ 点击在 Finder 中显示")
                                }
                            }
                            .padding(.trailing, 12)
                        }
                        .mask(
                            HStack(spacing: 0) {
                                Rectangle().fill(Color.black)
                                LinearGradient(
                                    colors: [Color.black, Color.clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 14)
                            }
                        )
                    }
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.black.opacity(0.44))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                            )
                    )
                }

                if let thinking = transcript?.latestThinking, !thinking.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isThinkingExpanded.toggle()
                            }
                        }) {
                            HStack(spacing: 5) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.68, green: 0.56, blue: 1.0))
                                Text("最新思考过程")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.78, green: 0.70, blue: 1.0))

                                Spacer()

                                HStack(spacing: 3) {
                                    Text(isThinkingExpanded ? "收起" : "展开")
                                        .font(.system(size: 9.5, weight: .medium))
                                    Image(systemName: isThinkingExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                .foregroundStyle(.white.opacity(0.52))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isThinkingExpanded {
                            ScrollView(.vertical, showsIndicators: true) {
                                Text(thinking)
                                    .font(.system(size: 10.5))
                                    .lineSpacing(2)
                                    .foregroundStyle(.white.opacity(0.80))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxHeight: 92)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.black.opacity(0.54))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(Color(red: 0.58, green: 0.48, blue: 1.0).opacity(0.28), lineWidth: 0.6)
                            )
                    )
                }

                if let entries = transcript?.entries, !entries.isEmpty {
                    ForEach(entries.reversed()) { entry in
                        TranscriptTimelineRow(
                            entry: entry,
                            brand: activeBrand,
                            brandLogo: brandLogo,
                            isCopied: monitor.copiedEntryID == entry.id,
                            onCopy: { monitor.copyText(entry.text, entryID: entry.id) }
                        )
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.32))
                        Text("等待该会话写入最新进度与对话记录…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                    )
                }
            }
            .padding(7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                LinearGradient(
                    colors: [activeBrand.accentColor.opacity(0.06), Color.white.opacity(0.02)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let brandLogo {
                    Image(nsImage: brandLogo)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 162, height: 162)
                        .opacity(activeBrand == .gemini ? 0.16 : 0.15)
                        .offset(x: 48, y: 28)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(activeBrand.accentColor.opacity(0.16), lineWidth: 0.6)
            )
        }
    }

    // MARK: - SubMode 3: Official Compliant Model Quota (`agy usage --json`)
    private var quotaOverviewSection: some View {
        TimelineView(.periodic(from: .now, by: 30.0)) { ctx in
            VStack(spacing: 7) {
                if let notice = quota.switchNotice {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(IslandTheme.greenBright)
                        Text(notice)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button(action: { quota.dismissSwitchNotice() }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(IslandTheme.green.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(IslandTheme.greenBright.opacity(0.32), lineWidth: 0.6)
                            )
                    )
                }

                if let error = quota.errorMessage, !quota.groups.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(IslandTheme.amber)
                        Text("上次刷新失败（展示缓存）：\(error)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                        Spacer()
                        Button(action: { quota.refresh(force: true) }) {
                            Text("重试")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(IslandTheme.blue)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(IslandTheme.amber.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(IslandTheme.amber.opacity(0.28), lineWidth: 0.6)
                            )
                    )
                }

                if let error = quota.errorMessage, quota.groups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22))
                            .foregroundStyle(Color(red: 1.0, green: 0.74, blue: 0.24))
                        Text(error)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        Button(action: { quota.refresh(force: true) }) {
                            Text("重新查询")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.white.opacity(0.035))
                    )
                } else if quota.groups.isEmpty {
                    VStack(spacing: 8) {
                        if quota.isLoading || quota.autoRefreshEnabled {
                            ProgressView()
                                .scaleEffect(0.7)
                            Text("正在通过官方 agy usage --json 查询当前账号额度…")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                        } else {
                            Image(systemName: "pause.circle")
                                .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.45))
                            Text("已开启「仅手动刷新」模式（切换多账号时不会后台轮询）")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.66))
                            Button(action: { quota.refresh(force: true) }) {
                                Text("立即查询当前账号额度")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color.white.opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.white.opacity(0.035))
                    )
                } else if quota.groups.count <= 2 {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(quota.groups) { group in
                            quotaGroupCard(group, now: ctx.date)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(quota.groups) { group in
                                quotaGroupCard(group, now: ctx.date)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Bottom auto-refresh & alert toggles + rules hint bar
                HStack(spacing: 6) {
                    Button(action: { quota.autoRefreshEnabled.toggle() }) {
                        HStack(spacing: 4) {
                            Image(systemName: quota.autoRefreshEnabled ? "arrow.triangle.2.circlepath" : "pause.circle")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(quota.autoRefreshEnabled ? IslandTheme.blue : IslandTheme.amber)
                            Text(quota.autoRefreshEnabled ? "自动刷新已开" : "仅手动刷新")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(quota.autoRefreshEnabled ? .white.opacity(0.84) : IslandTheme.amber)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(quota.autoRefreshEnabled ? IslandTheme.blue.opacity(0.16) : IslandTheme.amber.opacity(0.14))
                                .overlay(
                                    Capsule()
                                        .stroke(quota.autoRefreshEnabled ? IslandTheme.blue.opacity(0.32) : IslandTheme.amber.opacity(0.32), lineWidth: 0.5)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("关闭后停止后台自动调用 agy usage，仅在手动点击「刷新」时查询，避免多账号切换时触发 CLI 自动续期")

                    Button(action: { quota.alertsEnabled.toggle() }) {
                        HStack(spacing: 4) {
                            Image(systemName: quota.alertsEnabled ? "bell.badge.fill" : "bell.slash")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(quota.alertsEnabled ? IslandTheme.greenBright : .white.opacity(0.42))
                            Text(quota.alertsEnabled ? "提醒已开" : "提醒已关")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(quota.alertsEnabled ? .white.opacity(0.84) : .white.opacity(0.45))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(quota.alertsEnabled ? IslandTheme.green.opacity(0.16) : Color.white.opacity(0.06))
                                .overlay(
                                    Capsule()
                                        .stroke(quota.alertsEnabled ? IslandTheme.green.opacity(0.32) : Color.clear, lineWidth: 0.5)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("开启后：5h 与周额度降至 50% / 20% / 10% / 0%、重置前（5h≤1h / 周≤6h）及恢复满额时自动弹窗提醒")

                    Text(quota.autoRefreshEnabled ? "50% · 20% · 10% · 耗尽与重置提醒" : "已停后台轮询 · 切号不触发 CLI 续期")
                        .font(.system(size: 8.8))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func quotaGroupCard(_ group: AgyQuotaGroup, now: Date) -> some View {
        let isGemini = group.isGeminiGroup
        let brandLogo = BrandLogoLoader.logo(for: isGemini ? .gemini : .claude)
        let cardAccent = isGemini
            ? Color(red: 0.36, green: 0.72, blue: 1.0)
            : Color(red: 0.85, green: 0.47, blue: 0.34)
        let statusTone = quotaColor(percent: group.lowestRemainingPercent)

        return VStack(alignment: .leading, spacing: 8) {
            // Card header
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(cardAccent.opacity(0.16))
                        .frame(width: 20, height: 20)
                    if let brandLogo {
                        Image(nsImage: brandLogo)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 13, height: 13)
                    } else {
                        Image(systemName: isGemini ? "sparkles" : "cpu")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(cardAccent)
                    }
                }

                Text(group.shortTitle)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(statusTone)
                        .frame(width: 5, height: 5)
                    Text(group.statusLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(statusTone)
                }
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(statusTone.opacity(0.14))
                        .overlay(Capsule().stroke(statusTone.opacity(0.28), lineWidth: 0.5))
                )
            }

            // Quota buckets (5h window + Weekly limit)
            VStack(spacing: 8) {
                ForEach(group.orderedBuckets) { bucket in
                    quotaBucketRow(bucket, now: now)
                }
            }

            Spacer(minLength: 0)

                // Compact model chips (mouse-wheel horizontal scroll + smooth right-edge fade mask)
                if !group.modelNames.isEmpty {
                    WheelFriendlyHorizontalScrollView {
                        HStack(spacing: 4) {
                            ForEach(group.modelNames, id: \.self) { model in
                                Text(model)
                                    .font(.system(size: 8.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(Color.black.opacity(0.45))
                                            .overlay(Capsule().stroke(Color.white.opacity(0.11), lineWidth: 0.5))
                                    )
                            }
                        }
                        .padding(.trailing, 14)
                    }
                    .mask(
                        HStack(spacing: 0) {
                            Rectangle().fill(Color.black)
                            LinearGradient(
                                colors: [Color.black, Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 18)
                        }
                    )
                    .help("包含模型：\(group.modelNames.joined(separator: "、"))")
                }
        }
        .padding(10.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                LinearGradient(
                    colors: [cardAccent.opacity(0.11), Color.white.opacity(0.025)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let brandLogo {
                    Image(nsImage: brandLogo)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 152, height: 152)
                        .opacity(isGemini ? 0.24 : 0.22)
                        .offset(x: 42, y: 36)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(cardAccent.opacity(0.24), lineWidth: 0.7)
            )
        }
    }

    private func quotaBucketRow(_ bucket: AgyQuotaBucket, now: Date) -> some View {
        let clamped = min(max(bucket.remainingFraction, 0), 1)
        let barColor = quotaColor(percent: bucket.remainingPercent)
        let exactClock = bucket.exactResetClockText(relativeTo: now)
        let countdown = bucket.resetCountdownText(relativeTo: now)

        return HStack(spacing: 9) {
            // Mini circular gauge
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(
                        AngularGradient(
                            colors: [barColor.opacity(0.65), barColor],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: clamped)

                Image(systemName: bucket.iconName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(barColor.opacity(0.92))
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(bucket.windowTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))

                    Spacer()

                    if bucket.usedPercent > 0 {
                        Text("已用 \(bucket.usedPercent)%")
                            .font(.system(size: 8.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.38))
                    }

                    Text("\(bucket.remainingPercent)%")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(barColor)
                        .contentTransition(.numericText())
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.09))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [barColor.opacity(0.72), barColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(bucket.remainingPercent > 0 ? 5 : 0, proxy.size.width * clamped))
                            .animation(.easeOut(duration: 0.35), value: clamped)
                    }
                }
                .frame(height: 5)

                HStack(spacing: 4) {
                    if let exactClock {
                        Text("\(exactClock) 重置")
                            .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.58))
                        Text("·")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.30))
                        Text(countdown)
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(barColor.opacity(0.72))
                        Text(countdown)
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(.white.opacity(0.48))
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.50))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    private func iconForSubMode(_ mode: SubMode) -> String {
        switch mode {
        case .sessions: return "sparkles"
        case .quota: return "gauge.with.dots.needle.67percent"
        }
    }

    private func quotaColor(percent: Int) -> Color {
        if percent >= 50 { return Color(red: 0.24, green: 0.88, blue: 0.58) }
        if percent >= 20 { return Color(red: 1.0, green: 0.74, blue: 0.22) }
        return Color(red: 1.0, green: 0.36, blue: 0.40)
    }

    private func stepIcon(_ step: AgyStepItem) -> String {
        if step.isDone { return "checkmark.circle.fill" }
        if step.isInProgress { return "circle.inset.filled" }
        if step.isFailed { return "xmark.circle.fill" }
        return "circle"
    }

    private func stepColor(_ step: AgyStepItem) -> Color {
        if step.isDone { return Color(red: 0.22, green: 0.85, blue: 0.56) }
        if step.isInProgress { return Color(red: 0.42, green: 0.78, blue: 1.0) }
        if step.isFailed { return Color(red: 1.0, green: 0.34, blue: 0.38) }
        return Color.white.opacity(0.32)
    }

    private func colorForState(_ status: AgySessionState) -> Color {
        switch status {
        case .running: return Color(red: 0.42, green: 0.76, blue: 1.0)
        case .needsApproval, .warning: return Color(red: 1.0, green: 0.73, blue: 0.22)
        case .completed: return Color(red: 0.22, green: 0.85, blue: 0.56)
        case .error: return Color(red: 1.0, green: 0.34, blue: 0.38)
        case .canceled, .idle: return Color.white.opacity(0.45)
        }
    }
}

// MARK: - Read-Only Transcript Timeline Row
private struct TranscriptTimelineRow: View {
    let entry: AgyTranscriptEntry
    let brand: AIBrand
    let brandLogo: NSImage?
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isHovered = false
    @State private var isExpanded = false

    var body: some View {
        switch entry.kind {
        case .user:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "person.fill")
                    .font(.system(size: 8.5))
                    .foregroundStyle(Color(red: 0.55, green: 0.76, blue: 1.0))
                    .padding(.top, 2)

                Text(entry.text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !entry.timeLabel.isEmpty {
                    Text(entry.timeLabel)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.white.opacity(0.32))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.20, green: 0.32, blue: 0.72).opacity(0.32))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(red: 0.42, green: 0.62, blue: 1.0).opacity(0.18), lineWidth: 0.5)
                    )
            )

        case .tools:
            HStack(spacing: 5) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.48))

                Text(entry.text)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !entry.timeLabel.isEmpty {
                    Text(entry.timeLabel)
                        .font(.system(size: 8.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.32))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.44))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                    )
            )

        case .assistant, .thinking:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if let brandLogo {
                        Image(nsImage: brandLogo)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(brand.accentColor)
                    }
                    Text("\(brand.displayName) 回复")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                    Spacer()
                    Button(action: onCopy) {
                        HStack(spacing: 2) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 8.5))
                            Text(isCopied ? "已复制" : "复制")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(isCopied ? Color(red: 0.28, green: 0.90, blue: 0.56) : .white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovered || isCopied ? 1 : 0.35)
                }

                let isLong = entry.text.count > 180 || entry.text.contains("\n") || entry.text.contains("```")

                if isExpanded {
                    MarkdownRichContentView(text: entry.text, fontSize: 10.5)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.vertical, showsIndicators: isLong) {
                        MarkdownRichContentView(text: entry.text, fontSize: 10.5)
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: isLong ? 156 : 104)
                    .clipped()
                }

                if isLong {
                    HStack {
                        Spacer()
                        Button(action: { isExpanded.toggle() }) {
                            Text(isExpanded ? "收起高度" : "展开全文")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Color(red: 0.48, green: 0.80, blue: 1.0).opacity(0.85))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.52))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.09), lineWidth: 0.5)
                    )
            )
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Lightweight Native Markdown + Fenced Code Block Renderer (Cached for 120fps scrolling)
private final class MarkdownSegmentCacheBox: NSObject {
    let segments: [MarkdownRichContentView.Segment]
    init(_ segments: [MarkdownRichContentView.Segment]) {
        self.segments = segments
    }
}

@MainActor
private enum MarkdownParseCache {
    private static let segmentCache: NSCache<NSString, MarkdownSegmentCacheBox> = {
        let c = NSCache<NSString, MarkdownSegmentCacheBox>()
        c.countLimit = 64
        return c
    }()

    private static let attrCache: NSCache<NSString, NSAttributedString> = {
        let c = NSCache<NSString, NSAttributedString>()
        c.countLimit = 128
        return c
    }()

    static func segments(for text: String) -> [MarkdownRichContentView.Segment] {
        let key = text as NSString
        if let hit = segmentCache.object(forKey: key) {
            return hit.segments
        }
        let parsed = MarkdownRichContentView.parseSegments(text)
        segmentCache.setObject(MarkdownSegmentCacheBox(parsed), forKey: key)
        return parsed
    }

    static func attributedProse(for raw: String) -> AttributedString? {
        let key = raw as NSString
        if let cached = attrCache.object(forKey: key) {
            return AttributedString(cached)
        }
        let normalized = raw
            .components(separatedBy: "\n")
            .map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if let range = line.range(of: #"^\s*#{1,6}\s+"#, options: .regularExpression) {
                    let heading = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    return heading.isEmpty ? "" : "**\(heading)**"
                }
                if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                    return "────────"
                }
                if let range = line.range(of: #"^(\s*)[-*]\s+"#, options: .regularExpression) {
                    let prefixSpaces = line[range].prefix(while: { $0 == " " || $0 == "\t" })
                    let body = line[range.upperBound...]
                    return "\(prefixSpaces)• \(body)"
                }
                if let range = line.range(of: #"^\s*>\s?"#, options: .regularExpression) {
                    let body = line[range.upperBound...]
                    return "▎ \(body)"
                }
                return line
            }
            .joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attr = try? AttributedString(markdown: normalized, options: options) {
            if let nsAttr = try? NSAttributedString(attr, including: \.foundation) {
                attrCache.setObject(nsAttr, forKey: key)
            }
            return attr
        }
        return nil
    }
}

struct MarkdownRichContentView: View {
    enum Segment: Identifiable {
        case prose(id: Int, content: String)
        case code(id: Int, language: String, content: String)

        var id: Int {
            switch self {
            case .prose(let id, _), .code(let id, _, _): return id
            }
        }
    }

    let text: String
    let fontSize: CGFloat

    private var segments: [Segment] {
        MarkdownParseCache.segments(for: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(segments) { segment in
                switch segment {
                case .prose(_, let content):
                    proseText(content)
                case .code(_, let lang, let code):
                    MarkdownCodeBlockCard(language: lang, code: code, fontSize: max(9.5, fontSize - 0.5))
                }
            }
        }
    }

    private func proseText(_ raw: String) -> some View {
        if let attr = MarkdownParseCache.attributedProse(for: raw) {
            return Text(attr)
                .font(.system(size: fontSize))
                .lineSpacing(2.2)
                .foregroundStyle(.white.opacity(0.88))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        return Text(raw)
            .font(.system(size: fontSize))
            .lineSpacing(2.2)
            .foregroundStyle(.white.opacity(0.88))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func parseSegments(_ input: String) -> [Segment] {
        var result: [Segment] = []
        let lines = input.components(separatedBy: "\n")
        var inCode = false
        var codeLang = ""
        var buffer: [String] = []
        var nextID = 0

        func flushBuffer() {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll()
            guard !joined.isEmpty else { return }
            if inCode {
                result.append(.code(id: nextID, language: codeLang, content: joined))
            } else {
                result.append(.prose(id: nextID, content: joined))
            }
            nextID += 1
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if !inCode {
                    flushBuffer()
                    inCode = true
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                } else {
                    flushBuffer()
                    inCode = false
                    codeLang = ""
                }
            } else {
                buffer.append(line)
            }
        }
        flushBuffer()
        return result
    }
}

private struct MarkdownCodeBlockCard: View {
    let language: String
    let code: String
    let fontSize: CGFloat

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                Spacer()
                Button(action: copyCode) {
                    HStack(spacing: 2.5) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 8))
                        Text(copied ? "已复制" : "复制代码")
                            .font(.system(size: 8.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? Color(red: 0.28, green: 0.90, blue: 0.56) : .white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }

            WheelFriendlyHorizontalScrollView {
                Text(code)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Color(red: 0.78, green: 0.90, blue: 1.0))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.42))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    private func copyCode() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(code, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

private struct ChatBubbleView: View {
    let message: AgyChatMessage
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 42)
                Text(message.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.36, green: 0.44, blue: 0.98), Color(red: 0.48, green: 0.36, blue: 0.96)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: message.role == .error ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(message.role == .error ? Color(red: 1.0, green: 0.40, blue: 0.42) : Color(red: 0.55, green: 0.65, blue: 1.0))

                        Text(message.role == .error ? "执行错误" : "Antigravity")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.60))

                        Spacer()

                        if !message.text.isEmpty && !message.isStreaming {
                            Button(action: onCopy) {
                                HStack(spacing: 2) {
                                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 8.5))
                                    Text(isCopied ? "已复制" : "复制")
                                        .font(.system(size: 9))
                                }
                                .foregroundStyle(isCopied ? Color(red: 0.28, green: 0.90, blue: 0.56) : .white.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                            .opacity(isHovered || isCopied ? 1 : 0.35)
                        }
                    }

                    if message.role == .error {
                        Text(message.text)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.72))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if message.text.isEmpty && message.isStreaming {
                        Text("…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.92))
                    } else {
                        MarkdownRichContentView(text: message.text, fontSize: 11)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(message.role == .error ? Color(red: 1.0, green: 0.28, blue: 0.32).opacity(0.14) : Color.white.opacity(0.065))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(message.role == .error ? Color(red: 1.0, green: 0.35, blue: 0.38).opacity(0.32) : Color.white.opacity(0.08), lineWidth: 0.6)
                        )
                )
                .onHover { isHovered = $0 }

                Spacer(minLength: 24)
            }
        }
    }
}
