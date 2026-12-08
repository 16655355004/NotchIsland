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
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder

        let tv = ChatComposerTextView()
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
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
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

final class ChatComposerTextView: NSTextView {
    var onMouseDownActivate: (() -> Void)?
    var onSubmit: (() -> Void)?
    var placeholderString: String = ""

    override func mouseDown(with event: NSEvent) {
        onMouseDownActivate?()
        window?.makeFirstResponder(self)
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

// MARK: - Main Antigravity Hub View (Default: Live Desktop Session Viewer + Safe CLI Quick Chat)
struct AntigravityHubView: View {
    enum SubMode: String, CaseIterable {
        case sessions = "实时会话"
        case quickChat = "快捷对话"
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
    @State private var isConfirmingCliInstall: Bool = false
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
            case .quickChat:
                quickChatSection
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
        }
        .onChange(of: chat.pendingDraftPrompt) { _, _ in
            consumePendingDraftIfNeeded()
        }
    }

    private func consumePendingDraftIfNeeded() {
        if let staged = chat.pendingDraftPrompt, !staged.isEmpty {
            let shouldAutoSend = chat.shouldAutoSendPendingPrompt
            subMode = .quickChat
            chat.pendingDraftPrompt = nil
            chat.shouldAutoSendPendingPrompt = false
            if shouldAutoSend && chat.isCliAvailable && !chat.isStreaming {
                draftPrompt = ""
                chat.sendPrompt(staged)
            } else {
                draftPrompt = staged
            }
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
    private var subModeHeaderBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(SubMode.allCases, id: \.self) { mode in
                    let selected = subMode == mode
                    Button(action: {
                        withAnimation(IslandMotion.tabSwitch) {
                            subMode = mode
                        }
                        if mode != .quickChat {
                            onEditingEnded()
                        }
                        if mode == .sessions {
                            monitor.refreshSelectedTranscript(force: true)
                        } else if mode == .quota {
                            quota.refreshIfStale()
                        }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: iconForSubMode(mode))
                                .font(.system(size: 9.5, weight: .semibold))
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
                    }

                    Button(action: { monitor.focusAntigravityApp() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 9, weight: .semibold))
                            Text("切回窗口")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.82))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                }
            } else if subMode == .quickChat {
                HStack(spacing: 5) {
                    Menu {
                        if !chat.recentWorkspaces.isEmpty {
                            Section("最近工作目录") {
                                ForEach(chat.recentWorkspaces, id: \.self) { url in
                                    Button(action: { chat.selectWorkingDirectory(url) }) {
                                        let isCurrent = url.standardizedFileURL == chat.workingDirectory.standardizedFileURL
                                        Text((isCurrent ? "✓ " : "") + url.lastPathComponent)
                                    }
                                }
                            }
                            Divider()
                        }
                        Button("选择其他文件夹…") {
                            chat.pickWorkingDirectory()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "folder")
                                .font(.system(size: 8.5))
                            Text(chat.workspaceDisplayName)
                                .font(.system(size: 9.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7.5, weight: .semibold))
                                .opacity(0.6)
                        }
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("当前工作目录：\(chat.workingDirectory.path)")

                    if !chat.messages.isEmpty {
                        Button(action: { chat.newConversation() }) {
                            Text("新对话")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.09)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Text(quota.isLoading ? "查询中…" : quota.relativeUpdatedText)
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))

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
                        .foregroundStyle(.white.opacity(0.82))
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

    // MARK: - SubMode 1: Widescreen 2-Column Live Read-Only Antigravity Session Viewer
    private var liveSessionViewer: some View {
        let session = monitor.displayedSession
        let transcript = monitor.activeTranscript?.sessionID == session?.id ? monitor.activeTranscript : nil
        let rawSteps = !(transcript?.steps.isEmpty ?? true) ? (transcript?.steps ?? []) : (session?.steps ?? [])
        let effectiveSteps: [AgyStepItem] = {
            guard session?.status == .completed else { return rawSteps }
            return rawSteps.map { step in
                step.isInProgress ? AgyStepItem(title: step.title, status: "done") : step
            }
        }()
        let stateColor = colorForState(session?.status ?? .idle)

        return Group {
            if let session {
                HStack(alignment: .top, spacing: 10) {
                    // LEFT COLUMN: Status + Progress + Steps Checklist + Session Switcher
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(stateColor)
                                .frame(width: 7.5, height: 7.5)
                                .shadow(color: stateColor.opacity(0.85), radius: 4)

                            Text(session.effectiveStatusLabel)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(stateColor)

                            Text("· \(session.workspace)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)

                            Spacer()

                            if session.status == .running || session.status == .needsApproval {
                                Button(action: { monitor.dismissActiveSessionState(session.id) }) {
                                    Image(systemName: "stop.circle")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .buttonStyle(.plain)
                                .help("手动结束当前进行中状态（如已撤回对话）")
                            }

                            if session.status == .running {
                                TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                                    let turnStart = monitor.effectiveTurnStartedAt(for: session)
                                    let sec = max(0, Int(ctx.date.timeIntervalSince1970 - turnStart))
                                    if sec < 36000 {
                                        Text(String(format: "%02d:%02d", sec / 60, sec % 60))
                                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(IslandTheme.blue.opacity(0.85))
                                            .contentTransition(.numericText())
                                    } else {
                                        Text(session.relativeUpdatedText)
                                            .font(.system(size: 9.5, design: .rounded))
                                            .foregroundStyle(.white.opacity(0.42))
                                    }
                                }
                            } else {
                                Text(session.relativeUpdatedText)
                                    .font(.system(size: 9.5, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.42))
                            }
                        }

                        // Current live focus
                        let focusText: String = {
                            if !session.focus.isEmpty { return session.focus }
                            if let f = transcript?.latestFocus, !f.isEmpty { return f }
                            return session.title.isEmpty ? "等待任务更新…" : session.title
                        }()

                        Text(focusText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(session.status == .needsApproval ? Color(red: 1.0, green: 0.80, blue: 0.35) : .white.opacity(0.92))
                            .lineLimit(2)

                        // Token & model micro metadata
                        HStack(spacing: 5) {
                            if let tok = transcript?.formattedTokens, !tok.isEmpty {
                                Text(tok)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.50))
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.white.opacity(0.06)))
                            }
                            if !session.lastTool.isEmpty {
                                Text(session.lastTool)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.48))
                                    .lineLimit(1)
                            }
                        }

