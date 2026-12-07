import AppKit
import SwiftUI

struct ClipboardTabView: View {
    enum Filter: String, CaseIterable {
        case all = "全部"
        case pinned = "星标"
        case text = "文本"
        case url = "链接"
        case file = "文件"
    }

    @ObservedObject var clipboard: ClipboardMonitor

    @State private var filter: Filter = .all
    @State private var hoveredID: UUID?
    @State private var selectedID: UUID?

    private var filteredItems: [ClipboardEntry] {
        clipboard.items.filter { item in
            switch filter {
            case .all: return true
            case .pinned: return item.isPinned
            case .text: return item.kind == .text
            case .url: return item.kind == .url
            case .file: return item.kind == .file || item.kind == .image
            }
        }
    }

    private var previewItem: ClipboardEntry? {
        if let hid = hoveredID, let item = filteredItems.first(where: { $0.id == hid }) {
            return item
        }
        if let sid = selectedID, let item = filteredItems.first(where: { $0.id == sid }) {
            return item
        }
        return filteredItems.first
    }

    private var pinnedCount: Int {
        clipboard.items.filter(\.isPinned).count
    }

    var body: some View {
        VStack(spacing: 8) {
            // Top Filter & Action Bar
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        let selected = filter == f
                        Button(action: { filter = f }) {
                            HStack(spacing: 3) {
                                if f == .pinned {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 8))
                                        .foregroundStyle(selected ? Color(red: 1.0, green: 0.80, blue: 0.28) : .white.opacity(0.45))
                                }
                                Text(f.rawValue)
                                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                if f == .all {
                                    Text("\(clipboard.items.count)/\(clipboard.maxItems)")
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .opacity(0.7)
                                } else if f == .pinned && pinnedCount > 0 {
                                    Text("\(pinnedCount)")
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .opacity(0.8)
                                }
                            }
                            .foregroundStyle(selected ? .white : .white.opacity(0.52))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(selected ? Color.white.opacity(0.15) : Color.white.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                HStack(spacing: 3) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 8.5))
                    Text("自动持久化")
                        .font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(0.38))

                if !clipboard.items.isEmpty {
                    Button(action: { clipboard.clearUnpinned() }) {
                        Text(pinnedCount > 0 ? "清空未星标" : "清空")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.52))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Main Widescreen 2-Column Content
            if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: filter == .pinned ? "star" : "doc.on.clipboard")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.24))
                    Text(filter == .pinned ? "暂无星标置顶的剪贴板记录" : "复制任意文本、链接、文件或图片后将自动保存")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("支持重启保留，点击星标可永久置顶不被新复制挤掉")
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
                HStack(alignment: .top, spacing: 10) {
                    // LEFT COLUMN: Scrollable history list
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(filteredItems) { entry in
                                ClipboardManagerRow(
                                    entry: entry,
                                    isHovered: hoveredID == entry.id,
                                    isSelected: previewItem?.id == entry.id,
                                    isCopied: clipboard.copiedItemID == entry.id,
                                    onHoverChanged: { hovering in
                                        if hovering {
                                            hoveredID = entry.id
                                        } else if hoveredID == entry.id {
                                            hoveredID = nil
                                        }
                                    },
                                    onSelect: {
                                        selectedID = entry.id
                                        clipboard.copyToPasteboard(entry)
                                    },
                                    onTogglePin: { clipboard.togglePin(entry) },
                                    onDelete: { clipboard.remove(entry) }
                                )
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(width: 298)
                    .frame(maxHeight: .infinity)

                    // RIGHT COLUMN: Full scrollable content preview
                    if let item = previewItem {
                        ClipboardPreviewPane(
                            entry: item,
                            isCopied: clipboard.copiedItemID == item.id,
                            onCopy: { clipboard.copyToPasteboard(item) },
                            onTogglePin: { clipboard.togglePin(item) }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    let onHoverChanged: (Bool) -> Void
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
        .onHover(perform: onHoverChanged)
    }
}

private struct ClipboardPreviewPane: View {
    let entry: ClipboardEntry
    let isCopied: Bool
    let onCopy: () -> Void
    let onTogglePin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: entry.systemImageName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))

                Text(entry.detailHint)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))

                Text("· \(entry.relativeTimeString)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.40))

                Spacer()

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
                if entry.kind == .image, let data = entry.imageData, let nsImage = NSImage(data: data) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 165)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(entry.fullText ?? entry.preview)
                        .font(.system(size: 11, design: entry.kind == .url ? .monospaced : .default))
                        .foregroundStyle(.white.opacity(0.88))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button(action: onCopy) {
                HStack(spacing: 5) {
                    Image(systemName: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(isCopied ? "已复制到剪贴板" : "复制内容")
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
}
