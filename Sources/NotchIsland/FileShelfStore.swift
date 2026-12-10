import AppKit
import Combine
import Foundation

struct ShelfFileItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let addedAt: Date
    let isFromDownload: Bool
    let fileSizeText: String

    init(id: UUID = UUID(), url: URL, addedAt: Date = Date(), isFromDownload: Bool = false) {
        self.id = id
        self.url = url
        self.addedAt = addedAt
        self.isFromDownload = isFromDownload
        self.fileSizeText = Self.computeFileSizeText(for: url)
    }

    var name: String {
        url.lastPathComponent
    }

    var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    var isImageFile: Bool {
        ImageOCRService.isSupportedImageURL(url)
    }

    private static func computeFileSizeText(for url: URL) -> String {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) else {
            return "文件"
        }
        if values.isDirectory == true {
            return "文件夹"
        }
        guard let size = values.fileSize else { return "文件" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

@MainActor
final class FileShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfFileItem] = []
    @Published private(set) var statusBanner: String?
    @Published private(set) var isArchiving: Bool = false
    @Published private(set) var ocrRunningItemID: UUID?

    private let maxItems = 20
    private let storageKey = "com.dwh.NotchIsland.shelfPaths"
    private let downloadPathsKey = "com.dwh.NotchIsland.shelfDownloadPaths"
    private var clearBannerTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    init() {
        loadSavedItems()
        Self.cleanupStaleTempArchives()
    }

    func icon(for item: ShelfFileItem) -> NSImage {
        let key = item.url.path
        if let cached = iconCache[key] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: key)
        img.size = NSSize(width: 32, height: 32)
        if iconCache.count > 64 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[key] = img
        return img
    }

    func addFiles(_ urls: [URL], announce: String? = nil, isFromDownload: Bool = false) {
        var addedAny = false
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { continue }

            // Deduplicate by standardized path and move to front
            let wasDownload = items.first(where: { $0.url.standardizedFileURL == url })?.isFromDownload ?? false
            items.removeAll { $0.url.standardizedFileURL == url }
            items.insert(
                ShelfFileItem(id: UUID(), url: url, addedAt: Date(), isFromDownload: isFromDownload || wasDownload),
                at: 0
            )
            addedAny = true
        }

        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        if addedAny {
            saveItems()
            if let announce {
                showBanner(announce)
            }
        }
    }

    func remove(_ item: ShelfFileItem) {
        items.removeAll { $0.id == item.id }
        saveItems()
    }

    func clearAll() {
        items.removeAll()
        saveItems()
    }

    func pruneMissingFiles() {
        let before = items.count
        items.removeAll { !$0.existsOnDisk }
        if items.count != before {
            saveItems()
        }
    }

    func revealInFinder(_ item: ShelfFileItem) {
        guard item.existsOnDisk else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func openFile(_ item: ShelfFileItem) {
        guard item.existsOnDisk else { return }
        NSWorkspace.shared.open(item.url)
    }

    func grabLatestDownload(from monitor: DownloadsMonitor) {
        guard let latest = monitor.grabLatestDownloadURL() else {
            showBanner("下载目录暂无可用文件")
            return
        }
        addFiles([latest], announce: "已抓取下载：\(latest.lastPathComponent)", isFromDownload: true)
    }

    /// Runs offline Apple Vision OCR on an image file and copies recognized text to pasteboard.
    func recognizeText(for item: ShelfFileItem) {
        guard item.isImageFile, item.existsOnDisk, ocrRunningItemID == nil else { return }
        ocrRunningItemID = item.id
        showBanner("正在离线识字…")

        let targetURL = item.url
        Task { [weak self] in
            let result = await ImageOCRService.recognizeText(fromFileURL: targetURL)
            guard let self else { return }
            self.ocrRunningItemID = nil
            switch result {
            case .success(let text):
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                self.showBanner("已识别 \(text.count) 字并复制到剪贴板")
            case .failure(let err):
                self.showBanner(err.localizedDescription)
            }
        }
    }

    func copyPath(_ item: ShelfFileItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.url.path, forType: .string)
        showBanner("已复制文件路径")
    }

    /// Share one or multiple shelf files via native macOS AirDrop
    func shareViaAirDrop(_ urls: [URL]) {
        let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else {
            showBanner("没有可隔空投送的有效文件")
            return
        }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            showBanner("当前环境不可用隔空投送")
            return
        }
        service.perform(withItems: valid)
    }

    /// Grabs the most recent screenshot from macOS's configured screenshot folder (or Desktop)
    func grabLatestScreenshot() {
        let folderURL = resolveScreenshotDirectory()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "webp"]

        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            showBanner("无法读取截图目录")
            return
        }

        let candidates: [(URL, Date)] = contents.compactMap { url in
            let ext = url.pathExtension.lowercased()
            guard imageExts.contains(ext) else { return nil }
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let modDate = vals.contentModificationDate else {
                return nil
            }
            return (url, modDate)
        }

        guard let newest = candidates.max(by: { $0.1 < $1.1 }) else {
            showBanner("未在桌面或截图目录找到图片")
            return
        }

        addFiles([newest.0], announce: "已抓取：\(newest.0.lastPathComponent)")
    }

    /// Packages all current shelf files into a single ZIP archive and pins it at the top of the shelf
    func archiveAllToZip() {
        guard !isArchiving else { return }
        let validURLs = items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !validURLs.isEmpty else { return }

        isArchiving = true
        showBanner("正在打包 ZIP…")

        Task.detached(priority: .userInitiated) {
            Self.cleanupStaleTempArchives()
            let fm = FileManager.default
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let shortID = String(UUID().uuidString.prefix(4))

            let baseTmp = fm.temporaryDirectory.appendingPathComponent("NotchIslandArchives", isDirectory: true)
            let stageDir = baseTmp.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
            let zipURL = baseTmp.appendingPathComponent("NotchIsland-\(stamp)-\(shortID).zip")

            do {
                try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
                for url in validURLs {
                    var dest = stageDir.appendingPathComponent(url.lastPathComponent)
                    var counter = 2
                    while fm.fileExists(atPath: dest.path) {
                        let stem = url.deletingPathExtension().lastPathComponent
                        let ext = url.pathExtension
                        let newName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
                        dest = stageDir.appendingPathComponent(newName)
                        counter += 1
                    }
                    try fm.copyItem(at: url, to: dest)
                }

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-c", "-k", "--sequesterRsrc", stageDir.path, zipURL.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                try proc.run()
                proc.waitUntilExit()
                try? fm.removeItem(at: stageDir)

                let ok = proc.terminationStatus == 0 && fm.fileExists(atPath: zipURL.path)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isArchiving = false
                    if ok {
                        self.addFiles([zipURL], announce: "已打包：\(zipURL.lastPathComponent)")
                    } else {
                        self.showBanner("ZIP 打包失败")
                    }
                }
            } catch {
                try? fm.removeItem(at: stageDir)
                await MainActor.run { [weak self] in
                    self?.isArchiving = false
                    self?.showBanner("ZIP 打包失败")
                }
            }
        }
    }

    nonisolated private static func cleanupStaleTempArchives() {
        let fm = FileManager.default
        let baseTmp = fm.temporaryDirectory.appendingPathComponent("NotchIslandArchives", isDirectory: true)
        guard let urls = try? fm.contentsOfDirectory(
            at: baseTmp,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for url in urls {
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let mod = vals.contentModificationDate,
               mod < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    private func resolveScreenshotDirectory() -> URL {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private func showBanner(_ text: String) {
        statusBanner = text
        clearBannerTask?.cancel()
        clearBannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    private func loadSavedItems() {
        guard let paths = UserDefaults.standard.stringArray(forKey: storageKey) else { return }
        let savedDownloads = Set(UserDefaults.standard.stringArray(forKey: downloadPathsKey) ?? [])
        let loaded = paths.compactMap { path -> ShelfFileItem? in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return ShelfFileItem(
                id: UUID(),
                url: URL(fileURLWithPath: path),
                addedAt: Date(),
                isFromDownload: savedDownloads.contains(path)
            )
        }
        items = Array(loaded.prefix(maxItems))
    }

    private func saveItems() {
        let paths = items.map { $0.url.path }
        let downloadPaths = items.filter(\.isFromDownload).map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: storageKey)
        UserDefaults.standard.set(downloadPaths, forKey: downloadPathsKey)
    }
}
