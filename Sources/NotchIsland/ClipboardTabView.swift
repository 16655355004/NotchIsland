import AppKit
import SwiftUI

// MARK: - Compact IME-Safe Search Field for Clipboard Filter
private struct CompactSearchTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> SearchInputTextField {
        let field = SearchInputTextField()
        field.delegate = context.coordinator
        field.onMouseDownActivate = onEditingActivated
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: NSColor.white.withAlphaComponent(0.36)
            ]
        )
        field.font = NSFont.systemFont(ofSize: 10.5)
        field.textColor = NSColor.white.withAlphaComponent(0.92)
        field.backgroundColor = .clear
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.stringValue = text
        return field
    }

    func updateNSView(_ nsView: SearchInputTextField, context: Context) {
        nsView.onMouseDownActivate = onEditingActivated
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CompactSearchTextField

        init(_ parent: CompactSearchTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onEditingActivated()
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onEditingEnded()
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.text = ""
                parent.onEditingEnded()
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

private final class SearchInputTextField: NSTextField {
    var onMouseDownActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDownActivate?()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a":
                currentEditor()?.selectAll(nil)
                return true
            case "c":
                NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
                return true
            case "v":
                NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
                return true
            case "x":
                NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct ClipboardTabView: View {
    enum Filter: String, CaseIterable {
        case all = "全部"
        case pinned = "星标"
        case text = "文本"
        case url = "链接"
        case file = "文件"
    }

    @ObservedObject var clipboard: ClipboardMonitor
    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void
    let onSendToShelf: ([URL]) -> Void
    let onAskAgy: (String) -> Void

    @State private var filter: Filter = .all
    @State private var searchQuery: String = ""
    @State private var hoveredID: UUID?
    @State private var activePreviewID: UUID?
    @State private var loadedPreviewImage: NSImage?
    @State private var loadedPreviewImageEntryID: UUID?

    private let rowHeight: CGFloat = 34
    private let rowSpacing: CGFloat = 4
    private let listTopPadding: CGFloat = 1

    private var filteredItems: [ClipboardEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return clipboard.items.filter { item in
            let matchesCategory: Bool
            switch filter {
            case .all: matchesCategory = true
            case .pinned: matchesCategory = item.isPinned
            case .text: matchesCategory = item.kind == .text
            case .url: matchesCategory = item.kind == .url
            case .file: matchesCategory = item.kind == .file || item.kind == .image
            }
            guard matchesCategory else { return false }
            guard !query.isEmpty else { return true }
            return item.preview.localizedCaseInsensitiveContains(query)
                || (item.fullText?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var previewItem: ClipboardEntry? {
        if let aid = activePreviewID, let item = filteredItems.first(where: { $0.id == aid }) {
            return item
        }
        return filteredItems.first
    }

    private var pinnedCount: Int {
        clipboard.items.filter(\.isPinned).count
    }

    var body: some View {
        VStack(spacing: 7) {
            // Top Filter + Search + Clear Bar
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        let selected = filter == f
                        Button(action: { filter = f }) {
                            HStack(spacing: 2.5) {
                                if f == .pinned {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 7.5))
                                        .foregroundStyle(selected ? Color(red: 1.0, green: 0.80, blue: 0.28) : .white.opacity(0.45))
                                }
                                Text(f.rawValue)
                                    .font(.system(size: 9.5, weight: selected ? .semibold : .medium))
                                if f == .all {
                                    Text("\(clipboard.items.count)")
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .opacity(0.7)
                                } else if f == .pinned && pinnedCount > 0 {
                                    Text("\(pinnedCount)")
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .opacity(0.8)
                                }
                            }
                            .foregroundStyle(selected ? .white : .white.opacity(0.52))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(selected ? Color.white.opacity(0.15) : Color.white.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Inline Search Box
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))

                    CompactSearchTextField(
                        text: $searchQuery,
                        placeholder: "搜索历史…",
                        onEditingActivated: onEditingActivated,
                        onEditingEnded: onEditingEnded
                    )
                    .frame(height: 16)

                    if !searchQuery.isEmpty {
                        Button(action: { searchQuery = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.48))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.065))
                        .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.5))
                )

                if !clipboard.items.isEmpty {
                    Button(action: { clipboard.clearUnpinned() }) {
                        Text(pinnedCount > 0 ? "清空未星标" : "清空")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.52))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Main Widescreen 2-Column Content
            if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: !searchQuery.isEmpty ? "magnifyingglass" : (filter == .pinned ? "star" : "doc.on.clipboard"))
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.24))
                    Text(
                        !searchQuery.isEmpty
                            ? "未找到包含“\(searchQuery)”的剪贴板记录"
                            : (filter == .pinned ? "暂无星标置顶的剪贴板记录" : "复制任意文本、链接、文件或图片后将自动保存")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    Text("最多保存 \(clipboard.maxItems) 条 · 支持重启保留与星标置顶")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.32))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(Color.white.opacity(0.06), lineWidth: 0.6)
                        )
                )
            } else {
                let currentItems = filteredItems
                let currentPreview = previewItem
                HStack(alignment: .top, spacing: 10) {
                    // LEFT COLUMN: Scrollable history list with continuous AppKit coordinate hit-testing
                    // (immune to SwiftUI .onHover misses in non-activating panels & momentum scrolls)
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: rowSpacing) {
                            ForEach(currentItems) { entry in
                                ClipboardManagerRow(
                                    entry: entry,
                                    isHovered: hoveredID == entry.id,
                                    isSelected: currentPreview?.id == entry.id,
                                    isCopied: clipboard.copiedItemID == entry.id,
                                    onSelect: {
                                        activePreviewID = entry.id
                                        clipboard.copyToPasteboard(entry)
                                    },
                                    onTogglePin: { clipboard.togglePin(entry) },
                                    onDelete: { clipboard.remove(entry) }
                                )
                                .frame(height: rowHeight)
                            }
                        }
                        .padding(.vertical, listTopPadding)
                        .background(
                            ClipboardListPointerTracker(
                                itemCount: currentItems.count,
                                rowStride: rowHeight + rowSpacing,
                                topPadding: listTopPadding
                            ) { hitIndex in
                                if let hitIndex, hitIndex >= 0, hitIndex < currentItems.count {
                                    let hitID = currentItems[hitIndex].id
                                    if hoveredID != hitID {
                                        hoveredID = hitID
                                    }
                                    if activePreviewID != hitID {
                                        activePreviewID = hitID
                                    }
                                } else {
                                    // Clear row hover buttons when pointer leaves left column,
                                    // while preserving `activePreviewID` so moving right to interact never jumps back to row 1!
                                    if hoveredID != nil {
                                        hoveredID = nil
                                    }
                                }
                            }
                        )
                    }
                    .frame(width: 294)
                    .frame(maxHeight: .infinity)

                    // RIGHT COLUMN: Full scrollable content preview + contextual actions (async off-main image decode)
                    if let item = currentPreview {
                        let resolvedImage: NSImage? = {
                            if item.kind != .image { return nil }
                            if let mem = clipboard.cachedImageInMemory(for: item) {
                                return mem
                            }
                            return loadedPreviewImageEntryID == item.id ? loadedPreviewImage : nil
                        }()

                        ClipboardPreviewPane(
                            entry: item,
                            cachedImage: resolvedImage,
                            isCopied: clipboard.copiedItemID == item.id,
                            onCopy: { clipboard.copyToPasteboard(item) },
                            onTogglePin: { clipboard.togglePin(item) },
                            onOpenURL: item.kind == .url ? { clipboard.openURL(for: item) } : nil,
                            onSendToShelf: {
                                if item.kind == .file, let urls = item.fileURLs, !urls.isEmpty {
                                    onSendToShelf(urls)
                                } else if item.kind == .image, let url = clipboard.imageURL(for: item) {
                                    onSendToShelf([url])
                                }
                            },
                            canSendToShelf: (item.kind == .file && !(item.fileURLs?.isEmpty ?? true)) || (item.kind == .image && clipboard.imageURL(for: item) != nil),
                            onAskAgy: (item.kind == .text || item.kind == .url) ? {
                                if let text = item.fullText, !text.isEmpty {
                                    onAskAgy(text)
                                }
                            } : nil,
                            onCopyPlainText: { text in
                                clipboard.copyPlainText(text)
                            },
                            onAskAgyText: { text in
                                onAskAgy(text)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .task(id: item.id) {
                            guard item.kind == .image else {
                                loadedPreviewImage = nil
                                loadedPreviewImageEntryID = nil
                                return
                            }
                            if let mem = clipboard.cachedImageInMemory(for: item) {
                                loadedPreviewImage = mem
                                loadedPreviewImageEntryID = item.id
                                return
                            }
                            // Brief settle when whipping rapidly across many uncached images
                            try? await Task.sleep(for: .milliseconds(35))
                            guard !Task.isCancelled else { return }
                            let decoded = await clipboard.loadImageAsync(for: item)
                            guard !Task.isCancelled else { return }
                            loadedPreviewImage = decoded
                            loadedPreviewImageEntryID = item.id
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClipboardManagerRow: View {
    let entry: ClipboardEntry
    let isHovered: Bool
    let isSelected: Bool
    let isCopied: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isCopied
                            ? Color.green.opacity(0.22)
                            : (entry.isPinned ? Color(red: 1.0, green: 0.78, blue: 0.24).opacity(0.18) : Color.white.opacity(0.07))
                    )
                    .frame(width: 22, height: 22)

                Image(systemName: isCopied ? "checkmark" : (entry.isPinned ? "star.fill" : entry.systemImageName))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(
                        isCopied
                            ? Color(red: 0.28, green: 0.90, blue: 0.56)
                            : (entry.isPinned ? Color(red: 1.0, green: 0.80, blue: 0.28) : .white.opacity(0.74))
                    )
            }

            Text(entry.preview)
                .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(.white.opacity(isSelected ? 0.96 : 0.86))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Fixed-width trailing slot (zero hover layout shift)
            ZStack(alignment: .trailing) {
                Text(entry.relativeTimeString)
                    .font(.system(size: 9.5, design: .rounded))
                    .foregroundStyle(.white.opacity(0.36))
                    .opacity(!isCopied && !isHovered ? 1 : 0)

                HStack(spacing: 3) {
                    Button(action: onTogglePin) {
                        Image(systemName: entry.isPinned ? "star.fill" : "star")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(entry.isPinned ? Color(red: 1.0, green: 0.80, blue: 0.28) : .white.opacity(0.60))
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help(entry.isPinned ? "取消星标置顶" : "星标置顶")

                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.62))
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help("删除此条记录")
                }
                .opacity(!isCopied && isHovered ? 1 : 0)
                .allowsHitTesting(!isCopied && isHovered)

                Text("已复制")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.28, green: 0.90, blue: 0.56))
                    .opacity(isCopied ? 1 : 0)
            }
            .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.12) : (isSelected ? Color.white.opacity(0.08) : Color.white.opacity(0.04)))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(isSelected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.6)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - ActiveAlways AppKit Pointer & Scroll Hit-Tracker (Zero missed hovers in non-activating panels)
