import AppKit
import Foundation
import Combine

enum AgySessionState: String, Codable, Equatable {
    case running
    case needsApproval = "needs_approval"
    case completed
    case error
    case warning
    case canceled
    case idle

    var displayLabel: String {
        switch self {
        case .running: return "进行中"
        case .needsApproval: return "等你确认"
        case .completed: return "已完成"
        case .error: return "执行失败"
        case .warning: return "已暂停"
        case .canceled: return "已取消"
        case .idle: return "空闲"
        }
    }
}

struct AgyStepItem: Codable, Equatable, Identifiable {
    let title: String
    let status: String

    var id: String { "\(title)-\(status)" }
    var isDone: Bool { status == "done" }
    var isInProgress: Bool { status == "in_progress" }
    var isFailed: Bool { status == "failed" }
}

struct AgySessionStatus: Codable, Equatable, Identifiable {
    let id: String
    let workspace: String
    let model: String
    let title: String
    let status: AgySessionState
    let focus: String
    let lastTool: String
    let lastError: String
    let transcriptPath: String?
    let steps: [AgyStepItem]
    let invocationCount: Int
    let updatedAt: TimeInterval
    let startedAt: TimeInterval
    let waitingBackground: Bool?
    let source: String?
    let cwd: String?
    let thoughtLevel: String?
    let executionMode: String?
    let sandboxEnabled: Bool?
    let contextUsed: Int?
    let contextSize: Int?
    let changedFiles: [AgyChangedFile]?

    var isFromAgySpark: Bool {
        source?.lowercased() == "agyspark" || workspace == "AGYSpark"
    }

    var isFromChatGPT: Bool {
        let lower = source?.lowercased() ?? ""
        return lower == "chatgpt" || lower == "codex" || id.hasPrefix("chatgpt-")
    }

    var providerDisplayName: String {
        if isFromChatGPT { return "ChatGPT" }
        if isFromAgySpark { return "AGYSpark" }
        return "Antigravity"
    }

    var contextUsageRatio: Double? {
        guard let used = contextUsed, let size = contextSize, size > 0 else { return nil }
        return min(1.0, max(0.0, Double(used) / Double(size)))
    }

    var isWaitingBackground: Bool {
        waitingBackground == true
    }

    var effectiveStatusLabel: String {
        if status == .running && isWaitingBackground {
            return "后台任务中"
        }
        return status.displayLabel
    }

    var resolvedTranscriptURL: URL? {
        let fm = FileManager.default
        if let raw = transcriptPath, !raw.isEmpty {
            let rawURL = URL(fileURLWithPath: raw)
            if rawURL.lastPathComponent == "transcript_full.jsonl" {
                let compactURL = rawURL.deletingLastPathComponent().appendingPathComponent("transcript.jsonl")
                if fm.fileExists(atPath: compactURL.path) {
                    return compactURL
                }
            }
            if fm.fileExists(atPath: raw) {
                return rawURL
            }
        }
        guard !id.isEmpty, id != "default", !isFromChatGPT else { return nil }
        let standardPath = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain/\(id)/.system_generated/logs/transcript.jsonl")
        if fm.fileExists(atPath: standardPath.path) {
            return standardPath
        }
        return nil
    }

    var doneStepCount: Int {
        steps.filter(\.isDone).count
    }

    var progressRatio: Double {
        guard !steps.isEmpty else { return status == .completed ? 1.0 : 0.0 }
        return Double(doneStepCount) / Double(steps.count)
    }

    var relativeUpdatedText: String {
        let elapsed = max(0, Int(Date().timeIntervalSince1970 - updatedAt))
        if elapsed < 10 { return "刚刚" }
        if elapsed < 60 { return "\(elapsed)秒前" }
        if elapsed < 3600 { return "\(elapsed / 60)分钟前" }
        return "\(elapsed / 3600)小时前"
    }

    var shortModelName: String {
        if model.isEmpty { return "" }
        return model
            .replacingOccurrences(of: "gemini-", with: "G")
            .replacingOccurrences(of: "-", with: " ")
    }

    func withStatus(_ newStatus: AgySessionState, focus newFocus: String? = nil) -> AgySessionStatus {
        AgySessionStatus(
            id: id,
            workspace: workspace,
            model: model,
            title: title,
            status: newStatus,
            focus: newFocus ?? focus,
            lastTool: lastTool,
            lastError: lastError,
            transcriptPath: transcriptPath,
            steps: newStatus == .canceled ? [] : steps,
            invocationCount: invocationCount,
            updatedAt: updatedAt,
            startedAt: startedAt,
            waitingBackground: newStatus == .running ? waitingBackground : false,
            source: source,
            cwd: cwd,
            thoughtLevel: thoughtLevel,
            executionMode: executionMode,
            sandboxEnabled: sandboxEnabled,
            contextUsed: contextUsed,
            contextSize: contextSize,
            changedFiles: changedFiles
        )
    }
}

struct AgyTranscriptEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case user
        case thinking
        case tools
        case assistant
    }

    let id: String
    let kind: Kind
    let text: String
    let detailTags: [String]
    let timeLabel: String
}

struct AgyChangedFile: Codable, Identifiable, Equatable, Sendable {
    let path: String
    let editCount: Int
    let isCreated: Bool

    var id: String { path }
    var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
    var url: URL { URL(fileURLWithPath: path) }
}

struct AgyBackgroundTaskLog: Equatable, Sendable {
    let sessionID: String
    let fileName: String
    let logURL: URL
    let tailLines: [String]
    let updatedAt: Date

    var isRecentlyActive: Bool {
        Date().timeIntervalSince(updatedAt) <= 18
    }
}

struct AgyTranscriptSnapshot: Equatable {
    let sessionID: String
    let steps: [AgyStepItem]
    let latestFocus: String
    let latestThinking: String
    let latestModel: String
    let latestTokens: Int
    let latestInputTokens: Int
    let latestOutputTokens: Int
    let latestCacheReadTokens: Int
    let latestTurnStartedAt: TimeInterval?
    let changedFiles: [AgyChangedFile]
    let entries: [AgyTranscriptEntry]

    var doneStepCount: Int {
        steps.filter(\.isDone).count
    }

    var progressRatio: Double {
        guard !steps.isEmpty else { return 0 }
        return Double(doneStepCount) / Double(steps.count)
    }

    var formattedTokens: String {
        Self.formatTokenCount(latestTokens)
    }

    var cacheHitPercent: Int? {
        guard latestInputTokens >= 500, latestCacheReadTokens > 0 else { return nil }
        let pct = Int((Double(latestCacheReadTokens) / Double(latestInputTokens) * 100.0).rounded())
        return min(100, max(0, pct))
    }

    var isHighContext: Bool {
        latestInputTokens >= 160_000
    }

    var formattedModelBadge: String {
        Self.humanizeModelName(latestModel)
    }

    var tokenBreakdownTooltip: String {
        var parts: [String] = []
        if latestInputTokens > 0 {
            parts.append("输入 \(Self.formatTokenCount(latestInputTokens))")
        }
        if let pct = cacheHitPercent {
            parts.append("缓存命中 \(Self.formatTokenCount(latestCacheReadTokens)) (\(pct)%)")
        }
        if latestOutputTokens > 0 {
            parts.append("输出 \(Self.formatTokenCount(latestOutputTokens))")
        }
        if isHighContext {
            parts.append("上下文偏高，可用 /compact 压缩")
        }
        return parts.joined(separator: " · ")
    }