                        // Steps progress bar + checklist
                        if !effectiveSteps.isEmpty {
                            let doneCount = effectiveSteps.filter(\.isDone).count
                            let ratio = Double(doneCount) / Double(effectiveSteps.count)

                            Rectangle()
                                .fill(Color.white.opacity(0.07))
                                .frame(height: 0.6)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 7) {
                                    GeometryReader { proxy in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.white.opacity(0.09))
                                            Capsule()
                                                .fill(
                                                    LinearGradient(
                                                        colors: [Color(red: 0.50, green: 0.44, blue: 1.0), stateColor],
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                                .frame(width: max(6, proxy.size.width * ratio))
                                                .animation(.easeOut(duration: 0.3), value: ratio)
                                        }
                                    }
                                    .frame(height: 4.5)

                                    Text("\(doneCount)/\(effectiveSteps.count) 步")
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.72))
                                }

                                ScrollView(.vertical, showsIndicators: false) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(Array(effectiveSteps.enumerated()).reversed(), id: \.offset) { index, step in
                                            HStack(alignment: .top, spacing: 5) {
                                                Image(systemName: stepIcon(step))
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundStyle(stepColor(step))
                                                    .padding(.top, 1.5)
                                                Text("\(index + 1). \(step.title)")
                                                    .font(.system(size: 10, weight: step.isInProgress ? .semibold : .regular))
                                                    .foregroundStyle(step.isInProgress ? .white : (step.isDone ? .white.opacity(0.58) : .white.opacity(0.42)))
                                                    .lineLimit(2)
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

                            VStack(alignment: .leading, spacing: 4) {
                                if monitor.activeSessionCount > 1 {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(IslandTheme.blue)
                                            .frame(width: 5, height: 5)
                                            .shadow(color: IslandTheme.blue.opacity(0.9), radius: 2.5)
                                        Text("\(monitor.activeSessionCount) 个任务并行中 · 点击切换")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(IslandTheme.blue.opacity(0.92))
                                    }
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 4) {
                                        ForEach(monitor.sessions.prefix(6)) { item in
                                            let selected = item.id == session.id
                                            let dot = colorForState(item.status)
                                            let isLive = item.status == .running || item.status == .needsApproval
                                            Button(action: { monitor.selectSession(item.id) }) {
                                                HStack(spacing: 4) {
                                                    Circle()
                                                        .fill(dot)
                                                        .frame(width: 5.5, height: 5.5)
                                                        .shadow(color: isLive ? dot.opacity(0.9) : .clear, radius: 2.5)
                                                    Text(item.title.isEmpty ? item.workspace : item.title)
                                                        .font(.system(size: 9.5, weight: selected ? .semibold : .regular))
                                                        .foregroundStyle(selected ? .white : .white.opacity(isLive ? 0.78 : 0.55))
                                                        .lineLimit(1)
                                                        .frame(maxWidth: 92, alignment: .leading)
                                                }
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3.5)
                                                .background(
                                                    Capsule()
                                                        .fill(selected ? Color.white.opacity(0.14) : (isLive ? dot.opacity(0.12) : Color.white.opacity(0.05)))
                                                        .overlay(
                                                            Capsule().stroke(selected ? dot.opacity(0.55) : (isLive ? dot.opacity(0.28) : Color.clear), lineWidth: 0.6)
                                                        )
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .frame(width: 226)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [stateColor.opacity(0.11), Color.white.opacity(0.045)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(stateColor.opacity(0.28), lineWidth: 0.75)
                            )
                    )

                    // RIGHT COLUMN: Latest Thinking Process + Conversation Timeline
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 7) {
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
                                        .fill(Color(red: 0.48, green: 0.36, blue: 0.96).opacity(0.13))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(Color(red: 0.58, green: 0.48, blue: 1.0).opacity(0.26), lineWidth: 0.6)
                                        )
                                )
                            }

                            if let entries = transcript?.entries, !entries.isEmpty {
                                ForEach(entries.reversed()) { entry in
                                    TranscriptTimelineRow(
                                        entry: entry,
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
                                        .fill(Color.white.opacity(0.035))
                                )
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    // MARK: - SubMode 2: Official Safe `agy --sandbox` Quick Chat
    private var quickChatSection: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.white.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.07), lineWidth: 0.6)
                    )

                if chat.messages.isEmpty {
                    VStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color(red: 0.28, green: 0.88, blue: 0.60))
                            Text("通过官方 agy CLI 安全沙箱直连对话")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.60))
                        }

                        HStack(spacing: 6) {
                            quickChip("帮我写一个排查端口的命令")
                            quickChip("总结常见 Git 回滚操作")
                        }
                    }
                    .padding(10)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 7) {
                                if chat.isStreaming && !chat.liveStatusText.isEmpty {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .scaleEffect(0.5)
                                            .frame(width: 12, height: 12)
                                        Text(chat.liveStatusText)
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color(red: 0.58, green: 0.72, blue: 1.0).opacity(0.85))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)
                                    .id("quickChatTop")
                                }

                                ForEach(chat.messages.reversed()) { msg in
                                    ChatBubbleView(
                                        message: msg,
                                        isCopied: chat.copiedMessageID == msg.id,
                                        onCopy: { chat.copyMessage(msg) }
                                    )
                                    .id(msg.id)
                                }
                            }
                            .padding(8)
                        }
                        .onChange(of: chat.messages.count) { _, _ in
                            if let newestID = chat.messages.last?.id {
                                proxy.scrollTo(newestID, anchor: .top)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(alignment: .bottom, spacing: 6) {
                MacChatInputField(
                    text: $draftPrompt,
                    placeholder: chat.isCliAvailable ? "向 Antigravity CLI 提问…（回车发送）" : "未检测到 agy CLI",
                    isDisabled: chat.isStreaming || !chat.isCliAvailable,
                    onEditingActivated: onEditingActivated,
                    onEditingEnded: onEditingEnded,
                    onSubmit: submitPrompt
                )
                .frame(height: 30)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.white.opacity(0.11), lineWidth: 0.7)
                        )
                )

                if chat.isStreaming {
                    Button(action: { chat.stopGeneration() }) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(red: 1.0, green: 0.34, blue: 0.38))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("停止生成")
                } else {
                    let canSend = !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.isCliAvailable
                    Button(action: submitPrompt) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(canSend ? .white : .white.opacity(0.35))
                            .frame(width: 30, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        canSend
                                            ? AnyShapeStyle(LinearGradient(
                                                colors: [Color(red: 0.45, green: 0.44, blue: 1.0), Color(red: 0.24, green: 0.72, blue: 1.0)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ))
                                            : AnyShapeStyle(Color.white.opacity(0.08))
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - SubMode 3: Official Compliant Model Quota (`agy usage --json`)
    private var quotaOverviewSection: some View {
        VStack(spacing: 8) {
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
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("正在通过官方 agy usage --json 查询当前账号额度…")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                )
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(quota.groups.prefix(2)) { group in
                        quotaGroupCard(group)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Bottom compliance & multi-account sync hint bar
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color(red: 0.28, green: 0.88, blue: 0.60))

                Text("官方 agy usage --json 只读查询 · 0 Token 消耗 · 切号后点右上角刷新即可同步")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 4)
        }
        .frame(maxHeight: .infinity)
    }

    private func quotaGroupCard(_ group: AgyQuotaGroup) -> some View {
        let isGemini = group.name.localizedCaseInsensitiveContains("gemini")
        let cardAccent = isGemini
            ? Color(red: 0.36, green: 0.72, blue: 1.0)
            : Color(red: 0.72, green: 0.56, blue: 1.0)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: isGemini ? "sparkles" : "cpu")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(cardAccent)
                Text(group.shortTitle)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.94))
                Spacer()
                if let fh = group.fiveHourBucket {
                    Text("5h \(fh.remainingPercent)%")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(quotaColor(percent: fh.remainingPercent))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(quotaColor(percent: fh.remainingPercent).opacity(0.16)))
                }
            }

            VStack(spacing: 11) {
                ForEach(group.orderedBuckets) { bucket in
                    let barColor = quotaColor(percent: bucket.remainingPercent)
                    VStack(alignment: .leading, spacing: 4.5) {
                        HStack {
                            Text(bucket.windowTitle)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.86))
                            Spacer()
                            Text("\(bucket.remainingPercent)%")
                                .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(barColor)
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
                                    .frame(width: max(bucket.remainingPercent > 0 ? 5 : 0, proxy.size.width * min(max(bucket.remainingFraction, 0), 1)))
                                    .animation(.easeOut(duration: 0.35), value: bucket.remainingFraction)
                            }
                        }
                        .frame(height: 6)

                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.white.opacity(0.36))
                            Text(bucket.resetCountdownText)
                                .font(.system(size: 9.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.48))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                    )
                }
            }

            Spacer(minLength: 0)

            if !group.descriptionText.isEmpty {
                let cleanedModels = group.descriptionText
                    .replacingOccurrences(of: "Models within this group: ", with: "")
                Text(cleanedModels)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.38))
                    .lineLimit(2)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [cardAccent.opacity(0.10), Color.white.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(cardAccent.opacity(0.24), lineWidth: 0.7)
                )
        )
    }

    private func iconForSubMode(_ mode: SubMode) -> String {
        switch mode {
        case .sessions: return "dot.radiowaves.left.and.right"
        case .quickChat: return "bubble.left.and.sparkles"
        case .quota: return "gauge.with.dots.needle.67percent"
        }
    }

    private func quotaColor(percent: Int) -> Color {
        if percent >= 50 { return Color(red: 0.24, green: 0.88, blue: 0.58) }
        if percent >= 20 { return Color(red: 1.0, green: 0.74, blue: 0.22) }
        return Color(red: 1.0, green: 0.36, blue: 0.40)
    }

    private func quickChip(_ text: String) -> some View {
        Button(action: {
            draftPrompt = ""
            chat.sendPrompt(text)
        }) {
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.6))
                )
        }
        .buttonStyle(.plain)
        .disabled(!chat.isCliAvailable)
    }

    private func submitPrompt() {
        let prompt = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !chat.isStreaming else { return }
        draftPrompt = ""
        chat.sendPrompt(prompt)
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
                    .fill(Color(red: 0.30, green: 0.45, blue: 0.96).opacity(0.18))
            )

        case .tools:
            HStack(spacing: 5) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.45))

                Text(entry.text)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !entry.timeLabel.isEmpty {
                    Text(entry.timeLabel)
                        .font(.system(size: 8.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.28))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.035))
            )

        case .assistant, .thinking:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.42, green: 0.84, blue: 1.0))
                    Text("Antigravity 回复")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.vertical, showsIndicators: isLong) {
                        MarkdownRichContentView(text: entry.text, fontSize: 10.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: isLong ? 136 : 96)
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
                    .fill(Color.white.opacity(0.055))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                    )
            )
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Lightweight Native Markdown + Fenced Code Block Renderer
private struct MarkdownRichContentView: View {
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
        Self.parseSegments(text)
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
        let normalized = raw
            .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\n#{1,6}\s+"#, with: "\n", options: .regularExpression)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attr = try? AttributedString(markdown: normalized, options: options) {
            return Text(attr)
                .font(.system(size: fontSize))
                .lineSpacing(2.2)
                .foregroundStyle(.white.opacity(0.88))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        return Text(normalized)
            .font(.system(size: fontSize))
            .lineSpacing(2.2)
            .foregroundStyle(.white.opacity(0.88))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func parseSegments(_ input: String) -> [Segment] {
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

            ScrollView(.horizontal, showsIndicators: false) {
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
