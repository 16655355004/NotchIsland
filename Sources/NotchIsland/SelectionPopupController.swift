import AppKit
import Combine
import SwiftUI

@MainActor
final class SelectionPopupState: ObservableObject {
    @Published var selection: CapturedTextSelection?
    @Published var isShowingTranslation: Bool = false
    @Published var feedbackMessage: String?
    @Published var feedbackIsPositive: Bool = true
    @Published var copiedTranslation: Bool = false
}

/// Non-activating floating panel hosting the dark-glass selection capsule (`复制 / 翻译 / 问 Gemini / 存便签`)
/// and optional inline streaming translation card.
@MainActor
final class SelectionPopupController {
    private let state = SelectionPopupState()
    private let services: IslandServices
    private weak var notchController: NotchPanelController?

    private var panel: NonActivatingNotchPanel?
    private var dismissTask: Task<Void, Never>?
    private var localKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private let capsuleWidth: CGFloat = 296
    private let capsuleHeight: CGFloat = 40
    private let expandedWidth: CGFloat = 340
    private let expandedHeight: CGFloat = 224

    init(services: IslandServices, notchController: NotchPanelController) {
        self.services = services
        self.notchController = notchController

        services.selectionMonitor.onSelectionCaptured = { [weak self] captured in
            self?.show(for: captured)
        }
        services.selectionMonitor.onDismissRequested = { [weak self] in
            self?.dismiss()
        }
        services.selectionMonitor.shouldIgnoreClickAt = { [weak self] point in
            guard let self, let panel = self.panel, panel.isVisible else { return false }
            return panel.frame.contains(point)
        }
    }

    func show(for captured: CapturedTextSelection) {
        dismissTask?.cancel()
        dismissTask = nil
        services.selectionTranslator.reset()

        state.selection = captured
        state.isShowingTranslation = false
        state.feedbackMessage = nil
        state.copiedTranslation = false

        ensurePanel()
        positionPanel(near: captured.anchorPoint, expanded: false)
        panel?.alphaValue = 0
        panel?.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel?.animator().alphaValue = 1
        }
        installEscMonitor()
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        services.selectionTranslator.cancel()
        removeEscMonitor()

        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        state.selection = nil
        state.isShowingTranslation = false
        state.feedbackMessage = nil
    }

    func stop() {
        dismiss()
        panel = nil
    }

    private func ensurePanel() {
        if panel != nil { return }

        let p = NonActivatingNotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: capsuleWidth, height: capsuleHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isMovable = false
        p.animationBehavior = .none

        let rootView = SelectionCapsuleRootView(
            state: state,
            translator: services.selectionTranslator,
            onCopy: { [weak self] in self?.handleCopy() },
            onTranslate: { [weak self] in self?.handleTranslate() },
            onAskGemini: { [weak self] in self?.handleAskGemini() },
            onSaveNote: { [weak self] in self?.handleSaveNote() },
            onCopyTranslation: { [weak self] in self?.handleCopyTranslation() },
            onDismiss: { [weak self] in self?.dismiss() }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.autoresizingMask = [.width, .height]
        p.contentView = hosting
        self.panel = p
    }

    private func positionPanel(near anchor: NSPoint, expanded: Bool) {
        guard let panel else { return }
        let width = expanded ? expandedWidth : capsuleWidth
        let height = expanded ? expandedHeight : capsuleHeight

        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = anchor.x - width / 2
        x = min(max(x, visible.minX + 10), visible.maxX - width - 10)

        // Prefer placing above the cursor; flip below if too close to top bezel / notch
        let preferredAboveY = anchor.y + 16
        var y: CGFloat
        if preferredAboveY + height <= visible.maxY - 10 {
            y = preferredAboveY
        } else {
            y = max(visible.minY + 10, anchor.y - height - 18)
        }

        // Keep top edge stable when expanding downward into translation card
        if expanded, panel.isVisible {
            let currentTop = panel.frame.maxY
            let downwardY = currentTop - height
            if downwardY >= visible.minY + 10 {
                y = downwardY
                x = min(max(panel.frame.midX - width / 2, visible.minX + 10), visible.maxX - width - 10)
            }
        }

        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
    }

    private func handleCopy() {
        guard let text = state.selection?.text, !text.isEmpty else { return }
        services.clipboard.copyPlainText(text)
        showBriefFeedbackAndDismiss("已复制")
    }

    private func handleTranslate() {
        guard let selection = state.selection else { return }
        if state.isShowingTranslation {
            services.selectionTranslator.translate(selection.text)
            return
        }
        state.isShowingTranslation = true
        state.copiedTranslation = false
        positionPanel(near: selection.anchorPoint, expanded: true)
        services.selectionTranslator.translate(selection.text)
    }

    private func handleAskGemini() {
        guard let text = state.selection?.text, !text.isEmpty else { return }
        dismiss()
        notchController?.askGeminiFromSelection(text)
    }

    private func handleSaveNote() {
        guard let text = state.selection?.text, !text.isEmpty else { return }
        services.notes.appendSelectionText(text)
        showBriefFeedbackAndDismiss("已存便签")
    }

    private func handleCopyTranslation() {
        let result = services.selectionTranslator.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return }
        services.clipboard.copyPlainText(result)
        state.copiedTranslation = true
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func showBriefFeedbackAndDismiss(_ message: String) {
        state.feedbackMessage = message
        state.feedbackIsPositive = true
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func installEscMonitor() {
        removeEscMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    self?.dismiss()
                }
                return nil
            }
            return event
        }
    }

    private func removeEscMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

