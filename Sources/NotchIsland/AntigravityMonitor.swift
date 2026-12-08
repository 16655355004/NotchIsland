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
        guard !id.isEmpty, id != "default" else { return nil }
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
            waitingBackground: newStatus == .running ? waitingBackground : false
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

struct AgyTranscriptSnapshot: Equatable {
    let sessionID: String
    let steps: [AgyStepItem]
    let latestFocus: String
    let latestThinking: String
    let latestModel: String
    let latestTokens: Int
    let latestTurnStartedAt: TimeInterval?
    let entries: [AgyTranscriptEntry]

    var doneStepCount: Int {
        steps.filter(\.isDone).count
    }

    var progressRatio: Double {
        guard !steps.isEmpty else { return 0 }
        return Double(doneStepCount) / Double(steps.count)
    }

    var formattedTokens: String {
        guard latestTokens > 0 else { return "" }
        if latestTokens >= 1000 {
            return String(format: "%.1fk tok", Double(latestTokens) / 1000.0)
        }
        return "\(latestTokens) tok"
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
    @Published private(set) var sessions: [AgySessionStatus] = []
    @Published var selectedSessionID: String?
    @Published private(set) var activeTranscript: AgyTranscriptSnapshot?
    @Published private(set) var copiedEntryID: String?
    @Published private(set) var isHookConfigured: Bool = false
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

    func focusAntigravityApp() {
        let candidates = ["Antigravity", "Google Antigravity"]
        for app in NSWorkspace.shared.runningApplications {
            if let name = app.localizedName,
               candidates.contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
    }

    func refreshSelectedTranscript(force: Bool = false) {
        guard let session = displayedSession,
              let url = session.resolvedTranscriptURL else {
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

        if !force,
           lastTranscriptPath == path,
           let lastMod = lastTranscriptModDate,
           modDate <= lastMod {
            return
        }

        lastTranscriptPath = path
        lastTranscriptModDate = modDate
        let sessionID = session.id

        Task.detached(priority: .utility) {
            let parsed = Self.parseTranscriptTail(url: url, sessionID: sessionID)
            await MainActor.run { [weak self] in
                guard let self, self.displayedSession?.id == sessionID else { return }
                self.activeTranscript = parsed
            }
        }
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

        // Active liveness + fallback safety poll at 1.5s
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reloadIfNeeded(suppressAlerts: false)
                self.reconcileActiveSessionsIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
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
        try? handle.seek(toOffset: fileSize - readSize)
        let data = handle.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return nil }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard let lastLine = lines.last,
              let lineData = lastLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let type = obj["type"] as? String else {
            return nil
        }

        let createdAt = (obj["created_at"] as? String).flatMap { ClockFormatterCache.shared.parseDate($0)?.timeIntervalSince1970 }

        guard type == "PLANNER_RESPONSE" else {
            return TranscriptTailCheck(isCompletedFinalReply: false, createdAt: createdAt)
        }

        let status = (obj["status"] as? String) ?? ""
        let toolCalls = obj["tool_calls"] as? [[String: Any]] ?? []
        let content = ((obj["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isFinal = (status == "DONE" || status.isEmpty) && toolCalls.isEmpty && !content.isEmpty
        return TranscriptTailCheck(isCompletedFinalReply: isFinal, createdAt: createdAt)
    }

    // MARK: - One-Click Official Antigravity Hook Installer & Health Check
    func checkHookStatus() {
        let hooksURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/hooks.json")
        guard let data = try? Data(contentsOf: hooksURL),
              let text = String(data: data, encoding: .utf8) else {
            isHookConfigured = false
            return
        }
        isHookConfigured = text.contains("agy_status_hook.py")
        if isHookConfigured {
            syncBundledHookScriptIfOutdated()
        }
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
        try? sourceData.write(to: installedScriptURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedScriptURL.path)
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

        // Copy hook script into stable Application Support path so moving the .app never breaks hooks
        let installedScriptURL = appSupportDir.appendingPathComponent("agy_status_hook.py")
        do {
            if fm.fileExists(atPath: installedScriptURL.path) {
                try fm.removeItem(at: installedScriptURL)
            }
            try fm.copyItem(at: sourceScript, to: installedScriptURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedScriptURL.path)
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

            let scriptPath = installedScriptURL.path
            let pythonCmd = "/usr/bin/python3"

            // Write using Antigravity's native top-level named group schema, preserving all other user hook groups
            let makeDirectEntry: (String) -> [[String: Any]] = { event in
                [
                    [
                        "type": "command",
                        "command": "\(pythonCmd) '\(scriptPath)' '\(event)'",
                        "timeout": 5
                    ]
                ]
            }
            let makeMatcherEntry: (String) -> [[String: Any]] = { event in
                [
                    [
                        "matcher": "*",
                        "hooks": [
                            [
                                "type": "command",
                                "command": "\(pythonCmd) '\(scriptPath)' '\(event)'",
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

        let maxBytes: UInt64 = 384 * 1024
        let fileSize = (try? handle.seekToEnd()) ?? 0
        var offset: UInt64 = 0
        if fileSize > maxBytes {
            offset = fileSize - maxBytes
            try? handle.seek(toOffset: offset)
        } else {
            try? handle.seek(toOffset: 0)
        }

        let data = handle.readDataToEndOfFile()
        guard let rawText = String(data: data, encoding: .utf8) else { return nil }

        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true)
        if offset > 0 && !lines.isEmpty {
            // Drop potentially partial first line when seeking mid-file
            lines.removeFirst()
        }

        let toolDisplayMap: [String: String] = [
            "run_command": "运行命令",
            "read_file": "读取文件",
            "view_file": "查看文件",
            "write_file": "创建文件",
            "write_to_file": "写入文件",
            "edit_file": "编辑代码",
            "replace_file_content": "修改代码",
            "multi_replace_file_content": "批量改代码",
            "grep_search": "搜索代码",
            "find_by_name": "查找文件",
            "search_web": "网页搜索",
            "invoke_subagent": "调用子任务",
            "ask_question": "等待用户选择",
            "ask_permission": "请求权限"
        ]

        var latestSteps: [AgyStepItem] = []
        var latestFocus = ""
        var latestThinking = ""
        var latestModel = ""
        var latestTokens = 0
        var latestTurnStartedAt: TimeInterval? = nil
        var timeline: [AgyTranscriptEntry] = []

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }

            let stepIndex = (obj["step_index"] as? Int) ?? timeline.count
            let createdAtStr = obj["created_at"] as? String
            let timeStr = formatIsoClock(createdAtStr)

            if type == "USER_INPUT" {
                if let createdAtStr,
                   let ts = ClockFormatterCache.shared.parseDate(createdAtStr)?.timeIntervalSince1970 {
                    latestTurnStartedAt = ts
                }
                // New user turn starts fresh: never bleed prior turn's completed steps or thinking
                latestSteps = []
                latestFocus = ""
                latestThinking = ""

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
                if inTok + outTok > 0 {
                    latestTokens = inTok + outTok
                }

                if let thinking = obj["thinking"] as? String {
                    let cleanThought = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanThought.isEmpty {
                        latestThinking = cleanThought
                    }
                }

                // Parse tool calls (steps, focus, and meaningful tool pills)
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
                            } else if (name == "edit_file" || name == "write_file" || name == "read_file"),
                                      let filePath = unquoteJSONString(args["Path"]), !filePath.isEmpty {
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
            }
        }

        // Keep the latest 14 entries so rendering stays ultra-snappy
        let recentEntries = Array(timeline.suffix(14))

        return AgyTranscriptSnapshot(
            sessionID: sessionID,
            steps: latestSteps,
            latestFocus: latestFocus,
            latestThinking: String(latestThinking.prefix(4000)),
            latestModel: latestModel,
            latestTokens: latestTokens,
            latestTurnStartedAt: latestTurnStartedAt,
            entries: recentEntries
        )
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
