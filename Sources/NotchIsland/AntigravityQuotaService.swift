import Combine
import Foundation

struct AgyQuotaBucket: Identifiable, Equatable {
    let id: String
    let name: String
    let window: String // "5h" or "weekly"
    let remainingFraction: Double
    let resetDate: Date?
    let descriptionText: String

    var remainingPercent: Int {
        Int((min(max(remainingFraction, 0), 1) * 100.0).rounded())
    }

    var windowTitle: String {
        switch window.lowercased() {
        case "5h": return "5 小时额度"
        case "weekly": return "每周额度"
        default: return name
        }
    }

    var shortWindowLabel: String {
        switch window.lowercased() {
        case "5h": return "5h"
        case "weekly": return "周"
        default: return window
        }
    }

    var resetCountdownText: String {
        guard let resetDate, resetDate.timeIntervalSince1970 > 86_400 else {
            return remainingPercent >= 100 ? "当前满额" : "暂无重置时间"
        }
        let delta = Int(resetDate.timeIntervalSinceNow)
        if delta <= 0 {
            return "即将刷新"
        }
        let days = delta / 86_400
        let hours = (delta % 86_400) / 3_600
        let mins = (delta % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)天\(hours)小时后刷新" : "\(days)天后刷新"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)小时\(mins)分后刷新" : "\(hours)小时后刷新"
        }
        return "\(max(1, mins))分钟后刷新"
    }
}

struct AgyQuotaGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let descriptionText: String
    let buckets: [AgyQuotaBucket]

    var shortTitle: String {
        let lower = name.lowercased()
        if lower.contains("gemini") { return "Gemini 模型" }
        if lower.contains("claude") || lower.contains("gpt") { return "Claude & GPT" }
        return name
    }

    var fiveHourBucket: AgyQuotaBucket? {
        buckets.first { $0.window.lowercased() == "5h" }
    }

    var weeklyBucket: AgyQuotaBucket? {
        buckets.first { $0.window.lowercased() == "weekly" }
    }

    var orderedBuckets: [AgyQuotaBucket] {
        var list: [AgyQuotaBucket] = []
        if let fh = fiveHourBucket { list.append(fh) }
        if let wk = weeklyBucket { list.append(wk) }
        for b in buckets where !list.contains(where: { $0.id == b.id }) {
            list.append(b)
        }
        return list
    }
}

/// Strictly compliant read-only quota monitor using the official `agy usage --json` CLI subcommand.
/// - Zero token consumption (`total_tokens: 0`).
/// - Never reads credentials, tokens, or undocumented local ports.
/// - On-demand refresh with caching (never polls in the background while collapsed).
@MainActor
final class AntigravityQuotaService: ObservableObject {
    @Published private(set) var groups: [AgyQuotaGroup] = []
    @Published private(set) var summaryDescription: String = ""
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var errorMessage: String?

    private let cacheTTL: TimeInterval = 180 // 3 minutes cache to avoid unnecessary calls
    private let minManualInterval: TimeInterval = 2.5
    private var isDirty: Bool = true
    private var lastFetchAttemptAt: Date = .distantPast

    private let agyBinaryCandidates = [
        "\(NSHomeDirectory())/.local/bin/agy",
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy"
    ]

    var agyBinaryPath: String? {
        agyBinaryCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var isCliAvailable: Bool {
        agyBinaryPath != nil
    }

    /// Primary headline remaining percentage (Gemini 5h limit if present, else lowest bucket)
    var headlineRemainingPercent: Int? {
        if let gemini = groups.first(where: { $0.name.localizedCaseInsensitiveContains("gemini") }),
           let fh = gemini.fiveHourBucket {
            return fh.remainingPercent
        }
        return groups.flatMap(\.buckets).map(\.remainingPercent).min()
    }

    var relativeUpdatedText: String {
        guard let lastUpdatedAt else { return "未查询" }
        let elapsed = max(0, Int(Date().timeIntervalSince(lastUpdatedAt)))
        if elapsed < 10 { return "刚刚更新" }
        if elapsed < 60 { return "\(elapsed)秒前更新" }
        if elapsed < 3600 { return "\(elapsed / 60)分钟前更新" }
        return "\(elapsed / 3600)小时前更新"
    }

    func markStale() {
        isDirty = true
    }

    func refreshIfStale() {
        guard !isLoading else { return }
        if isDirty || lastUpdatedAt == nil {
            refresh(force: false)
            return
        }
        if let lastUpdatedAt, Date().timeIntervalSince(lastUpdatedAt) >= cacheTTL {
            refresh(force: false)
        }
    }

    func refresh(force: Bool = true) {
        guard !isLoading else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastFetchAttemptAt) < 10 {
            return
        }
        if force, now.timeIntervalSince(lastFetchAttemptAt) < minManualInterval {
            return
        }

        guard let agyPath = agyBinaryPath else {
            errorMessage = "未检测到官方 agy CLI（预期路径 ~/.local/bin/agy）"
            return
        }

        isLoading = true
        errorMessage = nil
        lastFetchAttemptAt = now

        Task.detached(priority: .utility) { [weak self] in
            let outcome = Self.executeOfficialUsageCLI(binaryPath: agyPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isLoading = false

                switch outcome {
                case .success(let payload):
                    self.groups = payload.groups
                    self.summaryDescription = payload.description
                    self.lastUpdatedAt = Date()
                    self.isDirty = false
                    self.errorMessage = nil
                case .failure(let msg):
                    self.errorMessage = msg
                }
            }
        }
    }