private struct ClipboardListPointerTracker: NSViewRepresentable {
    let itemCount: Int
    let rowStride: CGFloat
    let topPadding: CGFloat
    let onHitIndexChanged: (Int?) -> Void

    func makeNSView(context: Context) -> PointerTrackerNSView {
        let view = PointerTrackerNSView()
        view.itemCount = itemCount
        view.rowStride = rowStride
        view.topPadding = topPadding
        view.onHitIndexChanged = onHitIndexChanged
        return view
    }

    func updateNSView(_ nsView: PointerTrackerNSView, context: Context) {
        let countChanged = nsView.itemCount != itemCount
        nsView.itemCount = itemCount
        nsView.rowStride = rowStride
        nsView.topPadding = topPadding
        nsView.onHitIndexChanged = onHitIndexChanged
        if countChanged {
            nsView.recomputeHitIndex(forceNotify: false)
        }
    }

    static func dismantleNSView(_ nsView: PointerTrackerNSView, coordinator: ()) {
        nsView.teardownMonitors()
    }
}

private final class PointerTrackerNSView: NSView {
    var itemCount: Int = 0
    var rowStride: CGFloat = 38
    var topPadding: CGFloat = 1
    var onHitIndexChanged: ((Int?) -> Void)?

    private var trackingArea: NSTrackingArea?
    nonisolated(unsafe) private var localMoveMonitor: Any?
    nonisolated(unsafe) private var globalMoveMonitor: Any?
    nonisolated(unsafe) private var scrollBoundsObserver: NSObjectProtocol?
    private var observedClipView: NSClipView?
    private var lastReportedIndex: Int?
    private var hasReportedOnce = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitors()
            attachScrollObserverIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.attachScrollObserverIfNeeded()
                self?.recomputeHitIndex(forceNotify: false)
            }
        } else {
            teardownMonitors()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        attachScrollObserverIfNeeded()
    }

    override func mouseEntered(with event: NSEvent) {
        recomputeHitIndex(forceNotify: false)
    }

    override func mouseMoved(with event: NSEvent) {
        recomputeHitIndex(forceNotify: false)
    }

    override func mouseExited(with event: NSEvent) {
        reportIndex(nil)
    }

    func recomputeHitIndex(forceNotify: Bool) {
        guard let window, window.isVisible, itemCount > 0, rowStride > 0 else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let screenPt = NSEvent.mouseLocation
        let winPt = window.convertPoint(fromScreen: screenPt)
        let localPt = convert(winPt, from: nil)

        guard visibleRect.contains(localPt) else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let adjustedY = localPt.y - topPadding
        guard adjustedY >= 0 else {
            reportIndex(nil, force: forceNotify)
            return
        }

        let idx = Int(floor(adjustedY / rowStride))
        if idx >= 0 && idx < itemCount {
            reportIndex(idx, force: forceNotify)
        } else {
            reportIndex(nil, force: forceNotify)
        }
    }

    private func reportIndex(_ index: Int?, force: Bool = false) {
        if !force && hasReportedOnce && index == lastReportedIndex {
            return
        }
        hasReportedOnce = true
        lastReportedIndex = index
        onHitIndexChanged?(index)
    }

    private func installMonitors() {
        if localMoveMonitor == nil {
            localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.recomputeHitIndex(forceNotify: false)
                }
                return event
            }
        }
        if globalMoveMonitor == nil {
            globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.recomputeHitIndex(forceNotify: false)
                }
            }
        }
    }

    private func attachScrollObserverIfNeeded() {
        guard let clipView = enclosingScrollView?.contentView, clipView !== observedClipView else {
            return
        }
        if let obs = scrollBoundsObserver {
            NotificationCenter.default.removeObserver(obs)
            scrollBoundsObserver = nil
        }
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recomputeHitIndex(forceNotify: false)
            }
        }
    }

    func teardownMonitors() {
        if let localMoveMonitor {
            NSEvent.removeMonitor(localMoveMonitor)
            self.localMoveMonitor = nil
        }
        if let globalMoveMonitor {
            NSEvent.removeMonitor(globalMoveMonitor)
            self.globalMoveMonitor = nil
        }
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
            self.scrollBoundsObserver = nil
        }
        observedClipView = nil
    }

    deinit {
        if let localMoveMonitor {
            NSEvent.removeMonitor(localMoveMonitor)
        }
        if let globalMoveMonitor {
            NSEvent.removeMonitor(globalMoveMonitor)
        }
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
        }
    }
}