// MARK: - Floating Dark-Glass Selection Capsule & Inline Translation Card
private struct SelectionCapsuleRootView: View {
    @ObservedObject var state: SelectionPopupState
    @ObservedObject var translator: SelectionTranslationService

    let onCopy: () -> Void
    let onTranslate: () -> Void
    let onAskGemini: () -> Void
    let onSaveNote: () -> Void
    let onCopyTranslation: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            capsuleBar
            if state.isShowingTranslation {
                translationCard
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(3)
    }

    private var capsuleBar: some View {
        HStack(spacing: 2) {
            if let feedback = state.feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.greenBright)
                    Text(feedback)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            } else {
                SelectionActionButton(
                    icon: "doc.on.doc",
                    title: "复制",
                    accent: .white,
                    action: onCopy
                )

                capsuleDivider

                SelectionActionButton(
                    icon: "character.book.closed",
                    title: "翻译",
                    accent: state.isShowingTranslation ? IslandTheme.blue : .white,
                    isActive: state.isShowingTranslation,
                    action: onTranslate
                )

                capsuleDivider

                SelectionActionButton(
                    icon: "sparkles",
                    title: "问 Gemini",
                    accent: IslandTheme.blue,
                    isProminent: true,
                    action: onAskGemini
                )

                capsuleDivider

                SelectionActionButton(
                    icon: "note.text.badge.plus",
                    title: "存便签",
                    accent: .white,
                    action: onSaveNote
                )
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(height: 34)
        .background(
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.085, blue: 0.115).opacity(0.96),
                            Color(red: 0.04, green: 0.045, blue: 0.068).opacity(0.98)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(IslandTheme.specularStroke(topOpacity: 0.22, bottomOpacity: 0.08), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 10, x: 0, y: 4)
        )
    }

    private var capsuleDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 0.6, height: 14)
    }

    private var translationCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "character.book.closed.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(IslandTheme.blue)

                Text(translator.directionLabel.isEmpty ? "翻译结果" : "翻译 · \(translator.directionLabel)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))

                if translator.isTranslating {
                    ProgressView()
                        .scaleEffect(0.45)
                        .frame(width: 12, height: 12)
                }

                Spacer()

                if !translator.translatedText.isEmpty && !translator.isTranslating {
                    Button(action: onCopyTranslation) {
                        HStack(spacing: 3) {
                            Image(systemName: state.copiedTranslation ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9, weight: .semibold))
                            Text(state.copiedTranslation ? "已复制" : "复制译文")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(state.copiedTranslation ? IslandTheme.greenBright : IslandTheme.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.50))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }

            ScrollView(.vertical, showsIndicators: true) {
                if let err = translator.errorMessage {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(IslandTheme.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else if translator.translatedText.isEmpty && translator.isTranslating {
                    Text("正在通过官方 agy CLI 翻译…")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(translator.translatedText)
                        .font(.system(size: 12, weight: .regular))
                        .lineSpacing(3)
                        .foregroundStyle(.white.opacity(0.94))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxHeight: 132)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.085, blue: 0.115).opacity(0.97),
                            Color(red: 0.04, green: 0.045, blue: 0.070).opacity(0.98)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(IslandTheme.specularStroke(topOpacity: 0.20, bottomOpacity: 0.07), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.50), radius: 14, x: 0, y: 6)
        )
    }
}

private struct SelectionActionButton: View {
    let icon: String
    let title: String
    let accent: Color
    var isActive: Bool = false
    var isProminent: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isProminent ? IslandTheme.blue : (isActive ? IslandTheme.blue : .white.opacity(0.84)))
                Text(title)
                    .font(.system(size: 10.5, weight: isProminent || isActive ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(isHovered || isProminent || isActive ? 0.98 : 0.86))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isActive
                            ? IslandTheme.blue.opacity(0.22)
                            : (isHovered ? Color.white.opacity(0.14) : Color.clear)
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
