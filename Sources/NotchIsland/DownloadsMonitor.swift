import AppKit
import Combine
import Foundation

struct DownloadedFileEvent: Equatable, Identifiable {
    let id: UUID
    let url: URL
    let fileName: String
    let fileSizeText: String
    let detectedAt: Date
    let isPreview: Bool

    init(url: URL, isPreview: Bool = false) {
        self.id = UUID()
        self.url = url.standardizedFileURL
        self.fileName = url.lastPathComponent
        self.detectedAt = Date()
        self.isPreview = isPreview
        self.fileSizeText = Self.formatSize(for: url)
    }

    static func formatSize(for url: URL) -> String {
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

/// Zero-dependency native monitor for `~/Downloads` that detects completed browser downloads
/// (Chrome, Safari, Arc, Edge, Firefox, Brave, etc.), adds them to the File Shelf, and pops
/// a draggable Dynamic Island capsule directly from the notch.
@MainActor
final class DownloadsMonitor: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            if isEnabled {
                start()
            } else {
                stop()
            }
        }
    }

    @Published private(set) var recentDownloads: [DownloadedFileEvent] = []

    var onDownloadCompleted: ((DownloadedFileEvent) -> Void)?

    private let enabledKey = "com.dwh.NotchIsland.downloadsMonitorEnabled"
    private let downloadsURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)

    private var dirFD: CInt = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var activeTempPollTimer: Timer?
    private var knownEntries: Set<String> = []
    private var pendingStabilityChecks: [String: (size: Int64, attempts: Int)] = [:]
    private var startedAt: Date = Date()
    private var isRunning = false

    private static let temporaryExtensions: Set<String> = [
        "crdownload",
        "download",
        "part",
        "tmp",
        "opdownload",
        "filepart",
        "aria2",
        "ut",
        "!ut",
        "bc!",
        "partial",
        "downloading"
    ]

    init() {
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        }
    }

    func start() {
        guard isEnabled, !isRunning else { return }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: downloadsURL.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }

        // Seed existing entries so historical files never trigger popups at launch
        startedAt = Date()
        knownEntries = Set(listVisibleFilenames())
        pendingStabilityChecks.removeAll()

        let fd = open(downloadsURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: DispatchQueue.main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduleScan(delay: 0.25)
            }
        }
        source.setCancelHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.dirFD >= 0 {
                    close(self.dirFD)
                    self.dirFD = -1
                }
            }
        }
        source.resume()
        dirSource = source
        isRunning = true
    }

    func stop() {
        isRunning = false
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        activeTempPollTimer?.invalidate()
        activeTempPollTimer = nil
        pendingStabilityChecks.removeAll()

        if let source = dirSource {
            source.cancel()
            dirSource = nil
        } else if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }
    }

    /// Returns the most recently modified real file in `~/Downloads` (for manual grab button)
    func grabLatestDownloadURL() -> URL? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let candidates: [(URL, Date)] = urls.compactMap { url in
            let name = url.lastPathComponent
            guard !Self.isIgnoredOrTemporary(filename: name) else { return nil }
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modDate = vals.contentModificationDate else {
                return nil
            }
            return (url, modDate)
        }

        return candidates.max(by: { $0.1 < $1.1 })?.0
    }

    private func scheduleScan(delay: TimeInterval) {
        guard isRunning, isEnabled else { return }
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.scanDownloadsFolder()
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scanDownloadsFolder() {
        guard isRunning, isEnabled else { return }

        let currentNames = Set(listVisibleFilenames())
        // Clean out deleted files from knownEntries so re-downloading the same filename is detected
        knownEntries = knownEntries.intersection(currentNames)
        pendingStabilityChecks = pendingStabilityChecks.filter { currentNames.contains($0.key) }

        var hasActiveTempDownloads = false
        let newNames = currentNames.subtracting(knownEntries)

        for name in newNames.sorted() {
            if Self.isIgnoredOrTemporary(filename: name) {
                if Self.isTemporaryDownloadName(name) {
                    hasActiveTempDownloads = true
                } else {
                    knownEntries.insert(name)
                }
                continue
            }

            let fileURL = downloadsURL.appendingPathComponent(name)
            guard let vals = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]) else {
                continue
            }

            // Skip ancient files if directory listing was momentarily unavailable at startup
            if let modDate = vals.contentModificationDate,
               modDate.timeIntervalSince(startedAt) < -15 {
                knownEntries.insert(name)
                continue
            }

            let isDir = vals.isDirectory == true
            let currentSize = Int64(vals.fileSize ?? 0)

            // Wait one stability cycle (~350ms) so writers finish flushing and zero-byte stubs settle
            if let prev = pendingStabilityChecks[name] {
                let isStable = isDir || (currentSize > 0 && currentSize == prev.size)
                if isStable || prev.attempts >= 6 {
                    pendingStabilityChecks.removeValue(forKey: name)
                    knownEntries.insert(name)
                    if isDir || currentSize > 0 {
                        emitCompletedDownload(url: fileURL)
                    }
                } else {
                    pendingStabilityChecks[name] = (size: currentSize, attempts: prev.attempts + 1)
                    hasActiveTempDownloads = true
                }
            } else {
                pendingStabilityChecks[name] = (size: currentSize, attempts: 1)
                hasActiveTempDownloads = true
            }
        }

        // Also check if any existing temporary download file is still present
        if !hasActiveTempDownloads {
            hasActiveTempDownloads = currentNames.contains { Self.isTemporaryDownloadName($0) }
        }

        if hasActiveTempDownloads || !pendingStabilityChecks.isEmpty {
            ensureActivePolling()
        } else {
            stopActivePolling()
        }
    }

    private func emitCompletedDownload(url: URL) {
        let event = DownloadedFileEvent(url: url)
        recentDownloads.removeAll { $0.url == event.url }
        recentDownloads.insert(event, at: 0)
        if recentDownloads.count > 10 {
            recentDownloads = Array(recentDownloads.prefix(10))
        }
        onDownloadCompleted?(event)
    }

    private func ensureActivePolling() {
        guard activeTempPollTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scanDownloadsFolder()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        activeTempPollTimer = timer
    }

    private func stopActivePolling() {
        activeTempPollTimer?.invalidate()
        activeTempPollTimer = nil
    }

    private func listVisibleFilenames() -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: downloadsURL.path) else {
            return []
        }
        return names.filter { !$0.hasPrefix(".") }
    }

    private static func isTemporaryDownloadName(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        if lower.hasPrefix(".com.google.chrome.") || lower.hasPrefix(".org.chromium.") {
            return true
        }
        let ext = (filename as NSString).pathExtension.lowercased()
        return temporaryExtensions.contains(ext)
    }

    private static func isIgnoredOrTemporary(filename: String) -> Bool {
        if filename.hasPrefix(".") || filename == ".localized" {
            return true
        }
        return isTemporaryDownloadName(filename)
    }
}
