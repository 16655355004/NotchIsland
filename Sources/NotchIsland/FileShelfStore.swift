import AppKit
import Foundation
import Combine

struct ShelfFileItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let addedAt: Date

    var name: String {
        url.lastPathComponent
    }

    var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    var fileSizeText: String {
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

    private let maxItems = 20
    private let storageKey = "com.dwh.NotchIsland.shelfPaths"

    init() {
        loadSavedItems()
    }

    func addFiles(_ urls: [URL]) {
        var addedAny = false
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { continue }

            // Deduplicate by standardized path and move to front
            items.removeAll { $0.url.standardizedFileURL == url }
            items.insert(ShelfFileItem(id: UUID(), url: url, addedAt: Date()), at: 0)
            addedAny = true
        }

        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        if addedAny {
            saveItems()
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

    func copyPath(_ item: ShelfFileItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.url.path, forType: .string)
    }

    private func loadSavedItems() {
        guard let paths = UserDefaults.standard.stringArray(forKey: storageKey) else { return }
        let loaded = paths.compactMap { path -> ShelfFileItem? in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return ShelfFileItem(id: UUID(), url: URL(fileURLWithPath: path), addedAt: Date())
        }
        items = Array(loaded.prefix(maxItems))
    }

    private func saveItems() {
        let paths = items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: storageKey)
    }
}