    static func formatTokenCount(_ count: Int) -> String {
        guard count > 0 else { return "" }
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        return "\(count)"
    }

    static func humanizeModelName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let strippedProvider = trimmed.contains("/") ? String(trimmed.split(separator: "/").last ?? Substring(trimmed)) : trimmed
        let tokens = strippedProvider
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "-")
            .map(String.init)
        var out: [String] = []
        for token in tokens {
            let lower = token.lowercased()
            if lower == "preview" || lower == "exp" || lower == "latest" || lower == "thinking" {
                continue
            }
            if token.allSatisfy({ $0.isNumber }) && token.count >= 6 {
                // Skip date suffixes like 20260514
                continue
            }
            if lower == "gpt" {
                out.append("GPT")
            } else {
                out.append(token.prefix(1).uppercased() + token.dropFirst())
            }
        }
        let joined = out.prefix(3).joined(separator: " ")
        return joined.isEmpty ? trimmed : joined
    }
}

enum AgyAlertKind: String, Codable, Equatable {
    case success
    case approval
    case error

    var soundName: NSSound.Name {
        switch self {
        case .success: return NSSound.Name("Glass")
        case .approval: return NSSound.Name("Ping")
        case .error: return NSSound.Name("Basso")
        }
    }

    var displayDuration: TimeInterval {
        switch self {
        case .success: return 3.8
        case .approval: return 6.5
        case .error: return 5.5
        }
    }
}

struct AgyAlertEvent: Codable, Equatable, Identifiable {
    let id: String
    let conversationId: String
    let kind: AgyAlertKind
    let title: String
    let subtitle: String
    let workspace: String
    let timestamp: TimeInterval
}

private struct RawAgyStatusFile: Codable {
    let sessions: [String: AgySessionStatus]?
    let latestAlert: AgyAlertEvent?
    let updatedAt: TimeInterval?
}

@MainActor
final class AntigravityMonitor: ObservableObject {
    @Published private(set) var sessions: [AgySessionStatus] = [] {
        didSet {
            syncWatchdogPollingState()
        }
    }
    @Published var selectedSessionID: String?
    @Published private(set) var activeTranscript: AgyTranscriptSnapshot?
    @Published private(set) var activeBackgroundLog: AgyBackgroundTaskLog?
    @Published private(set) var copiedEntryID: String?
    @Published private(set) var isHookConfigured: Bool = false
    @Published private(set) var isChatGPTAppInstalled: Bool = false
    @Published private(set) var isChatGPTHookConfigured: Bool = false
    @Published private(set) var hookStatusMessage: String?
    @Published var soundEnabled: Bool {
        didSet {
            UserDefaults.standard.set(soundEnabled, forKey: soundKey)
        }
    }

    var onNewAlert: ((AgyAlertEvent) -> Void)?

    private let soundKey = "com.dwh.NotchIsland.alertSoundEnabled"
    private let appSupportDir: URL
    private let stateURL: URL
    private var lastModifiedDate: Date?
    private var lastDeliveredAlertID: String?
    private var pollTimer: Timer?
    private var transcriptPollTimer: Timer?
    private var lastTranscriptPath: String?
    private var lastTranscriptModDate: Date?
    private var lastTranscriptFileSize: UInt64?
    private var lastTaskLogFingerprint: String?
    private var isLiveTranscriptPolling = false
    private var dirSource: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var copiedClearTask: Task<Void, Never>?
    private var hookMsgClearTask: Task<Void, Never>?
    private var runningTranscriptPeakSize: [String: UInt64] = [:]
    private var locallyReconciled: [String: (updatedAt: TimeInterval, status: AgySessionState, focus: String)] = [:]
    private var isReconcilingLiveness = false

