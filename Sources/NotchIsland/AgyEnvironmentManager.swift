import AppKit
import Combine
import Foundation

/// Detects whether Antigravity Desktop App and the official `agy` CLI are installed,
/// prompts users to download Antigravity if absent, and supports user-consented
/// one-click installation of the official `agy` CLI via `https://antigravity.google/cli/install.sh`.
@MainActor
final class AgyEnvironmentManager: ObservableObject {
    static let officialDownloadURL = URL(string: "https://antigravity.google/download/")!
    static let officialCliInstallCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    @Published private(set) var isAntigravityAppInstalled: Bool = false
    @Published private(set) var antigravityAppURL: URL?
    @Published private(set) var agyCliPath: String?
    @Published private(set) var isInstallingCli: Bool = false
    @Published private(set) var installStatusText: String = ""
    @Published private(set) var installErrorMessage: String?
    @Published private(set) var installSucceededNotice: String?

    var onCliInstalled: (() -> Void)?

    private var installProcess: Process?
    private var installTimeoutTask: Task<Void, Never>?
    private var clearNoticeTask: Task<Void, Never>?

    var isCliInstalled: Bool {
        agyCliPath != nil
    }

    var needsAnySetup: Bool {
        !isAntigravityAppInstalled || !isCliInstalled
    }

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        let appURL = Self.locateAntigravityApp()
        antigravityAppURL = appURL
        isAntigravityAppInstalled = (appURL != nil)
        agyCliPath = Self.locateAgyCli()
    }

    func openAntigravityDownloadPage() {
        NSWorkspace.shared.open(Self.officialDownloadURL)
    }

    func openTerminalForAgyLogin() {
        let cliPath = agyCliPath ?? "\(NSHomeDirectory())/.local/bin/agy"
        let shellCmd = ShellSecurity.posixSingleQuote(cliPath)
        let escapedForAppleScript = ShellSecurity.appleScriptEscape(shellCmd)
        let script = """
        tell application "Terminal"
            activate
            do script "\(escapedForAppleScript)"
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            appleScript.executeAndReturnError(&err)
        }
    }

    func cancelCliInstall() {
        installTimeoutTask?.cancel()
        installTimeoutTask = nil
        if let proc = installProcess, proc.isRunning {
            proc.terminate()
        }
        installProcess = nil
        isInstallingCli = false
        installStatusText = ""
    }

    /// Runs the official Antigravity CLI installer script ONLY after explicit user consent.
    func installCliWithUserConsent() {
        guard !isInstallingCli else { return }

        isInstallingCli = true
        installErrorMessage = nil
        installSucceededNotice = nil
        installStatusText = "正在从 antigravity.google 下载官方 CLI 安装脚本…"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = ["-lc", Self.officialCliInstallCommand]
        proc.standardInput = FileHandle.nullDevice

        proc.environment = AgyProcessEnvironment.sanitizedEnvironment()

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        let logCollector = EnvInstallLogBuffer()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let latestLine = logCollector.appendAndLatestLine(chunk) {
                Task { @MainActor [weak self] in
                    guard let self, self.isInstallingCli else { return }
                    self.installStatusText = String(latestLine.prefix(88))
                }
            }
        }

        // 90-second safety timeout managed cleanly on MainActor
        installTimeoutTask?.cancel()
        installTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled else { return }
            self?.cancelCliInstall()
            self?.installErrorMessage = "安装超时（超过 90 秒），请检查网络连接"
        }

        proc.terminationHandler = { [weak self] finishedProc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let fullOutput = logCollector.allText()

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.installTimeoutTask?.cancel()
                self.installTimeoutTask = nil
                self.installProcess = nil
                self.isInstallingCli = false
                self.refreshStatus()

                if finishedProc.terminationStatus == 0, self.isCliInstalled {
                    self.installStatusText = ""
                    self.installErrorMessage = nil
                    self.showSuccessNotice("官方 agy CLI 已安装完成")
                    self.onCliInstalled?()
                } else {
                    self.installStatusText = ""
                    let tail = fullOutput
                        .split(separator: "\n")
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .last ?? ""
                    if !self.isCliInstalled && finishedProc.terminationStatus == 0 {
                        self.installErrorMessage = "安装脚本已执行，但未在 ~/.local/bin/agy 检测到可执行文件，请检查终端 PATH"
                    } else if !tail.isEmpty {
                        self.installErrorMessage = "安装失败：\(String(tail.prefix(96)))"
                    } else {
                        self.installErrorMessage = "安装失败（退出码 \(finishedProc.terminationStatus)），请检查网络连接"
                    }
                }
            }
        }

        self.installProcess = proc
        do {
            try proc.run()
        } catch {
            installTimeoutTask?.cancel()
            installTimeoutTask = nil
            pipe.fileHandleForReading.readabilityHandler = nil
            installProcess = nil
            isInstallingCli = false
            installStatusText = ""
            installErrorMessage = "无法启动安装进程：\(error.localizedDescription)"
        }
    }

    private func showSuccessNotice(_ message: String) {
        installSucceededNotice = message
        clearNoticeTask?.cancel()
        clearNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            self?.installSucceededNotice = nil
        }
    }

    // MARK: - Accurate Native Detection (Zero Permissions)
    nonisolated static func locateAntigravityApp() -> URL? {
        let bundleIDs = [
            "com.google.antigravity",
            "com.google.Antigravity"
        ]
        for bid in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid),
               FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let fallbackPaths = [
            "/Applications/Antigravity.app",
            "/Applications/Google Antigravity.app",
            "\(home)/Applications/Antigravity.app",
            "\(home)/Applications/Google Antigravity.app"
        ]
        for path in fallbackPaths where fm.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    nonisolated static func locateAgyCli() -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let fixedCandidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        if let hit = fixedCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            return hit
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }
}

private final class EnvInstallLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndLatestLine(_ chunk: Data) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if buffer.count < 65_536 {
            buffer.append(chunk)
        }
        guard let str = String(data: chunk, encoding: .utf8) else { return nil }
        let cleaned = str.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
        return cleaned
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .last
    }

    func allText() -> String {
        lock.lock()
        defer { lock.unlock() }
        let raw = String(data: buffer, encoding: .utf8) ?? ""
        return raw.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
    }
}
