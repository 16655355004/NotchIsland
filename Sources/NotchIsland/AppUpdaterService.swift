import AppKit
import Combine
import CryptoKit
import Foundation

struct AppReleaseInfo: Equatable, Sendable {
    let tagName: String
    let version: String
    let htmlURL: URL
    let zipDownloadURL: URL
    let sha256DownloadURL: URL?
    let releaseNotes: String
}

enum AppUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(AppReleaseInfo)
    case downloading(version: String, progress: Double)
    case verifying(version: String)
    case readyToRestart(AppReleaseInfo)
    case installing(version: String)
    case failed(String)
}

private struct StagedUpdateInfo: Sendable {
    let release: AppReleaseInfo
    let newAppURL: URL
    let stageBase: URL
}

/// Zero-dependency native self-updater powered by GitHub Releases API + CryptoKit SHA-256 verification
/// + detached atomic `.app` swap & relaunch script.
///
/// Key advantages:
/// - Files downloaded via in-app `URLSession` do NOT receive browser `com.apple.quarantine` attributes,
///   so updating an already-installed NotchIsland restarts smoothly without Gatekeeper popups.
/// - Gracefully falls back to opening the Release page when running from a read-only DMG or debug binary.
@MainActor
final class AppUpdaterService: ObservableObject {
    nonisolated static let repoOwner = "16655355004"
    nonisolated static let repoName = "NotchIsland"
    nonisolated static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    nonisolated static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!

