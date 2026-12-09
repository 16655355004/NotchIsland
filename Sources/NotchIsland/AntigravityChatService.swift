import AppKit
import Foundation
import Combine

struct AgyChatMessage: Identifiable, Equatable {
    enum Role: Equatable {
        case user
        case assistant
        case error
    }

    let id: UUID
    let role: Role
    var text: String
    let timestamp: Date
    var isStreaming: Bool = false
}

/// Safe Antigravity CLI bridge using the official `agy` binary in `--sandbox` mode.
/// Never passes `--dangerously-skip-permissions` and always honors Antigravity's built-in policies.
@MainActor
final class AntigravityChatService: ObservableObject {
    @Published private(set) var messages: [AgyChatMessage] = []
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var liveStatusText: String = ""
    @Published private(set) var conversationID: String?
    @Published private(set) var copiedMessageID: UUID?
    @Published var workingDirectory: URL
    @Published private(set) var recentWorkspaces: [URL] = []
    @Published var pendingDraftPrompt: String?
    @Published var shouldAutoSendPendingPrompt: Bool = false
    @Published var routeQuickChatToAgySpark: Bool {
        didSet {
            UserDefaults.standard.set(routeQuickChatToAgySpark, forKey: routeToAgySparkKey)
        }
    }

    var onChatEventAlert: ((AgyAlertEvent) -> Void)?

    private let recentWorkspacesKey = "com.dwh.NotchIsland.recentAgyWorkspaces"
    private let routeToAgySparkKey = "com.dwh.NotchIsland.routeQuickChatToAgySpark"
    private var activeProcess: Process?
    private var activeAssistantMessageID: UUID?
    private var copiedClearTask: Task<Void, Never>?
    private var wasStoppedByUser = false

    private let agyBinaryCandidates = [
        "\(NSHomeDirectory())/.local/bin/agy",
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy"
    ]

    init() {
        let defaultDir = URL(fileURLWithPath: NSHomeDirectory())
        self.workingDirectory = defaultDir
        if UserDefaults.standard.object(forKey: routeToAgySparkKey) != nil {
            self.routeQuickChatToAgySpark = UserDefaults.standard.bool(forKey: routeToAgySparkKey)
        } else {
            self.routeQuickChatToAgySpark = Self.locateAgySparkApp() != nil
        }
        loadRecentWorkspaces()
    }

