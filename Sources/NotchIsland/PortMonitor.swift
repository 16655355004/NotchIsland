import AppKit
import Darwin
import Foundation
import Combine

struct ListeningPortEntry: Identifiable, Equatable, Hashable {
    let pid: Int32
    let port: Int
    let processName: String
    let address: String
    let isDevLikely: Bool
    let isSystemProtected: Bool

    var id: String { "\(pid)-\(port)" }

    var localURLString: String {
        "http://localhost:\(port)"
    }
}

@MainActor
final class PortMonitor: ObservableObject {
    @Published private(set) var ports: [ListeningPortEntry] = []
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var statusBanner: String?
    @Published private(set) var copiedPortID: String?

    private var clearFeedbackTask: Task<Void, Never>?
    private var clearCopiedTask: Task<Void, Never>?

    func refresh() {
        guard !isScanning else { return }
        isScanning = true

        Task.detached(priority: .userInitiated) {
            let scanned = Self.scanListeningPorts()
            await MainActor.run { [weak self] in
                self?.ports = scanned
                self?.isScanning = false
            }
        }
    }

    func openURL(for entry: ListeningPortEntry) {
        guard let url = URL(string: entry.localURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    func copyURL(for entry: ListeningPortEntry) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.localURLString, forType: .string)

        copiedPortID = entry.id
        clearCopiedTask?.cancel()
        clearCopiedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copiedPortID = nil
        }
    }

    private static let gracefulOnlyDatabasePrefixes = [
        "postgres", "mysql", "mysqld", "redis", "mongod", "mariadb"
    ]

    func killEntry(_ entry: ListeningPortEntry, force: Bool = false) {
        guard !entry.isSystemProtected else {
            showBanner("系统核心进程 \(entry.processName) 已受保护")
            return
        }
        guard entry.pid != ProcessInfo.processInfo.processIdentifier else {
            showBanner("已跳过当前 NotchIsland 自身进程")
            return
        }

        let lowerName = entry.processName.lowercased()
        let isDatabase = Self.gracefulOnlyDatabasePrefixes.contains(where: { lowerName.hasPrefix($0) })
        let sig: Int32 = force ? SIGKILL : SIGTERM
        let rc = Darwin.kill(entry.pid, sig)

        if rc == 0 {
            showBanner(isDatabase && !force
                ? "已向数据库 :\(entry.port) (\(entry.processName)) 发送优雅退出信号"
                : "已清理 :\(entry.port) (\(entry.processName))")
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(isDatabase ? 700 : 350))
                // Never auto-escalate to SIGKILL for database daemons (risk of page corruption)
                if !force && !isDatabase && Darwin.kill(entry.pid, 0) == 0 {
                    _ = Darwin.kill(entry.pid, SIGKILL)
                    try? await Task.sleep(for: .milliseconds(250))
                }
                self?.refresh()
            }
        } else {
            let err = String(cString: strerror(errno))
            showBanner("无法终止 PID \(entry.pid)：\(err)")
        }
    }

    private func showBanner(_ message: String) {
        statusBanner = message
        clearFeedbackTask?.cancel()
        clearFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    nonisolated private static func scanListeningPorts() -> [ListeningPortEntry] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-iTCP", "-sTCP:LISTEN", "-P", "-n"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }

        let protectedNames: Set<String> = [
            "controlce", "controlcenter", "rapportd", "mdnsresponder",
            "launchd", "windowserver", "sharingd", "airplayxpchelper", "remotemanagement"
        ]

        let devProcessPrefixes = [
            "node", "python", "ruby", "go", "java", "cargo", "vite", "next",
            "bun", "deno", "uvicorn", "gunicorn", "nginx", "postgres", "mysql",
            "redis", "mongod", "docker", "php", "swift", "dotnet", "beam.smp",
            "esbuild", "webpack", "flask", "django", "caddy", "traefik", "ollama",
            "hugo", "jekyll", "pnpm", "yarn", "npm", "tsx", "ts-node"
        ]

        let commonDevPorts: Set<Int> = [
            80, 443, 1433, 3000, 3001, 3030, 3306, 4000, 4200, 4321,
            5000, 5001, 5173, 5174, 5432, 5500, 6379, 8000, 8001, 8080,
            8081, 8443, 8888, 9000, 9090, 9222, 11434, 27017
        ]

        var seen = Set<String>()
        var results: [ListeningPortEntry] = []

        let selfPID = ProcessInfo.processInfo.processIdentifier
        for line in output.split(separator: "\n").dropFirst() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 9 else { continue }

            let rawCommand = String(parts[0]).replacingOccurrences(of: "\\x20", with: " ")
            guard let pid = Int32(parts[1]), pid != selfPID else { continue }

            // Find the address:port token immediately before "(LISTEN)" or last token containing ":"
            let hostPortToken: String
            if parts.last == "(LISTEN)", parts.count >= 2 {
                hostPortToken = String(parts[parts.count - 2])
            } else {
                hostPortToken = String(parts.last ?? "")
            }

            guard let colonIdx = hostPortToken.lastIndex(of: ":") else { continue }
            let portStr = String(hostPortToken[hostPortToken.index(after: colonIdx)...])
            guard let port = Int(portStr) else { continue }

            let addr = String(hostPortToken[..<colonIdx])
            let dedupeKey = "\(pid)-\(port)"
            guard !seen.contains(dedupeKey) else { continue }
            seen.insert(dedupeKey)

            let lowerName = rawCommand.lowercased()
            let isProtected = protectedNames.contains(lowerName)
            let matchesDevName = devProcessPrefixes.contains(where: { lowerName.hasPrefix($0) })
            let inDevPortRange = (3000...9999).contains(port) || commonDevPorts.contains(port)
            let isDevLikely = !isProtected && (matchesDevName || inDevPortRange)

            results.append(ListeningPortEntry(
                pid: pid,
                port: port,
                processName: rawCommand,
                address: addr,
                isDevLikely: isDevLikely,
                isSystemProtected: isProtected
            ))
        }

        return results.sorted { lhs, rhs in
            if lhs.isDevLikely != rhs.isDevLikely { return lhs.isDevLikely }
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.processName < rhs.processName
        }
    }
}
