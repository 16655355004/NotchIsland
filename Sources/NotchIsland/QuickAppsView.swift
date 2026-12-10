import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct QuickAppItem: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var path: String
    var bundleID: String?

    init(name: String, path: String, bundleID: String? = nil) {
        self.id = bundleID ?? path
        self.name = name
        self.path = path
        self.bundleID = bundleID
    }
}

@MainActor
final class QuickAppsStore: ObservableObject {
    @Published private(set) var apps: [QuickAppItem] = []

    private let storageKey = "com.dwh.NotchIsland.quickApps"
    private let seededKey = "com.dwh.NotchIsland.quickAppsSeeded"
    private var iconCache: [String: NSImage] = [:]

    init() {
        load()
    }

    func icon(for item: QuickAppItem) -> NSImage {
        if let cached = iconCache[item.path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: item.path)
        img.size = NSSize(width: 48, height: 48)
        iconCache[item.path] = img
        return img
    }

    func launch(_ item: QuickAppItem) {
        let url = URL(fileURLWithPath: item.path)
        guard FileManager.default.fileExists(atPath: item.path) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
    }

    func addApps(urls: [URL]) {
        var changed = false
        for url in urls {
            let path = url.path
            guard path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path) else { continue }
            let bundle = Bundle(url: url)
            let bundleID = bundle?.bundleIdentifier
            let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent

            let item = QuickAppItem(name: displayName, path: path, bundleID: bundleID)
            if !apps.contains(where: { $0.id == item.id || $0.path == item.path }) {
                apps.append(item)
                changed = true
            }
        }
        if changed {
            save()
        }
    }

    func remove(_ item: QuickAppItem) {
        apps.removeAll { $0.id == item.id }
        save()
    }

    func presentAddAppPicker(onBeforeModal: () -> Void, onAfterModal: () -> Void) {
        onBeforeModal()
        let panel = NSOpenPanel()
        panel.title = "选择要添加到快捷启动的应用"
        panel.prompt = "添加"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        if response == .OK {
            addApps(urls: panel.urls)
        }
        onAfterModal()
    }

    func runningAddableApps() -> [QuickAppItem] {
        let existingPaths = Set(apps.map(\.path))
        let existingIDs = Set(apps.compactMap(\.bundleID))
        let ownBundleID = Bundle.main.bundleIdentifier

        return NSWorkspace.shared.runningApplications
            .filter { app in
                guard app.activationPolicy == .regular,
                      let url = app.bundleURL,
                      url.path.hasSuffix(".app") else { return false }
                if let bid = app.bundleIdentifier {
                    if bid == ownBundleID || existingIDs.contains(bid) { return false }
                }
                return !existingPaths.contains(url.path)
            }
            .map { app in
                let url = app.bundleURL!
                let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
                return QuickAppItem(name: name, path: url.path, bundleID: app.bundleIdentifier)
            }
    }

    func addItem(_ item: QuickAppItem) {
        guard !apps.contains(where: { $0.id == item.id || $0.path == item.path }) else { return }
        apps.append(item)
        save()
    }

    // MARK: - Persistence & Default Seeding
    private func load() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([QuickAppItem].self, from: data) {
            apps = decoded.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !apps.isEmpty || UserDefaults.standard.bool(forKey: seededKey) {
                return
            }
        }

        // First-time smart defaults: only include apps actually installed on this Mac
        let candidates: [(path: String, fallbackName: String)] = [
            ("/Applications/Antigravity.app", "Antigravity"),
            ("/Applications/Google Chrome.app", "Chrome"),
            ("/Applications/Safari.app", "Safari"),
            ("/System/Applications/Safari.app", "Safari"),
            ("/Applications/Visual Studio Code.app", "VS Code"),
            ("/Applications/Cursor.app", "Cursor"),
            ("/Applications/WeChat.app", "微信"),
            ("/Applications/iTerm.app", "iTerm"),
            ("/System/Applications/Utilities/Terminal.app", "终端"),
            ("/System/Applications/Notes.app", "备忘录"),
            ("/System/Applications/System Settings.app", "系统设置"),
            ("/System/Library/CoreServices/Finder.app", "访达")
        ]

        var seeded: [QuickAppItem] = []
        var seenNames = Set<String>()
        for candidate in candidates {
            guard seeded.count < 8 else { break }
            guard FileManager.default.fileExists(atPath: candidate.path) else { continue }
            let url = URL(fileURLWithPath: candidate.path)
            let bundle = Bundle(url: url)
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? candidate.fallbackName
            guard !seenNames.contains(name) else { continue }
            seenNames.insert(name)
            seeded.append(QuickAppItem(name: name, path: candidate.path, bundleID: bundle?.bundleIdentifier))
        }

        apps = seeded
        UserDefaults.standard.set(true, forKey: seededKey)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(apps) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