    func stop() {
        isLoading = false
    }

    private enum FetchOutcome: Sendable {
        case success(ParsedQuotaPayload)
        case failure(String)
    }

    private struct ParsedQuotaPayload: Sendable {
        let description: String
        let groups: [AgyQuotaGroup]
    }

    nonisolated private static func executeOfficialUsageCLI(binaryPath: String) -> FetchOutcome {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["usage", "--json"]
        proc.standardInput = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        let extraPaths = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + (env["PATH"].map { ":\($0)" } ?? "")
        // Keep clean CLI session so it always reads the active unified Keychain account cleanly
        env.removeValue(forKey: "ANTIGRAVITY_LS_ADDRESS")
        env.removeValue(forKey: "ANTIGRAVITY_CSRF_TOKEN")
        env.removeValue(forKey: "ANTIGRAVITY_CONVERSATION_ID")
        proc.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            return .failure("启动 agy usage 失败：\(error.localizedDescription)")
        }

        // 12-second safety timeout so slow network never hangs indefinitely
        let timeoutItem = DispatchWorkItem {
            if proc.isRunning {
                proc.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12.0, execute: timeoutItem)

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        timeoutItem.cancel()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if errText.isEmpty {
                return .failure("查询额度失败（退出码 \(proc.terminationStatus)），请确认已在 Antigravity 登录")
            }
            return .failure("查询额度失败：\(String(errText.prefix(120)))")
        }

        guard let parsed = parseUsageJSON(outData) else {
            return .failure("无法解析 agy usage 返回的数据")
        }
        return .success(parsed)
    }

    nonisolated private static func parseUsageJSON(_ data: Data) -> ParsedQuotaPayload? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let rawGroups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        let summaryDesc = (cmdData["description"] as? String) ?? ""
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]

        var groups: [AgyQuotaGroup] = []

        for gObj in rawGroups {
            let groupName = (gObj["name"] as? String) ?? "Models"
            let groupDesc = (gObj["description"] as? String) ?? ""
            let rawBuckets = (gObj["buckets"] as? [[String: Any]]) ?? []

            var buckets: [AgyQuotaBucket] = []
            for bObj in rawBuckets {
                let id = (bObj["id"] as? String) ?? UUID().uuidString
                let name = (bObj["name"] as? String) ?? ""
                let window = (bObj["window"] as? String) ?? ""
                let fraction = (bObj["remaining_fraction"] as? Double)
                    ?? (bObj["remaining_fraction"] as? NSNumber)?.doubleValue
                    ?? 0
                let desc = (bObj["description"] as? String) ?? ""
                let resetStr = (bObj["reset_time"] as? String) ?? ""
                let resetDate = isoFrac.date(from: resetStr) ?? isoStd.date(from: resetStr)

                buckets.append(AgyQuotaBucket(
                    id: id,
                    name: name,
                    window: window,
                    remainingFraction: fraction,
                    resetDate: resetDate,
                    descriptionText: desc
                ))
            }

            if !buckets.isEmpty {
                groups.append(AgyQuotaGroup(
                    id: groupName,
                    name: groupName,
                    descriptionText: groupDesc,
                    buckets: buckets
                ))
            }
        }

        return ParsedQuotaPayload(description: summaryDesc, groups: groups)
    }
}
