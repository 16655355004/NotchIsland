import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native AppKit Drag-Out Source (works reliably with Finder, Desktop, WeChat, Browser, etc.)
struct NativeFileDragHandle<Content: View>: NSViewRepresentable {
    let urls: [URL]
    let onDragStarted: (() -> Void)?
    let onDragEnded: (() -> Void)?
    let content: Content

    init(
        urls: [URL],
        onDragStarted: (() -> Void)? = nil,
        onDragEnded: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.urls = urls
        self.onDragStarted = onDragStarted
        self.onDragEnded = onDragEnded
        self.content = content()
    }

    func makeNSView(context: Context) -> DragSourceContainerView<Content> {
        let view = DragSourceContainerView(rootView: content)
        view.urls = urls
        view.onDragStarted = onDragStarted
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: DragSourceContainerView<Content>, context: Context) {
        nsView.urls = urls
        nsView.onDragStarted = onDragStarted
        nsView.onDragEnded = onDragEnded
        nsView.hostingView.rootView = content
    }
}

final class DragSourceContainerView<Content: View>: NSView, NSDraggingSource {
    var urls: [URL] = []
    var onDragStarted: (() -> Void)?
    var onDragEnded: (() -> Void)?
    let hostingView: NSHostingView<Content>

    private var mouseDownEvent: NSEvent?
    private var didStartDrag = false

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        didStartDrag = false
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let startEvent = mouseDownEvent, !urls.isEmpty else {
            super.mouseDragged(with: event)
            return
        }

        let start = startEvent.locationInWindow
        let current = event.locationInWindow
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 4 else { return }

        didStartDrag = true
        beginFileDrag(with: startEvent)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        didStartDrag = false
        super.mouseUp(with: event)
    }

    private func beginFileDrag(with event: NSEvent) {
        let validURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !validURLs.isEmpty else { return }

        let dragItems: [NSDraggingItem] = validURLs.enumerated().map { idx, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 44, height: 44)
            let point = convert(event.locationInWindow, from: nil)
            let offset = CGFloat(min(idx, 3)) * 5
            let frame = NSRect(x: point.x - 22 + offset, y: point.y - 22 - offset, width: 44, height: 44)
            item.setDraggingFrame(frame, contents: icon)
            return item
        }

        onDragStarted?()
        beginDraggingSession(with: dragItems, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        didStartDrag = false
        mouseDownEvent = nil
        onDragEnded?()
    }
}

// MARK: - File Shelf View
struct FileShelfView: View {
    @ObservedObject var store: FileShelfStore
    @ObservedObject var downloadsMonitor: DownloadsMonitor
    let isExternalDragTargeted: Bool
    let onDragOutStateChanged: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var hoveredID: UUID?

    private var highlightDropZone: Bool {
        isDropTargeted || isExternalDragTargeted
    }