private struct ClipboardPreviewPane: View {
    let entry: ClipboardEntry
    let cachedImage: NSImage?
    let isCopied: Bool
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onOpenURL: (() -> Void)?
    let onSendToShelf: () -> Void
    let canSendToShelf: Bool
    let onAskAgy: (() -> Void)?
    let onCopyPlainText: (String) -> Void
    let onAskAgyText: (String) -> Void

    @State private var ocrEntryID: UUID?
    @State private var isRunningOCR: Bool = false
    @State private var ocrText: String?
    @State private var ocrError: String?
    @State private var ocrCopiedFeedback: Bool = false
    @State private var expandedFullTextEntryID: UUID?

    private let previewTextSoftLimit = 3200

    private var activeOCRText: String? {
        ocrEntryID == entry.id ? ocrText : nil
    }

    private var activeOCRError: String? {
        ocrEntryID == entry.id ? ocrError : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: entry.systemImageName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))

                Text(entry.detailHint)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)

                Text("· \(entry.relativeTimeString)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.40))
                    .lineLimit(1)

                Spacer()

                if let onAskAgy {
                    Button(action: onAskAgy) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.58, green: 0.66, blue: 1.0))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color(red: 0.45, green: 0.44, blue: 1.0).opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    .help("发送到 AGY 快捷对话")
                }

                if canSendToShelf {
                    Button(action: onSendToShelf) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.42, green: 0.82, blue: 1.0))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                    .help("转存到文件中转站")
                }

                Button(action: onTogglePin) {
                    Image(systemName: entry.isPinned ? "star.fill" : "star")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(entry.isPinned ? Color(red: 1.0, green: 0.80, blue: 0.28) : .white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(entry.isPinned ? "取消星标" : "星标置顶")
            }

            // Inner scrollable full preview
            ScrollView(.vertical, showsIndicators: true) {
                if entry.kind == .image, let nsImage = cachedImage {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: activeOCRText == nil ? 162 : 102)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        if let err = activeOCRError {
                            Text(err)
                                .font(.system(size: 10))
                                .foregroundStyle(Color(red: 1.0, green: 0.74, blue: 0.30))
                        } else if let text = activeOCRText {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text("识字结果（\(text.count) 字）")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.45, green: 0.84, blue: 1.0))
                                    Spacer()
                                    Button(action: { onAskAgyText(text) }) {
                                        Text("问 Gemini")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(Color(red: 0.62, green: 0.70, blue: 1.0))
                                    }
                                    .buttonStyle(.plain)
                                    Button(action: {
                                        onCopyPlainText(text)
                                        ocrCopiedFeedback = true
                                        Task {
                                            try? await Task.sleep(for: .seconds(1.2))
                                            ocrCopiedFeedback = false
                                        }
                                    }) {
                                        Text(ocrCopiedFeedback ? "已复制" : "复制文字")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(ocrCopiedFeedback ? Color(red: 0.28, green: 0.92, blue: 0.60) : .white.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text(text)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.90))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.42))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Color(red: 0.36, green: 0.72, blue: 1.0).opacity(0.24), lineWidth: 0.5)
                                    )
                            )
                        }
                    }
                } else if entry.kind == .image {
                    VStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.6)
                        Text("加载图片预览…")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    let rawFull = entry.fullText ?? entry.preview
                    let isLong = rawFull.count > previewTextSoftLimit
                    let showAll = !isLong || expandedFullTextEntryID == entry.id
                    let renderedText = showAll ? rawFull : (String(rawFull.prefix(previewTextSoftLimit)) + "…")

                    VStack(alignment: .leading, spacing: 6) {
                        Text(renderedText)
                            .font(.system(size: 11, design: entry.kind == .url ? .monospaced : .default))
                            .foregroundStyle(.white.opacity(0.88))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if isLong && !showAll {
                            Button(action: { expandedFullTextEntryID = entry.id }) {
                                Text("展开全部（共 \(rawFull.count) 字）")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.48, green: 0.80, blue: 1.0))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                Button(action: onCopy) {
                    HStack(spacing: 5) {
                        Image(systemName: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isCopied ? "已复制" : "复制内容")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(isCopied ? Color(red: 0.28, green: 0.92, blue: 0.60) : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                isCopied
                                    ? Color(red: 0.18, green: 0.80, blue: 0.54).opacity(0.24)
                                    : Color.white.opacity(0.12)
                            )
                    )
                }
                .buttonStyle(.plain)

                if entry.kind == .image, let nsImage = cachedImage {
                    Button(action: { runOCR(on: nsImage) }) {
                        HStack(spacing: 4) {
                            if isRunningOCR && ocrEntryID == entry.id {
                                ProgressView()
                                    .scaleEffect(0.45)
                                    .frame(width: 11, height: 11)
                            } else {
                                Image(systemName: "text.viewfinder")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(isRunningOCR && ocrEntryID == entry.id ? "识字中" : "识字")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 0.45, green: 0.84, blue: 1.0))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.18))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningOCR)
                    .help("使用 macOS 原生离线 Vision OCR 提取图片文字")
                }

                if let onOpenURL {
                    Button(action: onOpenURL) {
                        HStack(spacing: 4) {
                            Image(systemName: "safari")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("打开")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.18))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("在默认浏览器中打开此链接")
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.65)
                )
        )
    }

    private func runOCR(on image: NSImage) {
        let targetID = entry.id
        ocrEntryID = targetID
        isRunningOCR = true
        ocrError = nil
        ocrCopiedFeedback = false

        Task {
            let result = await ImageOCRService.recognizeText(fromImage: image)
            guard ocrEntryID == targetID else { return }
            isRunningOCR = false
            switch result {
            case .success(let text):
                ocrText = text
                ocrError = nil
            case .failure(let err):
                ocrText = nil
                ocrError = err.localizedDescription
            }
        }
    }
}