    static func locateAgySparkApp() -> URL? {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.dwh.AGYSpark"),
           FileManager.default.fileExists(atPath: appURL.path) {
            return appURL
        }
        let candidates = [
            "/Applications/AGYSpark.app",
            "\(NSHomeDirectory())/Applications/AGYSpark.app",
            "\(NSHomeDirectory())/jisoo/AgyDesk/AGYSpark.app"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    @discardableResult
    static func openAgySparkURL(_ url: URL) -> Bool {
        let isRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.dwh.AGYSpark"
        }
        if isRunning {
            return NSWorkspace.shared.open(url)
        }
        if let appURL = locateAgySparkApp() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { _, _ in }
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    var isAgySparkInstalled: Bool {
        Self.locateAgySparkApp() != nil
    }

    var isAgySparkLinked: Bool {
        routeQuickChatToAgySpark && isAgySparkInstalled
    }

    @discardableResult
    func openInAgySpark(
        prompt: String? = nil,
        sessionID: String? = nil,
        cwd: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        mode: String? = nil,
        autoSend: Bool = true
    ) -> Bool {
        var components = URLComponents()
        components.scheme = "agyspark"
        let effectiveCwd = (cwd?.isEmpty == false) ? cwd! : workingDirectory.path
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "cwd", value: effectiveCwd)
        ]

        if let model, !model.isEmpty {
            queryItems.append(URLQueryItem(name: "model", value: model))
        }
        if let effort, !effort.isEmpty {
            queryItems.append(URLQueryItem(name: "effort", value: effort))
        }
        if let mode, !mode.isEmpty {
            queryItems.append(URLQueryItem(name: "mode", value: mode))
        }

        if let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            components.host = "ask"
            queryItems.append(URLQueryItem(name: "text", value: prompt))
            if autoSend {
                queryItems.append(URLQueryItem(name: "send", value: "1"))
            }
        } else {
            components.host = "open"
            if let sid = sessionID, !sid.isEmpty {
                queryItems.append(URLQueryItem(name: "session", value: sid))
            }
        }
        components.queryItems = queryItems
        guard let url = components.url else { return false }
        let ok = Self.openAgySparkURL(url)
        if ok && prompt != nil {
            liveStatusText = "已发送到 AGYSpark"
        }
        return ok
    }

    @discardableResult
    func startNewConversationInAgySpark(cwd: String? = nil) -> Bool {
        var components = URLComponents()
        components.scheme = "agyspark"
        components.host = "new"
        let effectiveCwd = (cwd?.isEmpty == false) ? cwd! : workingDirectory.path
        components.queryItems = [URLQueryItem(name: "cwd", value: effectiveCwd)]
        guard let url = components.url else { return false }
        return Self.openAgySparkURL(url)
    }

    @discardableResult
    func updateAgySparkConfig(
        cwd: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        mode: String? = nil
    ) -> Bool {
        var components = URLComponents()
        components.scheme = "agyspark"
        components.host = "config"
        var items: [URLQueryItem] = []
        if let cwd, !cwd.isEmpty { items.append(URLQueryItem(name: "cwd", value: cwd)) }
        if let model, !model.isEmpty { items.append(URLQueryItem(name: "model", value: model)) }
        if let effort, !effort.isEmpty { items.append(URLQueryItem(name: "effort", value: effort)) }
        if let mode, !mode.isEmpty { items.append(URLQueryItem(name: "mode", value: mode)) }
        components.queryItems = items
        guard let url = components.url else { return false }
        return Self.openAgySparkURL(url)
    }

    var agyBinaryPath: String? {
        AgyEnvironmentManager.locateAgyCli()
    }

    var isCliAvailable: Bool {
        agyBinaryPath != nil
    }

    var workspaceDisplayName: String {
        let home = NSHomeDirectory()
        if workingDirectory.path == home { return "~" }
        return workingDirectory.lastPathComponent
    }

    func pickWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = workingDirectory
        panel.prompt = "选择工作目录"
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 5)

        if panel.runModal() == .OK, let url = panel.url {
            selectWorkingDirectory(url)
        }
    }

    func selectWorkingDirectory(_ url: URL) {
        let standardized = url.standardizedFileURL
        workingDirectory = standardized
        recentWorkspaces.removeAll { $0.standardizedFileURL == standardized }
        recentWorkspaces.insert(standardized, at: 0)
        if recentWorkspaces.count > 5 {
            recentWorkspaces = Array(recentWorkspaces.prefix(5))
        }
        UserDefaults.standard.set(recentWorkspaces.map(\.path), forKey: recentWorkspacesKey)
    }

    func stageDraftPrompt(_ text: String, autoSend: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        shouldAutoSendPendingPrompt = autoSend
        pendingDraftPrompt = String(trimmed.prefix(3000))
    }

    private func loadRecentWorkspaces() {
        let paths = UserDefaults.standard.stringArray(forKey: recentWorkspacesKey) ?? []
        let fm = FileManager.default
        let valid = paths.compactMap { path -> URL? in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return URL(fileURLWithPath: path)
        }
        recentWorkspaces = Array(valid.prefix(5))
        if let first = recentWorkspaces.first {
            workingDirectory = first
        }
    }

    func newConversation() {
        stopGeneration()
        conversationID = nil
        messages.removeAll()
        liveStatusText = ""
    }

    func copyMessage(_ message: AgyChatMessage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(message.text, forType: .string)

        copiedMessageID = message.id
        copiedClearTask?.cancel()
        copiedClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copiedMessageID = nil
        }
    }

    func stopGeneration() {
        guard let proc = activeProcess else { return }
        wasStoppedByUser = true
        if proc.isRunning {
            proc.terminate()
        }
        activeProcess = nil
        isStreaming = false
        liveStatusText = "已停止生成"

        if let msgID = activeAssistantMessageID,
           let idx = messages.firstIndex(where: { $0.id == msgID }) {
            messages[idx].isStreaming = false
            if messages[idx].text.isEmpty {
                messages[idx].text = "（已手动停止）"
            }
        }
        activeAssistantMessageID = nil
    }

    func sendPrompt(_ rawPrompt: String) {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isStreaming else { return }

        guard let agyPath = agyBinaryPath else {
            let errText = "未找到官方 agy CLI（预期路径 ~/.local/bin/agy），请先安装 Antigravity CLI。"
            messages.append(AgyChatMessage(id: UUID(), role: .error, text: errText, timestamp: Date()))
            return
        }

        messages.append(AgyChatMessage(id: UUID(), role: .user, text: prompt, timestamp: Date()))
        let assistantMsg = AgyChatMessage(id: UUID(), role: .assistant, text: "", timestamp: Date(), isStreaming: true)
        messages.append(assistantMsg)
        activeAssistantMessageID = assistantMsg.id
        isStreaming = true
        wasStoppedByUser = false
        liveStatusText = "正在连接 Antigravity…"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: agyPath)
        process.currentDirectoryURL = workingDirectory

        // Strictly compliant flags: official stream-json + sandbox mode, never bypassing permissions
        var args = ["--output-format", "stream-json", "--sandbox"]
        if let convID = conversationID, !convID.isEmpty {
            args.append(contentsOf: ["--conversation", convID])
        }
        args.append(contentsOf: ["-p", prompt])
        process.arguments = args

        var env = ProcessInfo.processInfo.environment
        let extraPaths = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + (env["PATH"].map { ":\($0)" } ?? "")
        // Ensure clean CLI session without leaking unrelated host env vars
        env.removeValue(forKey: "ANTIGRAVITY_LS_ADDRESS")
        env.removeValue(forKey: "ANTIGRAVITY_CSRF_TOKEN")
        env.removeValue(forKey: "ANTIGRAVITY_CONVERSATION_ID")
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        self.activeProcess = process

        let lineBuffer = LockedLineBuffer()
        let stderrAccumulator = LockedDataBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let lines = lineBuffer.append(chunk)
            guard !lines.isEmpty else { return }
            Task { @MainActor [weak self] in
                for line in lines {
                    self?.handleStreamLine(line, userPrompt: prompt)
                }
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stderrAccumulator.append(chunk)
        }

        process.terminationHandler = { [weak self] proc in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            let trailing = lineBuffer.flushRemainder()
            let errString = stderrAccumulator.string()

            Task { @MainActor [weak self] in
                guard let self else { return }
                for line in trailing {
                    self.handleStreamLine(line, userPrompt: prompt)
                }
                self.handleProcessExit(status: proc.terminationStatus, stderr: errString, userPrompt: prompt)
            }
        }

        do {
            try process.run()
        } catch {
            isStreaming = false
            activeProcess = nil
            liveStatusText = ""
            if let idx = messages.firstIndex(where: { $0.id == assistantMsg.id }) {
                messages[idx] = AgyChatMessage(
                    id: assistantMsg.id,
                    role: .error,
                    text: "启动 agy 失败：\(error.localizedDescription)",
                    timestamp: Date()
                )
            }
            activeAssistantMessageID = nil
        }
    }

    private func handleStreamLine(_ line: String, userPrompt: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else {
            return
        }

        switch event {
        case "init":
            if let convID = json["conversation_id"] as? String, !convID.isEmpty {
                conversationID = convID
            }
            liveStatusText = "思考中…"

        case "step_update":
            guard let step = json["step_update"] as? [String: Any] else { return }
            if let convID = step["conversation_id"] as? String, !convID.isEmpty {
                conversationID = convID
            }

            let stepType = (step["step_type"] as? String) ?? ""
            let stepState = (step["state"] as? String) ?? ""

            if let delta = step["text_delta"] as? String, !delta.isEmpty {
                liveStatusText = "正在回复…"
                appendDeltaToAssistant(delta)
            } else if stepType == "ask_question" || stepType == "ask_permission" || stepType == "ask_custom_permission" || stepState == "WAITING_FOR_USER" {
                liveStatusText = "需要你的确认或选择"
                emitAlert(kind: .approval, title: "Antigravity 需要你的确认", subtitle: String(userPrompt.prefix(64)))
            } else if stepType != "user_input" && stepType != "agent_response" && !stepType.isEmpty {
                liveStatusText = "执行步骤：\(stepType)"
            }

        case "result":
            guard let res = json["result"] as? [String: Any] else { return }
            if let convID = res["conversation_id"] as? String, !convID.isEmpty {
                conversationID = convID
            }
            let status = (res["status"] as? String) ?? "SUCCESS"
            let finalResponse = (res["response"] as? String) ?? ""
            let errMsg = (res["error"] as? String) ?? ""

            if status == "ERROR" || !errMsg.isEmpty {
                let displayErr = errMsg.isEmpty ? "Antigravity 返回执行错误" : errMsg
                finalizeAssistantAsError(displayErr)
                liveStatusText = "执行失败"
                emitAlert(kind: .error, title: "灵动岛对话失败", subtitle: String(displayErr.prefix(80)))
            } else {
                if let msgID = activeAssistantMessageID,
                   let idx = messages.firstIndex(where: { $0.id == msgID }) {
                    if messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !finalResponse.isEmpty {
                        messages[idx].text = finalResponse.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        messages[idx].text = messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    messages[idx].isStreaming = false
                }
                liveStatusText = "已完成"
                let summary = finalResponse.trimmingCharacters(in: .whitespacesAndNewlines)
                emitAlert(
                    kind: .success,
                    title: "Antigravity 回复完成",
                    subtitle: summary.isEmpty ? String(userPrompt.prefix(64)) : String(summary.replacingOccurrences(of: "\n", with: " ").prefix(76))
                )
            }

        default:
            break
        }
    }

    private func handleProcessExit(status: Int32, stderr: String, userPrompt: String) {
        activeProcess = nil
        let wasStreaming = isStreaming
        isStreaming = false

        guard !wasStoppedByUser else {
            wasStoppedByUser = false
            return
        }

        if let msgID = activeAssistantMessageID,
           let idx = messages.firstIndex(where: { $0.id == msgID }) {
            if messages[idx].isStreaming {
                messages[idx].isStreaming = false
                if status != 0 {
                    let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    let display = msg.isEmpty ? "进程异常退出 (exit \(status))" : String(msg.prefix(240))
                    messages[idx] = AgyChatMessage(id: msgID, role: .error, text: display, timestamp: Date())
                    liveStatusText = "执行失败"
                    if wasStreaming {
                        emitAlert(kind: .error, title: "灵动岛对话失败", subtitle: String(display.prefix(76)))
                    }
                } else if messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    messages[idx].text = "（无回复内容）"
                }
            }
        }
        activeAssistantMessageID = nil
    }

    private func appendDeltaToAssistant(_ delta: String) {
        guard let msgID = activeAssistantMessageID,
              let idx = messages.firstIndex(where: { $0.id == msgID }) else { return }
        messages[idx].text += delta
    }

    private func finalizeAssistantAsError(_ errorText: String) {
        guard let msgID = activeAssistantMessageID,
              let idx = messages.firstIndex(where: { $0.id == msgID }) else { return }
        messages[idx] = AgyChatMessage(
            id: msgID,
            role: .error,
            text: errorText,
            timestamp: Date(),
            isStreaming: false
        )
    }

    private func emitAlert(kind: AgyAlertKind, title: String, subtitle: String) {
        let alert = AgyAlertEvent(
            id: UUID().uuidString,
            conversationId: conversationID ?? "island-chat",
            kind: kind,
            title: title,
            subtitle: subtitle,
            workspace: workspaceDisplayName,
            timestamp: Date().timeIntervalSince1970
        )
        onChatEventAlert?(alert)
    }
}

private final class LockedLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(data)

        var lines: [String] = []
        while let newlineRange = buffer.firstRange(of: Data([0x0A])) {
            let lineData = buffer.subdata(in: buffer.startIndex..<newlineRange.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<newlineRange.upperBound)
            if let str = String(data: lineData, encoding: .utf8) {
                lines.append(str)
            }
        }
        return lines
    }

    func flushRemainder() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return [] }
        let rest = String(data: buffer, encoding: .utf8) ?? ""
        buffer.removeAll()
        return rest.isEmpty ? [] : [rest]
    }
}

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        if data.count < 32_768 {
            data.append(chunk)
        }
    }

    func string() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