    var body: some View {
        VStack(spacing: 8) {
            // Header bar
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.38, green: 0.76, blue: 1.0))
                    Text("文件中转站")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("\(store.items.count)")
                        .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                if let banner = store.statusBanner {
                    Text(banner)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.28, green: 0.90, blue: 0.60))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()

                Button(action: { store.grabLatestDownload(from: downloadsMonitor) }) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("最新下载")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(red: 0.30, green: 0.70, blue: 1.0).opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help("抓取 ~/Downloads 目录中最新下载的文件到中转站")

                Button(action: { store.grabLatestScreenshot() }) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("最新截图")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("抓取桌面/截图目录中最新一张图片到中转站")

                if store.items.count > 1 {
                    Button(action: { store.archiveAllToZip() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.zipper")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(store.isArchiving ? "打包中" : "打包ZIP")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.76))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isArchiving)
                    .help("将中转站全部文件打包为 ZIP 以便一次拖出")

                    NativeFileDragHandle(
                        urls: store.items.map(\.url),
                        onDragStarted: { onDragOutStateChanged(true) },
                        onDragEnded: { onDragOutStateChanged(false) }
                    ) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "hand.draw")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("拖出全部")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.35, green: 0.72, blue: 1.0).opacity(0.16))
                        )
                    }
                    .frame(width: 68, height: 20)
                }

                if !store.items.isEmpty {
                    Button(action: { store.shareViaAirDrop(store.items.map(\.url)) }) {
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.42, green: 0.80, blue: 1.0))
                            .frame(width: 21, height: 21)
                            .background(Circle().fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("通过 AirDrop 分享全部文件")

                    Button(action: { store.clearAll() }) {
                        Text("清空")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.48))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)

            // Main shelf / drop area
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(highlightDropZone ? Color(red: 0.25, green: 0.62, blue: 1.0).opacity(0.14) : Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                highlightDropZone ? Color(red: 0.38, green: 0.76, blue: 1.0).opacity(0.75) : Color.white.opacity(0.09),
                                style: StrokeStyle(lineWidth: highlightDropZone ? 1.5 : 0.8, dash: store.items.isEmpty || highlightDropZone ? [5, 4] : [])
                            )
                    )

                if store.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: highlightDropZone ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(highlightDropZone ? Color(red: 0.42, green: 0.80, blue: 1.0) : .white.opacity(0.32))

                        Text(highlightDropZone ? "松开鼠标，将文件放入中转站" : "将任意文件拖到这里暂存")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(highlightDropZone ? .white : .white.opacity(0.65))

                        Text("支持直接从这里拖出到微信、浏览器、Finder 或桌面")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    .padding(16)
                } else {
                    VStack(spacing: 6) {
                        let shelfRowHeight: CGFloat = 42
                        let shelfRowSpacing: CGFloat = 5
                        let shelfPad: CGFloat = 8
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: shelfRowSpacing) {
                                ForEach(store.items) { item in
                                    ShelfFileRow(
                                        item: item,
                                        icon: store.icon(for: item),
                                        isHovered: hoveredID == item.id,
                                        isRunningOCR: store.ocrRunningItemID == item.id,
                                        onDragStarted: { onDragOutStateChanged(true) },
                                        onDragEnded: { onDragOutStateChanged(false) },
                                        onOCR: item.isImageFile ? { store.recognizeText(for: item) } : nil,
                                        onOpen: { store.openFile(item) },
                                        onAirDrop: { store.shareViaAirDrop([item.url]) },
                                        onReveal: { store.revealInFinder(item) },
                                        onRemove: { store.remove(item) }
                                    )
                                    .frame(height: shelfRowHeight)
                                }
                            }
                            .padding(shelfPad)
                            .background(
                                ScrollListPointerTracker(
                                    itemCount: store.items.count,
                                    rowStride: shelfRowHeight + shelfRowSpacing,
                                    topPadding: shelfPad
                                ) { hitIndex in
                                    if let hitIndex, hitIndex >= 0, hitIndex < store.items.count {
                                        let hitID = store.items[hitIndex].id
                                        if hoveredID != hitID { hoveredID = hitID }
                                    } else if hoveredID != nil {
                                        hoveredID = nil
                                    }
                                }
                            )
                        }

                        if highlightDropZone {
                            Text("松开鼠标继续添加文件")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.45, green: 0.82, blue: 1.0))
                                .padding(.bottom, 6)
                        } else {
                            Text("按住条目即可直接拖出到其他应用 · 继续拖入可追加")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.34))
                                .padding(.bottom, 6)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
        .onAppear {
            store.pruneMissingFiles()
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else if let nsurl = item as? NSURL {
                        resolvedURL = nsurl as URL
                    }
                    if let url = resolvedURL {
                        Task { @MainActor in
                            store.addFiles([url])
                        }
                    }
                }
            }
        }
        return accepted
    }
}

private struct ShelfFileRow: View {
    let item: ShelfFileItem
    let icon: NSImage
    let isHovered: Bool
    let isRunningOCR: Bool
    let onDragStarted: () -> Void
    let onDragEnded: () -> Void
    let onOCR: (() -> Void)?
    let onOpen: () -> Void
    let onAirDrop: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // Draggable main body of the row
            NativeFileDragHandle(
                urls: [item.url],
                onDragStarted: onDragStarted,
                onDragEnded: onDragEnded
            ) {
                HStack(spacing: 9) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if item.isFromDownload {
                                Text("下载")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(Color(red: 0.45, green: 0.84, blue: 1.0))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.18)))
                            }
                        }

                        Text(item.fileSizeText)
                            .font(.system(size: 9.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.42))
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .frame(maxWidth: .infinity, minHeight: 30)

            // Fixed-width action slot (zero layout shift on hover)
            HStack(spacing: 4) {
                if let onOCR {
                    Button(action: onOCR) {
                        Group {
                            if isRunningOCR {
                                ProgressView()
                                    .scaleEffect(0.42)
                                    .frame(width: 10, height: 10)
                            } else {
                                Image(systemName: "text.viewfinder")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.45, green: 0.84, blue: 1.0))
                            }
                        }
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningOCR)
                    .help("离线 OCR 提取图片文字并复制")
                }

                Button(action: onOpen) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.80))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("打开文件")

                Button(action: onAirDrop) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color(red: 0.42, green: 0.80, blue: 1.0))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("隔空投送 AirDrop")

                Button(action: onReveal) {
                    Image(systemName: "folder")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("在 Finder 中显示")

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("移出中转站")
            }
            .opacity(isHovered ? 1 : 0.35)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.11) : Color.white.opacity(0.05))
        )
    }
}