    init() {
        if UserDefaults.standard.object(forKey: soundKey) == nil {
            self.soundEnabled = true
        } else {
            self.soundEnabled = UserDefaults.standard.bool(forKey: soundKey)
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("NotchIsland", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.appSupportDir = dir
        self.stateURL = dir.appendingPathComponent("agy_status.json")

        reloadIfNeeded(suppressAlerts: true)
        checkHookStatus()
        startWatching(directoryURL: dir)
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        transcriptPollTimer?.invalidate()
        transcriptPollTimer = nil
        dirSource?.cancel()
        dirSource = nil
    }

    deinit {
        dirSource?.cancel()
    }

    var activeSessions: [AgySessionStatus] {
        let now = Date().timeIntervalSince1970
        return sessions
            .filter { session in
                let maxAge: TimeInterval = session.isWaitingBackground ? 1800 : 180
                let fresh = (now - session.updatedAt) <= maxAge
                return fresh && (session.status == .running || session.status == .needsApproval)
            }
            .sorted { lhs, rhs in
                if lhs.status != rhs.status {
                    return lhs.status == .needsApproval
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    var activeSessionCount: Int {
        activeSessions.count
    }

    var primarySession: AgySessionStatus? {
        if let firstActive = activeSessions.first {
            return firstActive
        }
        if let approval = sessions.first(where: { $0.status == .needsApproval }) {
            return approval
        }
        if let running = sessions.first(where: { $0.status == .running }) {
            return running
        }
        return sessions.first
    }

    var displayedSession: AgySessionStatus? {
        if let id = selectedSessionID,
           let match = sessions.first(where: { $0.id == id }) {
            return match
        }
        return primarySession
    }

    var isActivelyWorking: Bool {
        !activeSessions.isEmpty
    }

    func effectiveTurnStartedAt(for session: AgySessionStatus) -> TimeInterval {
        if let transcript = activeTranscript,
           transcript.sessionID == session.id,
           let turnStart = transcript.latestTurnStartedAt,
           turnStart > 0 {
            return max(session.startedAt, turnStart)
        }
        return session.startedAt
    }

    var overallState: AgySessionState {
        if sessions.contains(where: { $0.status == .needsApproval }) { return .needsApproval }
        if sessions.contains(where: { $0.status == .running }) { return .running }
        if let first = sessions.first { return first.status }
        return .idle
    }

    func selectSession(_ id: String) {
        selectedSessionID = id
        lastTranscriptModDate = nil
        lastTranscriptFileSize = nil
        refreshSelectedTranscript(force: true)
    }

    func setLiveTranscriptActive(_ active: Bool) {
        guard active != isLiveTranscriptPolling else { return }
        isLiveTranscriptPolling = active
        transcriptPollTimer?.invalidate()
        transcriptPollTimer = nil

        if active {
            refreshSelectedTranscript(force: true)
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshSelectedTranscript(force: false)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            transcriptPollTimer = timer
        }
    }

    func copyText(_ text: String, entryID: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        copiedEntryID = entryID
        copiedClearTask?.cancel()
        copiedClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copiedEntryID = nil
        }
    }

    func playAlertSound(for kind: AgyAlertKind) {
        guard soundEnabled else { return }
        NSSound(named: kind.soundName)?.play()
    }

    func dismissActiveSessionState(_ id: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        let current = sessions[idx]
        locallyReconciled[id] = (updatedAt: current.updatedAt, status: .canceled, focus: "任务已撤回")
        runningTranscriptPeakSize.removeValue(forKey: id)
        sessions[idx] = current.withStatus(.canceled, focus: "任务已撤回")
    }

    func focusSession(_ session: AgySessionStatus?) {
        if let session, session.isFromChatGPT {
            focusChatGPTApp()
            return
        }
        if let session, session.isFromAgySpark {
            var components = URLComponents()
            components.scheme = "agyspark"
            components.host = "open"
            var items: [URLQueryItem] = []
            if !session.id.isEmpty, session.id != "default" {
                items.append(URLQueryItem(name: "session", value: session.id))
            }
            if !session.workspace.isEmpty, session.workspace != "AGYSpark",
               FileManager.default.fileExists(atPath: session.workspace) {
                items.append(URLQueryItem(name: "cwd", value: session.workspace))
            }
            components.queryItems = items.isEmpty ? nil : items
            if let url = components.url, AntigravityChatService.openAgySparkURL(url) {
                return
            }
        }
        focusAntigravityApp()
    }

    func focusChatGPTApp() {
        let bundleIDs = ["com.openai.codex", "com.openai.chat"]
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier, bundleIDs.contains(bid) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let name = app.localizedName,
               name.localizedCaseInsensitiveContains("ChatGPT") || name.localizedCaseInsensitiveContains("Codex") {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
        let appPaths = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/ChatGPT.app"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app")
        ]
        for url in appPaths where FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
    }

    func focusAntigravityApp() {
        let candidates = ["Antigravity", "Google Antigravity"]
        for app in NSWorkspace.shared.runningApplications {
            if let name = app.localizedName,
               candidates.contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
        if let sparkApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.dwh.AGYSpark" }) {
            sparkApp.activate(options: [.activateAllWindows])
        }
    }

    func refreshSelectedTranscript(force: Bool = false) {
        guard let session = displayedSession else {
            if activeTranscript != nil { activeTranscript = nil }
            if activeBackgroundLog != nil { activeBackgroundLog = nil }
            return
        }

        // Independently refresh live background command tail log (pure read-only tail of tasks/task-*.log)
        refreshBackgroundTaskLogIfNeeded(for: session, force: force)

        guard let url = session.resolvedTranscriptURL else {
            if activeTranscript != nil {
                activeTranscript = nil
            }
            return
        }

        let path = url.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let modDate = attrs[.modificationDate] as? Date else {
            return
        }
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

        if !force,
           activeTranscript?.sessionID == session.id,
           lastTranscriptPath == path,
           let lastMod = lastTranscriptModDate,
           let lastSize = lastTranscriptFileSize,
           modDate <= lastMod,
           fileSize == lastSize {
            return
        }

        lastTranscriptPath = path
        lastTranscriptModDate = modDate
        lastTranscriptFileSize = fileSize
        let sessionID = session.id

        Task.detached(priority: .utility) {
            let parsed = Self.parseTranscriptTail(url: url, sessionID: sessionID)
            await MainActor.run { [weak self] in
                guard let self, self.displayedSession?.id == sessionID else { return }
                if parsed == nil {
                    self.lastTranscriptModDate = nil
                    self.lastTranscriptFileSize = nil
                }
                self.activeTranscript = parsed
            }
        }
    }

    private func refreshBackgroundTaskLogIfNeeded(for session: AgySessionStatus, force: Bool) {
        let sessionID = session.id
        guard !sessionID.isEmpty, sessionID != "default", !session.isFromChatGPT else {
            if activeBackgroundLog != nil { activeBackgroundLog = nil }
            return
        }

        let tasksDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain/\(sessionID)/.system_generated/tasks", isDirectory: true)

        guard let files = try? FileManager.default.contentsOfDirectory(
            at: tasksDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            if activeBackgroundLog != nil { activeBackgroundLog = nil }
            return
        }

        let candidates: [(url: URL, mod: Date, size: Int)] = files.compactMap { url in
            guard url.pathExtension.lowercased() == "log" else { return nil }
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mod = vals.contentModificationDate else { return nil }
            return (url, mod, vals.fileSize ?? 0)
        }

        guard let newest = candidates.max(by: { $0.mod < $1.mod }) else {
            if activeBackgroundLog != nil { activeBackgroundLog = nil }
            return
        }

        // Only display when a task log is active/recent (or session is explicitly waiting on a background task)
        let age = Date().timeIntervalSince(newest.mod)
        guard session.isWaitingBackground || age <= 45 else {
            if activeBackgroundLog != nil { activeBackgroundLog = nil }
            lastTaskLogFingerprint = nil
            return
        }

        let fingerprint = "\(sessionID)::\(newest.url.lastPathComponent)::\(newest.mod.timeIntervalSince1970)::\(newest.size)"
        if !force && lastTaskLogFingerprint == fingerprint && activeBackgroundLog?.sessionID == sessionID {
            return
        }
        lastTaskLogFingerprint = fingerprint

        let logURL = newest.url
        let modDate = newest.mod
        Task.detached(priority: .utility) {
            let lines = Self.readTaskLogTailLines(url: logURL, maxLines: 5)
            await MainActor.run { [weak self] in
                guard let self, self.displayedSession?.id == sessionID else { return }
                if lines.isEmpty {
                    self.activeBackgroundLog = nil
                } else {
                    self.activeBackgroundLog = AgyBackgroundTaskLog(
                        sessionID: sessionID,
                        fileName: logURL.lastPathComponent,
                        logURL: logURL,
                        tailLines: lines,
                        updatedAt: modDate
                    )
                }
            }
        }
    }

    nonisolated private static func readTaskLogTailLines(url: URL, maxLines: Int) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return [] }

        let readSize: UInt64 = min(fileSize, 4096)
        try? handle.seek(toOffset: fileSize - readSize)
        let data = handle.readDataToEndOfFile()
        guard let raw = String(data: data, encoding: .utf8) else { return [] }

        // Strip ANSI escape codes and collapse carriage-return progress overwrites cleanly
        let strippedANSI = raw.replacingOccurrences(
            of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
        let rawLines = strippedANSI.components(separatedBy: "\n")
        var cleaned: [String] = []
        for line in rawLines {
            let afterCR = line.components(separatedBy: "\r").last ?? line
            let trimmed = afterCR.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                cleaned.append(String(trimmed.prefix(160)))
            }
        }
        return Array(cleaned.suffix(maxLines))
    }

    private func startWatching(directoryURL: URL) {
        dirFD = open(directoryURL.path, O_EVTONLY)
        if dirFD >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: dirFD,
                eventMask: [.write, .rename, .extend],
                queue: DispatchQueue.main
            )
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.reloadIfNeeded(suppressAlerts: false)
                }
            }
            source.setCancelHandler { [fd = dirFD] in
                close(fd)
            }
            source.resume()
            dirSource = source
        }

        syncWatchdogPollingState()
    }

    private func syncWatchdogPollingState() {
        let hasRunning = sessions.contains(where: { $0.status == .running })
        let needsPolling = hasRunning || dirSource == nil
        if needsPolling {
            guard pollTimer == nil else { return }
            let interval: TimeInterval = hasRunning ? 1.5 : 5.0
            let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reloadIfNeeded(suppressAlerts: false)
                    self.reconcileActiveSessionsIfNeeded()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        } else if let existing = pollTimer {
            existing.invalidate()
            pollTimer = nil
        }
    }

    /// Detects Antigravity "Confirm Undo" / prompt retractions (which roll back `transcript.jsonl`
    /// without firing a `Stop` hook) and guards against stale running states so the notch never spins forever.
    func reconcileActiveSessionsIfNeeded() {
        let activeSessions = sessions.filter { $0.status == .running }
        guard !activeSessions.isEmpty, !isReconcilingLiveness else { return }

        isReconcilingLiveness = true
        let peaksSnapshot = runningTranscriptPeakSize
        let checkItems: [(id: String, updatedAt: TimeInterval, transcriptURL: URL?, isWaitingBackground: Bool)] = activeSessions.map {
            ($0.id, $0.updatedAt, $0.resolvedTranscriptURL, $0.isWaitingBackground)
        }

        Task.detached(priority: .utility) {
            let now = Date().timeIntervalSince1970
            var newPeaks: [String: UInt64] = [:]
            var transitions: [(id: String, updatedAt: TimeInterval, status: AgySessionState, focus: String)] = []

            for item in checkItems {
                let elapsedSinceHook = now - item.updatedAt
                let watchdogTimeout: TimeInterval = item.isWaitingBackground ? 1800.0 : 95.0

                if let url = item.transcriptURL,
                   let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
                    let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    let modDate = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? item.updatedAt
                    let prevPeak = peaksSnapshot[item.id] ?? 0

                    // Signal 1: Transcript file shrank -> unmistakable Undo / Rollback
                    if prevPeak > 0 && fileSize < prevPeak {
                        transitions.append((item.id, item.updatedAt, .canceled, "任务已撤回"))
                        continue
                    }

                    newPeaks[item.id] = max(prevPeak, fileSize)

                    // Signal 2: Empty transcript after grace period -> first message undone
                    if fileSize == 0 && elapsedSinceHook >= 3.0 {
                        transitions.append((item.id, item.updatedAt, .canceled, "任务已撤回"))
                        continue
                    }

                    // Signal 3: Inspect last entry of transcript after 2.5s grace period.
                    // Skip "settled -> completed" when explicitly waiting on background tasks (`1 task running`),
                    // because Antigravity intentionally emits an interim assistant message while waiting!
                    if !item.isWaitingBackground, elapsedSinceHook >= 2.5, let tail = Self.inspectTranscriptLastEntry(url: url) {
                        if tail.isCompletedFinalReply {
                            let isRolledBackToOlderTurn = tail.createdAt.map { $0 < item.updatedAt - 1.0 } ?? false
                            let transcriptSettled = (now - modDate) >= 4.0
                            if isRolledBackToOlderTurn {
                                transitions.append((item.id, item.updatedAt, .canceled, "任务已撤回"))
                                continue
                            } else if transcriptSettled {
                                transitions.append((item.id, item.updatedAt, .completed, "任务已完成"))
                                continue
                            }
                        }
                    }

                    // Signal 4: Watchdog expiry if both hook & transcript are silent beyond threshold
                    let lastActivity = max(item.updatedAt, modDate)
                    if (now - lastActivity) > watchdogTimeout {
                        transitions.append((item.id, item.updatedAt, .idle, "空闲"))
                        continue
                    }
                } else {
                    // No transcript file found yet: expire if silent beyond threshold
                    if elapsedSinceHook > watchdogTimeout {
                        transitions.append((item.id, item.updatedAt, .idle, "空闲"))
                        continue
                    }
                }
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isReconcilingLiveness = false

                for (id, peak) in newPeaks {
                    let currentPeak = self.runningTranscriptPeakSize[id] ?? 0
                    if peak > currentPeak {
                        self.runningTranscriptPeakSize[id] = peak
                    }
                }

                guard !transitions.isEmpty else { return }
                var updatedSessions = self.sessions
                var changed = false

                for tr in transitions {
                    if let idx = updatedSessions.firstIndex(where: { $0.id == tr.id && $0.updatedAt == tr.updatedAt && $0.status == .running }) {
                        self.locallyReconciled[tr.id] = (updatedAt: tr.updatedAt, status: tr.status, focus: tr.focus)
                        self.runningTranscriptPeakSize.removeValue(forKey: tr.id)
                        updatedSessions[idx] = updatedSessions[idx].withStatus(tr.status, focus: tr.focus)
                        changed = true
                    }
                }

                if changed {
                    self.sessions = updatedSessions
                }
            }
        }
    }

    private struct TranscriptTailCheck {
        let isCompletedFinalReply: Bool
        let createdAt: TimeInterval?
    }

    nonisolated private static func inspectTranscriptLastEntry(url: URL) -> TranscriptTailCheck? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }

        let readSize: UInt64 = min(fileSize, 32 * 1024)
        let offset = fileSize - readSize
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)

        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if offset > 0 && lines.count > 1 {
            lines.removeFirst()
        }
        guard let lastLine = lines.last,
              let lineData = lastLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let type = obj["type"] as? String else {
            return nil
        }

        let createdAt = ((obj["created_at"] as? String) ?? (obj["timestamp"] as? String))
            .flatMap { ClockFormatterCache.shared.parseDate($0)?.timeIntervalSince1970 }

        if type == "event_msg", let payload = obj["payload"] as? [String: Any],
           let eventType = payload["type"] as? String {
            let isFinal = (eventType == "task_complete" || eventType == "turn_aborted")
            return TranscriptTailCheck(isCompletedFinalReply: isFinal, createdAt: createdAt)
        }

        guard type == "PLANNER_RESPONSE" else {
            return TranscriptTailCheck(isCompletedFinalReply: false, createdAt: createdAt)
        }

        let status = (obj["status"] as? String) ?? ""
        let toolCalls = obj["tool_calls"] as? [[String: Any]] ?? []
        let content = ((obj["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isFinal = (status == "DONE" || status.isEmpty) && toolCalls.isEmpty && !content.isEmpty
        return TranscriptTailCheck(isCompletedFinalReply: isFinal, createdAt: createdAt)
    }

    // MARK: - One-Click Official Antigravity & ChatGPT Desktop Hook Installer & Health Check
    func checkHookStatus() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        let hooksURL = home.appendingPathComponent(".gemini/config/hooks.json")
        if let data = try? Data(contentsOf: hooksURL),
           let text = String(data: data, encoding: .utf8) {
            isHookConfigured = text.contains("agy_status_hook.py")
            if isHookConfigured {
                syncBundledHookScriptIfOutdated()
            }
        } else {
            isHookConfigured = false
        }

        let chatGPTAppPaths = [
            home.appendingPathComponent("Applications/ChatGPT.app").path,
            "/Applications/ChatGPT.app"
        ]
        let codexDirPath = home.appendingPathComponent(".codex").path
        isChatGPTAppInstalled = chatGPTAppPaths.contains { fm.fileExists(atPath: $0) }
            || fm.fileExists(atPath: codexDirPath)

        let codexHooksURL = home.appendingPathComponent(".codex/hooks.json")
        if let data = try? Data(contentsOf: codexHooksURL),
           let text = String(data: data, encoding: .utf8) {
            isChatGPTHookConfigured = text.contains("chatgpt_status_hook.py")
            if isChatGPTHookConfigured {
                syncBundledChatGPTHookScriptIfOutdated()
            }
        } else {
            isChatGPTHookConfigured = false
        }
    }

    private func syncBundledChatGPTHookScriptIfOutdated() {
        let fm = FileManager.default
        let installedScriptURL = appSupportDir.appendingPathComponent("chatgpt_status_hook.py")
        let sourceCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("chatgpt_status_hook.py"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("hooks/chatgpt_status_hook.py")
        ]
        guard let sourceScript = sourceCandidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }),
              let sourceData = try? Data(contentsOf: sourceScript) else {
            return
        }
        let installedData = try? Data(contentsOf: installedScriptURL)
        guard installedData != sourceData else { return }
        try? SecureFileWriter.writeAtomically(sourceData, to: installedScriptURL, permissions: 0o700)
    }

    func installChatGPTHook() {
        let fm = FileManager.default
        let sourceCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("chatgpt_status_hook.py"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("hooks/chatgpt_status_hook.py")
        ]

        guard let sourceScript = sourceCandidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }) else {
            showHookMessage("未找到内置 Hook 脚本 chatgpt_status_hook.py")
            return
        }

        let installedScriptURL = appSupportDir.appendingPathComponent("chatgpt_status_hook.py")
        do {
            let sourceData = try Data(contentsOf: sourceScript)
            try SecureFileWriter.writeAtomically(sourceData, to: installedScriptURL, permissions: 0o700)
        } catch {
            showHookMessage("复制 ChatGPT Hook 脚本失败：\(error.localizedDescription)")
            return
        }

        let codexDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")

        do {
            try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if let existingData = try? Data(contentsOf: hooksURL),
               let existingObj = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                root = existingObj
            }

            var hooksDict = (root["hooks"] as? [String: Any]) ?? [:]
            let quotedScript = ShellSecurity.posixSingleQuote(installedScriptURL.path)
            let pythonCmd = "/usr/bin/python3"

            let events = [
                "SessionStart",
                "UserPromptSubmit",
                "PreToolUse",
                "PostToolUse",
                "PermissionRequest",
                "Stop",
                "Interrupt",
                "SessionEnd",
                "SubagentStart",
                "SubagentStop"
            ]

            for event in events {
                let quotedEvent = ShellSecurity.posixSingleQuote(event)
                let notchGroup: [String: Any] = [
                    "hooks": [
                        [
                            "type": "command",
                            "command": "\(pythonCmd) \(quotedScript) \(quotedEvent)",
                            "timeout": 5
                        ]
                    ]
                ]

                var existingGroups = (hooksDict[event] as? [[String: Any]]) ?? []
                // Remove any previous NotchIsland entry so re-running is strictly idempotent
                existingGroups.removeAll { group in
                    guard let inner = group["hooks"] as? [[String: Any]] else { return false }
                    return inner.contains { item in
                        (item["command"] as? String)?.contains("chatgpt_status_hook.py") == true
                    }
                }
                existingGroups.append(notchGroup)
                hooksDict[event] = existingGroups
            }

            root["hooks"] = hooksDict
            let encoded = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try encoded.write(to: hooksURL, options: .atomic)

            ensureCodexHooksFeatureEnabled(in: codexDir.appendingPathComponent("config.toml"))

            isChatGPTAppInstalled = true
            isChatGPTHookConfigured = true
            showHookMessage("已配置 ChatGPT 桌面版实时同步 Hook")
        } catch {
            showHookMessage("写入 ~/.codex/hooks.json 失败：\(error.localizedDescription)")
        }
    }

    private func ensureCodexHooksFeatureEnabled(in configURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configURL.path),
              let content = try? String(contentsOf: configURL, encoding: .utf8) else {
            return
        }
        let lines = content.components(separatedBy: "\n")
        var inFeatures = false
        var featuresHeaderIdx: Int?
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inFeatures = (trimmed == "[features]")
                if inFeatures { featuresHeaderIdx = idx }
                continue
            }
            if inFeatures && (trimmed == "hooks = true" || trimmed == "codex_hooks = true") {
                return
            }
        }
        var mutableLines = lines
        if let headerIdx = featuresHeaderIdx {
            mutableLines.insert("hooks = true", at: headerIdx + 1)
        } else {
            mutableLines.append("")
            mutableLines.append("[features]")
            mutableLines.append("hooks = true")
        }
        let updated = mutableLines.joined(separator: "\n")
        try? updated.data(using: .utf8)?.write(to: configURL, options: .atomic)
    }

    private func syncBundledHookScriptIfOutdated() {
        let fm = FileManager.default
        let installedScriptURL = appSupportDir.appendingPathComponent("agy_status_hook.py")
        let sourceCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("agy_status_hook.py"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("hooks/agy_status_hook.py")
        ]
        guard let sourceScript = sourceCandidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }),
              let sourceData = try? Data(contentsOf: sourceScript) else {
            return
        }
        let installedData = try? Data(contentsOf: installedScriptURL)
        guard installedData != sourceData else { return }
        try? SecureFileWriter.writeAtomically(sourceData, to: installedScriptURL, permissions: 0o700)
    }

    func installHook() {
        let fm = FileManager.default
        let sourceCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("agy_status_hook.py"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("hooks/agy_status_hook.py")
        ]

        guard let sourceScript = sourceCandidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }) else {
            showHookMessage("未找到内置 Hook 脚本 agy_status_hook.py")
            return
        }

        // Copy hook script into stable Application Support path so moving the .app never breaks hooks (0o700)
        let installedScriptURL = appSupportDir.appendingPathComponent("agy_status_hook.py")
        do {
            let sourceData = try Data(contentsOf: sourceScript)
            try SecureFileWriter.writeAtomically(sourceData, to: installedScriptURL, permissions: 0o700)
        } catch {
            showHookMessage("复制 Hook 脚本失败：\(error.localizedDescription)")
            return
        }

        let configDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config", isDirectory: true)
        let hooksURL = configDir.appendingPathComponent("hooks.json")

        do {
            try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if let existingData = try? Data(contentsOf: hooksURL),
               let existingObj = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                root = existingObj
            }

            let quotedScript = ShellSecurity.posixSingleQuote(installedScriptURL.path)
            let pythonCmd = "/usr/bin/python3"

            // Write using Antigravity's native top-level named group schema, preserving all other user hook groups
            let makeDirectEntry: (String) -> [[String: Any]] = { event in
                let quotedEvent = ShellSecurity.posixSingleQuote(event)
                return [
                    [
                        "type": "command",
                        "command": "\(pythonCmd) \(quotedScript) \(quotedEvent)",
                        "timeout": 5
                    ]
                ]
            }
            let makeMatcherEntry: (String) -> [[String: Any]] = { event in
                let quotedEvent = ShellSecurity.posixSingleQuote(event)
                return [
                    [
                        "matcher": "*",
                        "hooks": [
                            [
                                "type": "command",
                                "command": "\(pythonCmd) \(quotedScript) \(quotedEvent)",
                                "timeout": 5
                            ]
                        ]
                    ]
                ]
            }

            let groupConfig: [String: Any] = [
                "enabled": true,
                "SessionStart": makeDirectEntry("SessionStart"),
                "PreInvocation": makeDirectEntry("PreInvocation"),
                "PreToolUse": makeMatcherEntry("PreToolUse"),
                "PostToolUse": makeMatcherEntry("PostToolUse"),
                "PostInvocation": makeDirectEntry("PostInvocation"),
                "Stop": makeDirectEntry("Stop")
            ]

            root["notch-island-status"] = groupConfig
            let encoded = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try encoded.write(to: hooksURL, options: .atomic)

            isHookConfigured = true
            showHookMessage("已自动配置 Antigravity 实时同步 Hook")
        } catch {
            showHookMessage("写入 hooks.json 失败：\(error.localizedDescription)")
        }
    }

    private func showHookMessage(_ msg: String) {
        hookStatusMessage = msg
        hookMsgClearTask?.cancel()
        hookMsgClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.hookStatusMessage = nil
        }
    }

    private func reloadIfNeeded(suppressAlerts: Bool) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: stateURL.path),
              let modDate = attrs[.modificationDate] as? Date else {
            return
        }

        if let lastModifiedDate, modDate <= lastModifiedDate {
            return
        }
        lastModifiedDate = modDate

        guard let data = try? Data(contentsOf: stateURL),
              let parsed = try? JSONDecoder().decode(RawAgyStatusFile.self, from: data) else {
            return
        }

        let sortedSessions = (parsed.sessions?.values.map { $0 } ?? [])
            .map { session -> AgySessionStatus in
                if let override = locallyReconciled[session.id] {
                    if session.updatedAt <= override.updatedAt + 0.001 {
                        return session.withStatus(override.status, focus: override.focus)
                    } else {
                        // A genuinely newer hook event arrived -> clear local override and reset peak tracker
                        locallyReconciled.removeValue(forKey: session.id)
                        runningTranscriptPeakSize.removeValue(forKey: session.id)
                    }
                }
                if session.status != .running {
                    runningTranscriptPeakSize.removeValue(forKey: session.id)
                }
                return session
            }
            .sorted { lhs, rhs in
                let now = Date().timeIntervalSince1970
                func priority(_ s: AgySessionStatus) -> Int {
                    let maxAge: TimeInterval = s.isWaitingBackground ? 1800 : 180
                    let fresh = (now - s.updatedAt) <= maxAge
                    if fresh && s.status == .needsApproval { return 3 }
                    if fresh && s.status == .running { return 2 }
                    return 1
                }
                let lp = priority(lhs)
                let rp = priority(rhs)
                if lp != rp { return lp > rp }
                return lhs.updatedAt > rhs.updatedAt
            }
        self.sessions = sortedSessions

        if let selID = selectedSessionID, !sortedSessions.contains(where: { $0.id == selID }) {
            selectedSessionID = nil
        }

        if isLiveTranscriptPolling {
            refreshSelectedTranscript(force: false)
        }

        if let alert = parsed.latestAlert {
            if suppressAlerts {
                lastDeliveredAlertID = alert.id
            } else if alert.id != lastDeliveredAlertID {
                lastDeliveredAlertID = alert.id
                let age = Date().timeIntervalSince1970 - alert.timestamp
                if age <= 30 {
                    onNewAlert?(alert)
                }
            }
        }
    }

    // MARK: - Pure Read-Only Tail Parser for Official `transcript.jsonl`
    nonisolated private static func parseTranscriptTail(url: URL, sessionID: String) -> AgyTranscriptSnapshot? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Codex/ChatGPT rollouts embed verbose command outputs, so read a wider tail window
        let maxBytes: UInt64 = sessionID.hasPrefix("chatgpt-") ? (2 * 1024 * 1024) : (512 * 1024)
        let fileSize = (try? handle.seekToEnd()) ?? 0
        var offset: UInt64 = 0
        if fileSize > maxBytes {
            offset = fileSize - maxBytes
            try? handle.seek(toOffset: offset)
        } else {
            try? handle.seek(toOffset: 0)
        }

        let data = handle.readDataToEndOfFile()
        // Use lenient UTF-8 decoding because mid-file byte seeks may split a multi-byte character
        // on the very first partial line, which is discarded immediately below.
        let rawText = String(decoding: data, as: UTF8.self)

        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true)
        if offset > 0 && !lines.isEmpty {
            // Drop potentially partial first line when seeking mid-file
            lines.removeFirst()
        }

        let toolDisplayMap: [String: String] = [
            "run_command": "运行命令",
            "exec_command": "运行命令",
            "shell": "运行命令",
            "shell_command": "运行命令",
            "Bash": "运行命令",
            "read_file": "读取文件",
            "Read": "读取文件",
            "view_file": "查看文件",
            "write_file": "创建文件",
            "Write": "创建文件",
            "write_to_file": "写入文件",
            "edit_file": "编辑代码",
            "Edit": "编辑代码",
            "MultiEdit": "批量改代码",
            "apply_patch": "修改代码",
            "replace_file_content": "修改代码",
            "multi_replace_file_content": "批量改代码",
            "grep_search": "搜索代码",
            "Grep": "搜索代码",
            "find_by_name": "查找文件",
            "Glob": "查找文件",
            "search_web": "网页搜索",
            "web_search": "网页搜索",
            "WebSearch": "网页搜索",
            "WebFetch": "读取网页",
            "invoke_subagent": "调用子任务",
            "Agent": "调用子任务",
            "ask_question": "等待用户选择",
            "AskUserQuestion": "等待用户选择",
            "ask_permission": "请求权限"
        ]

        var latestSteps: [AgyStepItem] = []
        var latestFocus = ""
        var latestThinking = ""
        var latestModel = ""
        var latestTokens = 0
        var latestInputTokens = 0
        var latestOutputTokens = 0
        var latestCacheReadTokens = 0
        var latestTurnStartedAt: TimeInterval? = nil
        var changedFilesMap: [String: (count: Int, isCreated: Bool, order: Int)] = [:]
        var changeOrderCounter = 0
        var timeline: [AgyTranscriptEntry] = []

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }

            let stepIndex = (obj["step_index"] as? Int) ?? (obj["ordinal"] as? Int) ?? timeline.count
            let createdAtStr = obj["created_at"] as? String
            let timeStr = formatIsoClock(createdAtStr)

            if type == "USER_INPUT" {
                if let createdAtStr,
                   let ts = ClockFormatterCache.shared.parseDate(createdAtStr)?.timeIntervalSince1970 {
                    latestTurnStartedAt = ts
                }
                // New user turn starts fresh: never bleed prior turn's completed steps, thinking, or changed files
                latestSteps = []
                latestFocus = ""
                latestThinking = ""
                changedFilesMap.removeAll()

                let rawContent = (obj["content"] as? String) ?? ""
                let cleanUser = extractUserRequest(rawContent)
                if !cleanUser.isEmpty {
                    timeline.append(AgyTranscriptEntry(
                        id: "u-\(stepIndex)",
                        kind: .user,
                        text: cleanUser,
                        detailTags: [],
                        timeLabel: timeStr
                    ))
                }
            } else if type == "PLANNER_RESPONSE" {
                if let model = obj["model"] as? String, !model.isEmpty {
                    latestModel = model
                }
                let inTok = (obj["input_tokens"] as? Int) ?? 0
                let outTok = (obj["output_tokens"] as? Int) ?? 0
                let cacheTok = (obj["cache_read_tokens"] as? Int) ?? 0
                if inTok + outTok > 0 {
                    latestTokens = inTok + outTok
                    latestInputTokens = inTok
                    latestOutputTokens = outTok
                    latestCacheReadTokens = cacheTok
                }

                if let thinking = obj["thinking"] as? String {
                    let cleanThought = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanThought.isEmpty {
                        latestThinking = cleanThought
                    }
                }

                // Parse tool calls (steps, focus, changed files, and meaningful tool pills)
                if let toolCalls = obj["tool_calls"] as? [[String: Any]] {
                    var visibleTools: [String] = []
                    for tc in toolCalls {
                        let name = (tc["name"] as? String) ?? ""
                        let args = tc["args"] as? [String: Any] ?? [:]

                        if name == "update_steps" {
                            if let parsedSteps = parseStepsArg(args["steps"]), !parsedSteps.isEmpty {
                                latestSteps = parsedSteps
                            }
                        } else if name == "update_focus" {
                            if let focusStr = unquoteJSONString(args["focus"]), !focusStr.isEmpty {
                                latestFocus = focusStr
                            }
                        } else if !name.isEmpty {
                            let label = toolDisplayMap[name] ?? name
                            if name == "run_command", let summary = unquoteJSONString(args["toolSummary"]), !summary.isEmpty {
                                visibleTools.append("\(label): \(summary)")
                            } else if (name == "edit_file" || name == "write_file" || name == "write_to_file" || name == "replace_file_content" || name == "multi_replace_file_content"),
                                      let filePath = unquoteJSONString(args["Path"]) ?? unquoteJSONString(args["TargetFile"]) ?? unquoteJSONString(args["path"]),
                                      !filePath.isEmpty {
                                let isWrite = (name == "write_file" || name == "write_to_file")
                                changeOrderCounter += 1
                                let existing = changedFilesMap[filePath]
                                changedFilesMap[filePath] = (
                                    count: (existing?.count ?? 0) + 1,
                                    isCreated: (existing?.isCreated ?? false) || isWrite,
                                    order: changeOrderCounter
                                )
                                visibleTools.append("\(label): \(URL(fileURLWithPath: filePath).lastPathComponent)")
                            } else if name == "read_file" || name == "view_file",
                                      let filePath = unquoteJSONString(args["Path"]) ?? unquoteJSONString(args["AbsolutePath"]),
                                      !filePath.isEmpty {
                                visibleTools.append("\(label): \(URL(fileURLWithPath: filePath).lastPathComponent)")
                            } else {
                                visibleTools.append(label)
                            }
                        }
                    }

                    if !visibleTools.isEmpty {
                        timeline.append(AgyTranscriptEntry(
                            id: "t-\(stepIndex)",
                            kind: .tools,
                            text: visibleTools.joined(separator: " · "),
                            detailTags: Array(visibleTools.prefix(4)),
                            timeLabel: timeStr
                        ))
                    }
                }

                if let content = obj["content"] as? String {
                    let cleanReply = content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanReply.isEmpty {
                        timeline.append(AgyTranscriptEntry(
                            id: "a-\(stepIndex)",
                            kind: .assistant,
                            text: String(cleanReply.prefix(4000)),
                            detailTags: [],
                            timeLabel: timeStr
                        ))
                    }
                }
            } else if type == "event_msg" || type == "response_item" || type == "token_usage_record" || type == "session_meta" || type == "turn_context" {
                // Codex / ChatGPT Desktop rollout JSONL entry
                let codexTime = formatIsoClock(obj["timestamp"] as? String)
                guard let payload = obj["payload"] as? [String: Any] else { continue }

                if type == "event_msg", let evType = payload["type"] as? String {
                    if evType == "task_started" {
                        if let tsStr = obj["timestamp"] as? String,
                           let ts = ClockFormatterCache.shared.parseDate(tsStr)?.timeIntervalSince1970 {
                            latestTurnStartedAt = ts
                        }
                        latestSteps = []
                        latestFocus = ""
                        latestThinking = ""
                        changedFilesMap.removeAll()
                    } else if evType == "thread_settings_applied",
                              let settings = payload["thread_settings"] as? [String: Any],
                              let model = settings["model"] as? String, !model.isEmpty {
                        latestModel = model
                    } else if evType == "token_count",
                              let info = payload["info"] as? [String: Any] {
                        let usage = (info["last_token_usage"] as? [String: Any])
                            ?? (info["total_token_usage"] as? [String: Any])
                        if let usage {
                            let inTok = (usage["input_tokens"] as? Int) ?? 0
                            let outTok = (usage["output_tokens"] as? Int) ?? 0
                            let cacheTok = (usage["cached_input_tokens"] as? Int) ?? 0
                            if inTok + outTok > 0 {
                                latestTokens = inTok + outTok
                                latestInputTokens = inTok
                                latestOutputTokens = outTok
                                latestCacheReadTokens = cacheTok
                            }
                        }
                    } else if evType == "item_completed",
                              let item = payload["item"] as? [String: Any],
                              let itemType = item["type"] as? String,
                              itemType == "UserMessage",
                              let contentArr = item["content"] as? [[String: Any]] {
                        let texts = contentArr.compactMap { part -> String? in
                            if let txt = part["text"] as? String { return txt }
                            return nil
                        }
                        let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !joined.isEmpty {
                            timeline.append(AgyTranscriptEntry(
                                id: "cu-\(stepIndex)",
                                kind: .user,
                                text: String(joined.prefix(2000)),
                                detailTags: [],
                                timeLabel: codexTime
                            ))
                        }
                    }
                } else if type == "token_usage_record" {
                    if let model = payload["model"] as? String, !model.isEmpty {
                        latestModel = model
                    }
                    if let usage = payload["usage"] as? [String: Any] {
                        let inTok = (usage["input_tokens"] as? Int) ?? 0
                        let outTok = (usage["output_tokens"] as? Int) ?? 0
                        let cacheTok = (usage["cached_input_tokens"] as? Int) ?? 0
                        if inTok + outTok > 0 {
                            latestTokens = inTok + outTok
                            latestInputTokens = inTok
                            latestOutputTokens = outTok
                            latestCacheReadTokens = cacheTok
                        }
                    }
                } else if type == "response_item", let itemType = payload["type"] as? String {
                    if itemType == "reasoning", let summaries = payload["summary"] as? [[String: Any]] {
                        let summaryTexts = summaries.compactMap { ($0["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        if !summaryTexts.isEmpty {
                            let cleaned = summaryTexts.joined(separator: "\n")
                                .replacingOccurrences(of: "**", with: "")
                            latestThinking = cleaned
                            if let firstLine = cleaned.split(separator: "\n").first {
                                latestFocus = String(firstLine.prefix(80))
                            }
                        }
                    } else if itemType == "function_call" || itemType == "custom_tool_call" {
                        let toolName = (payload["name"] as? String) ?? ""
                        let rawArgsStr = (payload["arguments"] as? String) ?? (payload["input"] as? String) ?? ""
                        let argsDict: [String: Any] = {
                            if let dict = payload["arguments"] as? [String: Any] { return dict }
                            if let data = rawArgsStr.data(using: .utf8),
                               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                return parsed
                            }
                            return [:]
                        }()

                        if toolName == "update_plan", let planArr = argsDict["plan"] as? [[String: Any]] {
                            let parsedSteps: [AgyStepItem] = planArr.prefix(12).compactMap { item in
                                guard let stepTitle = (item["step"] as? String) ?? (item["title"] as? String),
                                      !stepTitle.isEmpty else { return nil }
                                let rawStatus = ((item["status"] as? String) ?? "pending").lowercased()
                                let mapped: String
                                if rawStatus == "completed" || rawStatus == "done" {
                                    mapped = "done"
                                } else if rawStatus == "in_progress" || rawStatus == "running" {
                                    mapped = "in_progress"
                                } else if rawStatus == "failed" || rawStatus == "error" {
                                    mapped = "failed"
                                } else {
                                    mapped = "pending"
                                }
                                return AgyStepItem(title: String(stepTitle.prefix(48)), status: mapped)
                            }
                            if !parsedSteps.isEmpty {
                                latestSteps = parsedSteps
                            }
                        } else if !toolName.isEmpty {
                            var toolTag = toolDisplayMap[toolName] ?? toolName
                            if toolName == "exec_command" || toolName == "shell" || toolName == "shell_command" {
                                let cmd: String = {
                                    if let s = argsDict["cmd"] as? String { return s }
                                    if let s = argsDict["command"] as? String { return s }
                                    if let arr = argsDict["command"] as? [String] { return arr.joined(separator: " ") }
                                    return ""
                                }()
                                toolTag = cmd.isEmpty ? "运行命令" : "运行命令: \(String(cmd.prefix(48)))"
                            } else if toolName == "apply_patch" {
                                let patchBody = (argsDict["input"] as? String) ?? (argsDict["patch"] as? String) ?? rawArgsStr
                                let patchFiles = extractApplyPatchFiles(from: patchBody)
                                for pf in patchFiles {
                                    changeOrderCounter += 1
                                    let existing = changedFilesMap[pf.path]
                                    changedFilesMap[pf.path] = (
                                        count: (existing?.count ?? 0) + 1,
                                        isCreated: (existing?.isCreated ?? false) || pf.isCreated,
                                        order: changeOrderCounter
                                    )
                                }
                                if let first = patchFiles.first {
                                    toolTag = "修改代码: \(URL(fileURLWithPath: first.path).lastPathComponent)"
                                } else {
                                    toolTag = "修改代码"
                                }
                            } else if toolName.hasPrefix("mcp__") {
                                let short = toolName.split(separator: "_").last.map(String.init) ?? toolName
                                toolTag = "MCP: \(short)"
                            } else if toolName == "web_search" {
                                toolTag = "网页搜索"
                            } else if toolName == "tool_search" {
                                toolTag = "检索工具"
                            }

                            timeline.append(AgyTranscriptEntry(
                                id: "ct-\(stepIndex)",
                                kind: .tools,
                                text: toolTag,
                                detailTags: [toolTag],
                                timeLabel: codexTime
                            ))
                        }
                    } else if itemType == "message",
                              let role = payload["role"] as? String,
                              role == "assistant",
                              let contentArr = payload["content"] as? [[String: Any]] {
                        let texts = contentArr.compactMap { part -> String? in
                            let pt = (part["type"] as? String) ?? ""
                            if pt == "output_text" || pt == "text", let txt = part["text"] as? String {
                                return txt
                            }
                            return nil
                        }
                        let cleanReply = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanReply.isEmpty {
                            timeline.append(AgyTranscriptEntry(
                                id: "ca-\(stepIndex)",
                                kind: .assistant,
                                text: String(cleanReply.prefix(4000)),
                                detailTags: [],
                                timeLabel: codexTime
                            ))
                        }
                    }
                }
            }
        }

        // Keep the latest 14 entries so rendering stays ultra-snappy
        let recentEntries = Array(timeline.suffix(14))
        let changedFiles = changedFilesMap
            .sorted { $0.value.order > $1.value.order }
            .prefix(12)
            .map { AgyChangedFile(path: $0.key, editCount: $0.value.count, isCreated: $0.value.isCreated) }

        return AgyTranscriptSnapshot(
            sessionID: sessionID,
            steps: latestSteps,
            latestFocus: latestFocus,
            latestThinking: String(latestThinking.prefix(4000)),
            latestModel: latestModel,
            latestTokens: latestTokens,
            latestInputTokens: latestInputTokens,
            latestOutputTokens: latestOutputTokens,
            latestCacheReadTokens: latestCacheReadTokens,
            latestTurnStartedAt: latestTurnStartedAt,
            changedFiles: changedFiles,
            entries: recentEntries
        )
    }

    nonisolated private static func extractApplyPatchFiles(from patchText: String) -> [(path: String, isCreated: Bool)] {
        guard !patchText.isEmpty else { return [] }
        var results: [(path: String, isCreated: Bool)] = []
        for rawLine in patchText.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("*** Update File:") {
                let p = line.replacingOccurrences(of: "*** Update File:", with: "").trimmingCharacters(in: .whitespaces)
                if !p.isEmpty { results.append((p, false)) }
            } else if line.hasPrefix("*** Add File:") {
                let p = line.replacingOccurrences(of: "*** Add File:", with: "").trimmingCharacters(in: .whitespaces)
                if !p.isEmpty { results.append((p, true)) }
            }
        }
        return results
    }

    nonisolated private static func extractUserRequest(_ raw: String) -> String {
        if let start = raw.range(of: "<USER_REQUEST>"),
           let end = raw.range(of: "</USER_REQUEST>", range: start.upperBound..<raw.endIndex) {
            return raw[start.upperBound..<end.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func unquoteJSONString(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        return trimmed
    }

    nonisolated private static func parseStepsArg(_ value: Any?) -> [AgyStepItem]? {
        if let rawStr = value as? String,
           let data = rawStr.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([AgyStepItem].self, from: data) {
            return decoded
        }
        if let arr = value as? [[String: Any]] {
            return arr.compactMap { dict in
                guard let title = dict["title"] as? String,
                      let status = dict["status"] as? String else { return nil }
                return AgyStepItem(title: title, status: status)
            }
        }
        return nil
    }

    nonisolated private static func formatIsoClock(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        return ClockFormatterCache.shared.formatClock(iso)
    }
}

private final class ClockFormatterCache: @unchecked Sendable {
    static let shared = ClockFormatterCache()

    private let lock = NSLock()
    private let isoStandard: ISO8601DateFormatter
    private let isoFractional: ISO8601DateFormatter
    private let clockFormatter: DateFormatter

    private init() {
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        self.isoStandard = std

        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFractional = frac

        let out = DateFormatter()
        out.dateFormat = "HH:mm"
        self.clockFormatter = out
    }

    func parseDate(_ iso: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return isoFractional.date(from: iso) ?? isoStandard.date(from: iso)
    }

    func formatClock(_ iso: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let date = isoFractional.date(from: iso) ?? isoStandard.date(from: iso) {
            return clockFormatter.string(from: date)
        }
        return ""
    }
}