    @Published private(set) var status: AppUpdateStatus = .idle
    @Published var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: autoCheckKey)
            if autoCheckEnabled {
                if scheduledCheckTimer == nil {
                    start()
                }
                if case .available(let release) = status, canSelfReplaceCurrentBundle {
                    downloadAndStage(release, silent: true)
                }
            } else {
                initialCheckWorkItem?.cancel()
                initialCheckWorkItem = nil
                scheduledCheckTimer?.invalidate()
                scheduledCheckTimer = nil
            }
        }
    }

    var onBeforeRelaunchTerminate: (() -> Void)?

    private let autoCheckKey = "com.dwh.NotchIsland.autoCheckUpdates"
    private let lastCheckKey = "com.dwh.NotchIsland.lastUpdateCheckTimestamp"
    private let skippedVersionKey = "com.dwh.NotchIsland.skippedUpdateVersion"
    private let checkInterval: TimeInterval = 2 * 3600 // 2 hours (well below GitHub unauthenticated rate limits)

    private var scheduledCheckTimer: Timer?
    private var initialCheckWorkItem: DispatchWorkItem?
    private var activeDownloadSession: URLSession?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadDelegate: ProgressDownloadDelegate?
    private var stagedUpdate: StagedUpdateInfo?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.9.11"
    }

    var expectedBundleID: String {
        Bundle.main.bundleIdentifier ?? "com.dwh.NotchIsland"
    }

    var availableRelease: AppReleaseInfo? {
        if case .available(let info) = status { return info }
        return nil
    }

    var readyRelease: AppReleaseInfo? {
        if case .readyToRestart(let info) = status { return info }
        return nil
    }

    /// Whether the app is running as a writable `.app` bundle that supports in-place atomic replacement.
    var canSelfReplaceCurrentBundle: Bool {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") else { return false }
        if bundlePath.hasPrefix("/Volumes/") { return false }
        let parentDir = URL(fileURLWithPath: bundlePath).deletingLastPathComponent().path
        return FileManager.default.isWritableFile(atPath: parentDir)
    }

    init() {
        if UserDefaults.standard.object(forKey: autoCheckKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = UserDefaults.standard.bool(forKey: autoCheckKey)
        }
        Self.cleanupStaleUpdateDirectories()
    }

    func start() {
        guard autoCheckEnabled else { return }

        // Check once 8 seconds after launch if >= 2h elapsed since last check
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.checkForUpdatesIfDue()
            }
        }
        initialCheckWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)

        // Periodic check every 2 hours
        let timer = Timer.scheduledTimer(withTimeInterval: 2 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkForUpdatesIfDue()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scheduledCheckTimer = timer
    }

    func stop() {
        initialCheckWorkItem?.cancel()
        initialCheckWorkItem = nil
        scheduledCheckTimer?.invalidate()
        scheduledCheckTimer = nil
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        downloadDelegate = nil
    }

    func checkForUpdatesIfDue() {
        guard autoCheckEnabled else { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        let now = Date().timeIntervalSince1970
        guard now - last >= checkInterval else { return }
        checkForUpdates(userInitiated: false)
    }

    func skipVersion(_ version: String) {
        UserDefaults.standard.set(version, forKey: skippedVersionKey)
        status = .idle
    }

    func checkForUpdates(userInitiated: Bool) {
        switch status {
        case .checking, .downloading, .verifying, .installing:
            return
        case .readyToRestart(let stagedRelease):
            // Already downloaded & verified the latest version; if user manually clicked check,
            // keep it ready unless a newer release exists.
            if !userInitiated { return }
            _ = stagedRelease
        default:
            break
        }

        if userInitiated {
            status = .checking
        }

        let currentVer = currentVersion
        let skippedVer = UserDefaults.standard.string(forKey: skippedVersionKey)

        Task.detached(priority: .utility) {
            let result = await Self.fetchLatestRelease()
            await MainActor.run { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)

                switch result {
                case .success(let release):
                    if Self.isVersion(release.version, newerThan: currentVer) {
                        // Already staged this exact version — restore readyToRestart immediately
                        if let staged = self.stagedUpdate,
                           staged.release.version == release.version,
                           FileManager.default.fileExists(atPath: staged.newAppURL.path) {
                            self.status = .readyToRestart(staged.release)
                            return
                        }

                        if !userInitiated && skippedVer == release.version {
                            self.status = .idle
                        } else if self.autoCheckEnabled && self.canSelfReplaceCurrentBundle {
                            // Automatically download & verify in background; wait for user to click Restart
                            self.downloadAndStage(release, silent: !userInitiated)
                        } else {
                            self.status = .available(release)
                        }
                    } else {
                        self.clearStagedUpdate()
                        self.status = userInitiated ? .upToDate : .idle
                        if userInitiated {
                            Task { [weak self] in
                                try? await Task.sleep(for: .seconds(3.0))
                                if case .upToDate = self?.status {
                                    self?.status = .idle
                                }
                            }
                        }
                    }

                case .failure(let message):
                    if let staged = self.stagedUpdate, FileManager.default.fileExists(atPath: staged.newAppURL.path) {
                        self.status = .readyToRestart(staged.release)
                    } else if userInitiated {
                        self.status = .failed(message)
                    } else if case .checking = self.status {
                        self.status = .idle
                    }
                }
            }
        }
    }

    /// Downloads, verifies (SHA-256 + Bundle ID + codesign + Team ID), and stages the update
    /// without restarting automatically — transitions to `.readyToRestart` for manual one-click restart.
    func downloadAndStage(_ release: AppReleaseInfo, silent: Bool = false) {
        if let staged = stagedUpdate,
           staged.release.version == release.version,
           FileManager.default.fileExists(atPath: staged.newAppURL.path) {
            status = .readyToRestart(staged.release)
            return
        }

        guard canSelfReplaceCurrentBundle else {
            if !silent {
                NSWorkspace.shared.open(release.htmlURL)
                status = .failed("当前运行位置不支持原地替换，已打开下载页")
            } else {
                status = .available(release)
            }
            return
        }

        guard ShellSecurity.isTrustedGitHubReleaseURL(release.zipDownloadURL),
              let shaURL = release.sha256DownloadURL,
              ShellSecurity.isTrustedGitHubReleaseURL(shaURL) else {
            status = silent ? .available(release) : .failed("更新来源或校验文件不安全，已中止下载")
            return
        }

        clearStagedUpdate()
        status = .downloading(version: release.version, progress: 0.02)

        let stageBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchIslandUpdate-\(UUID().uuidString)", isDirectory: true)
        let localZipURL = stageBase.appendingPathComponent("NotchIsland-\(release.version).zip")

        let delegate = ProgressDownloadDelegate(
            destinationStageDir: stageBase,
            destinationZipURL: localZipURL,
            onProgress: { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let ver, _) = self.status {
                        self.status = .downloading(version: ver, progress: min(max(fraction, 0.02), 0.99))
                    }
                }
            },
            onFinish: { [weak self] savedZipURL, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeDownloadTask = nil
                    self.activeDownloadSession?.finishTasksAndInvalidate()
                    self.activeDownloadSession = nil
                    self.downloadDelegate = nil

                    if let error {
                        try? FileManager.default.removeItem(at: stageBase)
                        self.status = silent ? .available(release) : .failed("下载更新失败：\(error.localizedDescription)")
                        return
                    }
                    guard let savedZipURL else {
                        try? FileManager.default.removeItem(at: stageBase)
                        self.status = silent ? .available(release) : .failed("下载文件为空")
                        return
                    }

                    self.verifyAndStageUpdate(release: release, localZipURL: savedZipURL, stageBase: stageBase, silent: silent)
                }
            }
        )

        self.downloadDelegate = delegate
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        self.activeDownloadSession = session
        var req = URLRequest(url: release.zipDownloadURL)
        req.setValue("NotchIsland/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.activeDownloadTask = task
        task.resume()
    }

    private func verifyAndStageUpdate(release: AppReleaseInfo, localZipURL: URL, stageBase: URL, silent: Bool) {
        status = .verifying(version: release.version)

        let targetAppPath = Bundle.main.bundlePath
        let expectedBID = expectedBundleID

        Task.detached(priority: .utility) {
            do {
                // 1. Mandatory SHA-256 verification (fail closed if missing or mismatched)
                guard let shaURL = release.sha256DownloadURL,
                      ShellSecurity.isTrustedGitHubReleaseURL(shaURL) else {
                    throw UpdaterError.missingChecksum
                }
                let expectedHash = try await Self.fetchExpectedSHA256(from: shaURL)
                let actualHash = try Self.computeFileSHA256(at: localZipURL)
                guard expectedHash.lowercased() == actualHash.lowercased() else {
                    throw UpdaterError.checksumMismatch
                }

                // 2. Unpack ZIP with native `ditto`
                let extractDir = stageBase.appendingPathComponent("extracted", isDirectory: true)
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-x", "-k", localZipURL.path, extractDir.path]
                unzip.standardOutput = FileHandle.nullDevice
                unzip.standardError = FileHandle.nullDevice
                try unzip.run()
                unzip.waitUntilExit()
                guard unzip.terminationStatus == 0 else {
                    throw UpdaterError.extractFailed
                }

                // 3. Locate extracted `NotchIsland.app` and verify bundle metadata + code signature
                guard let newAppURL = Self.findAppBundle(in: extractDir) else {
                    throw UpdaterError.appNotFoundInArchive
                }

                let plistURL = newAppURL.appendingPathComponent("Contents/Info.plist")
                guard let plistData = try? Data(contentsOf: plistURL),
                      let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                      let bundleID = plist["CFBundleIdentifier"] as? String,
                      bundleID == expectedBID else {
                    throw UpdaterError.invalidBundleMetadata
                }

                try Self.verifyCodeSignature(newAppURL: newAppURL, currentAppPath: targetAppPath)

                // Remove downloaded ZIP to save disk space; keep verified extracted `.app` ready for instant swap
                try? FileManager.default.removeItem(at: localZipURL)

                let staged = StagedUpdateInfo(release: release, newAppURL: newAppURL, stageBase: stageBase)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.stagedUpdate = staged
                    self.status = .readyToRestart(release)
                }
            } catch {
                try? FileManager.default.removeItem(at: stageBase)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.status = silent ? .available(release) : .failed("更新校验失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// Invoked explicitly by the user clicking "重启更新": re-verifies the staged bundle signature
    /// immediately before atomic swap and relaunches into the new version.
    func applyStagedUpdateAndRestart() {
        guard let staged = stagedUpdate else {
            if let release = availableRelease {
                downloadAndStage(release, silent: false)
            }
            return
        }

        guard FileManager.default.fileExists(atPath: staged.newAppURL.path) else {
            let release = staged.release
            clearStagedUpdate()
            downloadAndStage(release, silent: false)
            return
        }

        status = .installing(version: staged.release.version)

        let targetAppPath = Bundle.main.bundlePath
        let currentPID = ProcessInfo.processInfo.processIdentifier

        Task.detached(priority: .userInitiated) {
            do {
                // Re-verify code signature right before swap to eliminate any local staging tampering window
                try Self.verifyCodeSignature(newAppURL: staged.newAppURL, currentAppPath: targetAppPath)

                let scriptURL = staged.stageBase.appendingPathComponent("apply_update.sh")
                let backupPath = staged.stageBase.appendingPathComponent("NotchIsland-backup.app").path
                let scriptContent = """
                #!/bin/sh
                set -e
                OLD_PID="$1"
                TARGET_APP="$2"
                NEW_APP="$3"
                BACKUP_APP="$4"
                STAGE_DIR="$5"

                # Wait up to 10s for the old NotchIsland instance to terminate cleanly & release its lock
                i=0
                while kill -0 "$OLD_PID" 2>/dev/null && [ $i -lt 50 ]; do
                    sleep 0.2
                    i=$((i + 1))
                done

                # Atomic backup & replace with automatic rollback on failure
                if [ -d "$TARGET_APP" ]; then
                    mv "$TARGET_APP" "$BACKUP_APP"
                fi

                if mv "$NEW_APP" "$TARGET_APP"; then
                    /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
                    /usr/bin/open -a "$TARGET_APP"
                    rm -rf "$STAGE_DIR" 2>/dev/null || true
                else
                    if [ -d "$BACKUP_APP" ]; then
                        mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
                    fi
                    exit 1
                fi
                """
                guard let scriptData = scriptContent.data(using: .utf8) else {
                    throw UpdaterError.extractFailed
                }
                try SecureFileWriter.writeAtomically(scriptData, to: scriptURL, permissions: 0o700)

                let launcher = Process()
                launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
                launcher.arguments = [
                    scriptURL.path,
                    "\(currentPID)",
                    targetAppPath,
                    staged.newAppURL.path,
                    backupPath,
                    staged.stageBase.path
                ]
                launcher.standardInput = FileHandle.nullDevice
                launcher.standardOutput = FileHandle.nullDevice
                launcher.standardError = FileHandle.nullDevice
                try launcher.run()

                await MainActor.run { [weak self] in
                    self?.onBeforeRelaunchTerminate?()
                    NSApp.terminate(nil)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.clearStagedUpdate()
                    self?.status = .failed("重启替换失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func clearStagedUpdate() {
        if let staged = stagedUpdate {
            try? FileManager.default.removeItem(at: staged.stageBase)
            stagedUpdate = nil
        }
    }

    nonisolated private static func cleanupStaleUpdateDirectories() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("NotchIslandUpdate-") {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Networking, Checksum & Semantic Version Helpers
    enum UpdaterError: LocalizedError {
        case missingChecksum
        case checksumMismatch
        case extractFailed
        case appNotFoundInArchive
        case invalidBundleMetadata
        case invalidCodeSignature

        var errorDescription: String? {
            switch self {
            case .missingChecksum: return "更新缺少 SHA-256 校验文件，已中止安装"
            case .checksumMismatch: return "SHA-256 校验未通过，已中止安装"
            case .extractFailed: return "解压更新包失败"
            case .appNotFoundInArchive: return "更新包中未找到 NotchIsland.app"
            case .invalidBundleMetadata: return "新版本应用 Bundle ID 不匹配"
            case .invalidCodeSignature: return "新版本代码签名或证书身份校验失败，已中止安装"
            }
        }
    }

    private enum LatestFetchResult: Sendable {
        case success(AppReleaseInfo)
        case failure(String)
    }

    nonisolated private static func fetchLatestRelease() async -> LatestFetchResult {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 12
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("NotchIsland-Updater", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failure("检查更新失败 (HTTP \(http.statusCode))")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String,
                  let htmlStr = json["html_url"] as? String,
                  let htmlURL = URL(string: htmlStr),
                  let assets = json["assets"] as? [[String: Any]] else {
                return .failure("无法解析 Release 数据")
            }

            let version = normalizeVersion(tagName)
            let notes = (json["body"] as? String) ?? ""

            var zipURL: URL?
            var shaURL: URL?
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let urlStr = asset["browser_download_url"] as? String,
                      let url = URL(string: urlStr),
                      ShellSecurity.isTrustedGitHubReleaseURL(url) else { continue }
                if name.hasSuffix(".zip") && name.localizedCaseInsensitiveContains("NotchIsland") {
                    zipURL = url
                } else if name.hasSuffix(".zip.sha256") && name.localizedCaseInsensitiveContains("NotchIsland") {
                    shaURL = url
                }
            }

            guard let finalZipURL = zipURL,
                  let finalShaURL = shaURL,
                  ShellSecurity.isTrustedGitHubReleaseURL(htmlURL) else {
                return .failure("最新 Release 缺少受信任的 ZIP 更新包或 SHA-256 校验文件")
            }

            return .success(AppReleaseInfo(
                tagName: tagName,
                version: version,
                htmlURL: htmlURL,
                zipDownloadURL: finalZipURL,
                sha256DownloadURL: finalShaURL,
                releaseNotes: notes
            ))
        } catch {
            return .failure("网络异常：\(error.localizedDescription)")
        }
    }

    nonisolated private static func fetchExpectedSHA256(from url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("NotchIsland-Updater", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let text = String(data: data, encoding: .utf8) ?? ""
        let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .first
            .map(String.init) ?? ""
        let hexChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard token.count == 64,
              token.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else {
            throw UpdaterError.checksumMismatch
        }
        return token
    }

    /// Verifies the downloaded app bundle's code signature (`codesign --verify --deep --strict`)
    /// and ensures its Team ID matches the currently running app when signed with a certificate.
    nonisolated private static func verifyCodeSignature(newAppURL: URL, currentAppPath: String) throws {
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", newAppURL.path]
        verify.standardOutput = FileHandle.nullDevice
        verify.standardError = FileHandle.nullDevice
        try verify.run()
        verify.waitUntilExit()
        guard verify.terminationStatus == 0 else {
            throw UpdaterError.invalidCodeSignature
        }

        if let currentTeamID = readSigningTeamID(forAppAt: currentAppPath), !currentTeamID.isEmpty {
            let newTeamID = readSigningTeamID(forAppAt: newAppURL.path)
            guard newTeamID == currentTeamID else {
                throw UpdaterError.invalidCodeSignature
            }
        }
    }

    nonisolated private static func readSigningTeamID(forAppAt path: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["-dv", "--verbose=2", path]
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        for line in output.split(separator: "\n") {
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if value != "not set" && !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    nonisolated static func computeFileSHA256(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "NotchIsland.app" {
                return url
            }
            if url.pathExtension == "app" {
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    nonisolated static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    nonisolated static func isVersion(_ remote: String, newerThan current: String) -> Bool {
        let rParts = normalizeVersion(remote).split(separator: ".").map { Int($0) ?? 0 }
        let cParts = normalizeVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(rParts.count, cParts.count)
        for i in 0..<count {
            let r = i < rParts.count ? rParts[i] : 0
            let c = i < cParts.count ? cParts[i] : 0
            if r != c {
                return r > c
            }
        }
        return false
    }
}

private final class ProgressDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationStageDir: URL
    private let destinationZipURL: URL
    private let onProgress: @Sendable (Double) -> Void
    private let onFinish: @Sendable (URL?, Error?) -> Void
    private let lock = NSLock()
    private var didFinish = false

    init(
        destinationStageDir: URL,
        destinationZipURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping @Sendable (URL?, Error?) -> Void
    ) {
        self.destinationStageDir = destinationStageDir
        self.destinationZipURL = destinationZipURL
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        lock.unlock()

        // Must copy synchronously before URLSession deletes `location` upon delegate return
        do {
            try FileManager.default.createDirectory(at: destinationStageDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destinationZipURL.path) {
                try FileManager.default.removeItem(at: destinationZipURL)
            }
            try FileManager.default.copyItem(at: location, to: destinationZipURL)
            onFinish(destinationZipURL, nil)
        } catch {
            onFinish(nil, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        lock.unlock()
        onFinish(nil, error)
    }
}