struct QuickAppsView: View {
    @ObservedObject var store: QuickAppsStore
    let onAppLaunched: () -> Void
    let onBeforeModal: () -> Void
    let onAfterModal: () -> Void

    @State private var hoveredID: String?
    @State private var isEditing: Bool = false

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 8) {
            // Compact header bar
            HStack(spacing: 6) {
                Text("常用应用 · \(store.apps.count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.64))

                Spacer()

                if !store.apps.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isEditing.toggle()
                        }
                    } label: {
                        Text(isEditing ? "完成" : "管理")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isEditing ? IslandTheme.blue : .white.opacity(0.68))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(isEditing ? IslandTheme.blue.opacity(0.18) : Color.white.opacity(0.07))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    store.presentAddAppPicker(onBeforeModal: onBeforeModal, onAfterModal: onAfterModal)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("添加应用")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(IslandTheme.blue.opacity(0.24))
                            .overlay(Capsule().stroke(IslandTheme.blue.opacity(0.45), lineWidth: 0.6))
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            // Scrollable 4-column app launcher grid with zero-lag AppKit grid pointer tracking
            let tileHeight: CGFloat = 72
            let gridSpacing: CGFloat = 8
            let topPad: CGFloat = 2
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: gridSpacing) {
                    ForEach(store.apps) { item in
                        appTile(item)
                            .frame(height: tileHeight)
                    }

                    addTile
                        .frame(height: tileHeight)
                }
                .padding(.vertical, topPad)
                .background(
                    ScrollGridPointerTracker(
                        itemCount: store.apps.count + 1,
                        columns: 4,
                        rowStride: tileHeight + gridSpacing,
                        columnSpacing: gridSpacing,
                        horizontalPadding: 0,
                        topPadding: topPad
                    ) { hitIndex in
                        if let hitIndex, hitIndex >= 0, hitIndex < store.apps.count {
                            let hitID = store.apps[hitIndex].id
                            if hoveredID != hitID { hoveredID = hitID }
                        } else if hitIndex == store.apps.count {
                            if hoveredID != "__add__" { hoveredID = "__add__" }
                        } else if hoveredID != nil {
                            hoveredID = nil
                        }
                    }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func appTile(_ item: QuickAppItem) -> some View {
        let isHovered = hoveredID == item.id
        return ZStack(alignment: .topTrailing) {
            Button {
                if isEditing {
                    withAnimation(.easeOut(duration: 0.15)) {
                        store.remove(item)
                    }
                } else {
                    store.launch(item)
                    onAppLaunched()
                }
            } label: {
                VStack(spacing: 5) {
                    Image(nsImage: store.icon(for: item))
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                        .scaleEffect(isHovered && !isEditing ? 1.07 : 1.0)
                        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isHovered)

                    Text(item.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(isHovered ? 0.98 : 0.80))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isHovered ? Color.white.opacity(0.11) : Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(
                                    isEditing
                                        ? IslandTheme.red.opacity(0.32)
                                        : (isHovered ? Color.white.opacity(0.18) : Color.white.opacity(0.06)),
                                    lineWidth: 0.6
                                )
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)

            if isEditing {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        store.remove(item)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.black.opacity(0.78)))
                        .overlay(Circle().stroke(Color.white.opacity(0.24), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .offset(x: -4, y: 4)
                .help("移除「\(item.name)」")
            }
        }
        .contextMenu {
            Button("打开 \(item.name)") {
                store.launch(item)
                onAppLaunched()
            }
            Divider()
            Button("从快捷移除", role: .destructive) {
                store.remove(item)
            }
        }
    }

    private var addTile: some View {
        let isHovered = hoveredID == "__add__"
        return Button {
            store.presentAddAppPicker(onBeforeModal: onBeforeModal, onAfterModal: onAfterModal)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.11 : 0.05))
                        .frame(width: 34, height: 34)
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHovered ? 0.92 : 0.55))
                }

                Text("添加")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.52))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(isHovered ? 0.28 : 0.12),
                        style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("从应用程序文件夹添加常用 App")
    }
}
