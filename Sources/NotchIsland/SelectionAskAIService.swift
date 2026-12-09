import AppKit
import Combine
import Foundation
import SwiftUI

enum AIReasoningEffort: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case low
    case medium
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "默认"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

struct OpenAIModelProfile: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var baseURL: String
    var apiKey: String
    var model: String
    var reasoningEffort: AIReasoningEffort

    var hasAPIKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var normalizedCompletionsURL: URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        guard !raw.isEmpty else { return nil }
        let url: URL?
        if raw.hasSuffix("/chat/completions") {
            url = URL(string: raw)
        } else {
            url = URL(string: "\(raw)/chat/completions")
        }
        guard let url, ShellSecurity.isAllowedAIEndpointURL(url) else { return nil }
        return url
    }
}

struct AskAIConfig: Codable, Equatable, Sendable {
    var activeProfileID: String
    var profiles: [OpenAIModelProfile]

    static func defaultConfig() -> AskAIConfig {
        let deepseek = OpenAIModelProfile(
            id: "preset-deepseek",
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "",
            model: "deepseek-chat",
            reasoningEffort: .medium
        )
        return AskAIConfig(
            activeProfileID: deepseek.id,
            profiles: [deepseek]
        )
    }
}

/// OpenAI-compatible streaming AI Ask service for the floating selection popup.
/// Supports preset & custom OpenAI endpoints, per-profile API keys (0600 local file), and reasoning effort.
@MainActor
final class SelectionAskAIService: ObservableObject {
    @Published private(set) var config: AskAIConfig
    @Published private(set) var answerText: String = ""
    @Published private(set) var reasoningText: String = ""
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var needsAPIKey: Bool = false

    private var activeTask: Task<Void, Never>?
    private var currentRequestID: UUID?
    private var configWindow: NSWindow?
    private var onConfigSavedCallback: (() -> Void)?

    private static var configFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("NotchIsland", isDirectory: true)
            .appendingPathComponent("ai_ask_config.json", isDirectory: false)
    }

    var activeProfile: OpenAIModelProfile {
        config.profiles.first(where: { $0.id == config.activeProfileID })
            ?? config.profiles.first
            ?? AskAIConfig.defaultConfig().profiles[0]
    }

    var hasActiveAPIKey: Bool {
        activeProfile.hasAPIKey
    }

    init() {
        self.config = Self.loadConfigFromDisk()
    }

    // MARK: - Profile Management

    func selectProfile(id: String) {
        guard config.profiles.contains(where: { $0.id == id }) else { return }
        config.activeProfileID = id
        saveConfigToDisk()
    }

    func updateActiveReasoningEffort(_ effort: AIReasoningEffort) {
        guard let idx = config.profiles.firstIndex(where: { $0.id == activeProfile.id }) else { return }
        config.profiles[idx].reasoningEffort = effort
        saveConfigToDisk()
    }

    func upsertProfile(_ profile: OpenAIModelProfile, makeActive: Bool = false) {
        var cleaned = profile
        cleaned.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.baseURL = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.apiKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.name.isEmpty { cleaned.name = cleaned.model.isEmpty ? "自定义模型" : cleaned.model }

        if let idx = config.profiles.firstIndex(where: { $0.id == cleaned.id }) {
            config.profiles[idx] = cleaned
        } else {
            config.profiles.append(cleaned)
        }
        if makeActive {
            config.activeProfileID = cleaned.id
        }
        saveConfigToDisk()
    }

    func deleteProfile(id: String) {
        guard config.profiles.count > 1 else { return }
        config.profiles.removeAll { $0.id == id }
        KeychainSecretStore.delete(account: Self.keychainAccount(for: id))
        if config.activeProfileID == id, let first = config.profiles.first {
            config.activeProfileID = first.id
        }
        saveConfigToDisk()
    }

    // MARK: - Ask AI (OpenAI Chat Completions Streaming)

    func reset() {
        cancel()
        answerText = ""
        reasoningText = ""
        errorMessage = nil
        needsAPIKey = false
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        currentRequestID = nil
        isStreaming = false
    }

    func ask(_ selectedText: String) {
        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        cancel()
        answerText = ""
        reasoningText = ""
        errorMessage = nil
        needsAPIKey = false

        let profile = activeProfile
        guard profile.hasAPIKey else {
            needsAPIKey = true
            errorMessage = "尚未填写「\(profile.name)」的 API 密钥，点击下方按钮即可配置。"
            return
        }
        guard let endpointURL = profile.normalizedCompletionsURL else {
            errorMessage = "接口地址无效（仅允许 https:// 或本机 localhost）：\(profile.baseURL)"
            return
        }
        guard !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "尚未填写模型名称（如 deepseek-chat / gpt-4o-mini）。"
            return
        }

        let reqID = UUID()
        currentRequestID = reqID
        isStreaming = true

        let clippedInput = trimmed.count > 4000 ? String(trimmed.prefix(4000)) + "…" : trimmed
        let apiKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effort = profile.reasoningEffort

        activeTask = Task { [weak self] in
            do {
                try await self?.streamCompletion(
                    requestID: reqID,
                    url: endpointURL,
                    apiKey: apiKey,
                    model: model,
                    effort: effort,
                    inputText: clippedInput,
                    allowEffortFallback: true
                )
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentRequestID == reqID else { return }
                    self.isStreaming = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func streamCompletion(
        requestID: UUID,
        url: URL,
        apiKey: String,
        model: String,
        effort: AIReasoningEffort,
        inputText: String,
        allowEffortFallback: Bool
    ) async throws {
        var body: [String: Any] = [
            "model": model,
            "stream": true,
            "messages": [
                [
                    "role": "system",
                    "content": "你是一个简洁高效的桌面划词助手。请用中文清晰、直接地解答、解释或分析用户选中的内容，避免冗长客套。"
                ],
                [
                    "role": "user",
                    "content": inputText
                ]
            ]
        ]
        if effort != .off {
            body["reasoning_effort"] = effort.rawValue
        }

        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "SelectionAskAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"])
        }

        if !(200...299).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count > 4096 { break }
            }
            let errBody = String(data: errData, encoding: .utf8) ?? ""

            // Gracefully retry without `reasoning_effort` if the provider rejects that parameter
            if allowEffortFallback, effort != .off, http.statusCode == 400,
               errBody.localizedCaseInsensitiveContains("reasoning_effort") {
                try await streamCompletion(
                    requestID: requestID,
                    url: url,
                    apiKey: apiKey,
                    model: model,
                    effort: .off,
                    inputText: inputText,
                    allowEffortFallback: false
                )
                return
            }

            let detail = Self.extractErrorMessage(from: errBody) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "SelectionAskAI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "请求失败：\(detail)"])
        }

        var rawFallbackBuffer = ""
        var receivedSSE = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard currentRequestID == requestID else { return }

            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedLine.isEmpty { continue }

            if trimmedLine.hasPrefix("data:") {
                receivedSSE = true
                let payload = trimmedLine.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = obj["choices"] as? [[String: Any]],
                      let first = choices.first else {
                    continue
                }
                if let delta = first["delta"] as? [String: Any] {
                    if let r = delta["reasoning_content"] as? String, !r.isEmpty {
                        reasoningText += r
                    }
                    if let c = delta["content"] as? String, !c.isEmpty {
                        answerText += c
                    }
                } else if let msg = first["message"] as? [String: Any] {
                    if let c = msg["content"] as? String, !c.isEmpty {
                        answerText += c
                    }
                }
            } else if !receivedSSE {
                rawFallbackBuffer += trimmedLine
            }
        }

        // Fallback for non-streaming JSON response from proxies that ignore stream=true
        if !receivedSSE && !rawFallbackBuffer.isEmpty,
           let data = rawFallbackBuffer.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = obj["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let content = msg["content"] as? String {
            answerText = content
        }

        if currentRequestID == requestID {
            isStreaming = false
            if answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && errorMessage == nil {
                errorMessage = "模型未返回内容，请检查模型名称或密钥配置。"
            }
        }
    }

    private static func extractErrorMessage(from body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : String(clean.prefix(120))
        }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(140))
        }
        if let msg = obj["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(140))
        }
        return nil
    }

    // MARK: - Config Window

    func presentConfigWindow(onSaved: (() -> Void)? = nil) {
        onConfigSavedCallback = onSaved

        if let existing = configWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "问 AI 模型配置（OpenAI 格式）"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()

        let rootView = SelectionAIConfigView(
            service: self,
            onDone: { [weak self] didSave in
                self?.configWindow?.orderOut(nil)
                if didSave {
                    self?.onConfigSavedCallback?()
                }
                self?.onConfigSavedCallback = nil
            }
        )
        window.contentView = NSHostingView(rootView: rootView)
        self.configWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Keychain & Disk Persistence (0600)

    private static func keychainAccount(for profileID: String) -> String {
        "ai-profile-\(profileID)"
    }

    private static func loadConfigFromDisk() -> AskAIConfig {
        guard let data = try? Data(contentsOf: configFileURL),
              var decoded = try? JSONDecoder().decode(AskAIConfig.self, from: data),
              !decoded.profiles.isEmpty else {
            return .defaultConfig()
        }
        if !decoded.profiles.contains(where: { $0.id == decoded.activeProfileID }) {
            decoded.activeProfileID = decoded.profiles[0].id
        }

        // Hydrate API keys from Keychain; auto-migrate any legacy plaintext keys out of JSON
        var needsScrubWrite = false
        for idx in decoded.profiles.indices {
            let pid = decoded.profiles[idx].id
            let account = keychainAccount(for: pid)
            let legacyKey = decoded.profiles[idx].apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !legacyKey.isEmpty {
                if KeychainSecretStore.save(legacyKey, account: account) {
                    needsScrubWrite = true
                }
                decoded.profiles[idx].apiKey = legacyKey
            } else if let keychainKey = KeychainSecretStore.read(account: account) {
                decoded.profiles[idx].apiKey = keychainKey
            }
        }

        if needsScrubWrite {
            Self.persistScrubbedConfig(decoded)
        }
        return decoded
    }

    private func saveConfigToDisk() {
        for profile in config.profiles {
            KeychainSecretStore.save(profile.apiKey, account: Self.keychainAccount(for: profile.id))
        }
        Self.persistScrubbedConfig(config)
    }

    private static func persistScrubbedConfig(_ cfg: AskAIConfig) {
        var scrubbed = cfg
        for idx in scrubbed.profiles.indices {
            scrubbed.profiles[idx].apiKey = ""
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(scrubbed) else { return }
        try? SecureFileWriter.writeAtomically(data, to: configFileURL, permissions: 0o600)
    }
}

// MARK: - Native SwiftUI OpenAI Model & Key Configuration Window
private struct SelectionAIConfigView: View {
    @ObservedObject var service: SelectionAskAIService
    let onDone: (Bool) -> Void

    @State private var selectedID: String = ""
    @State private var name: String = ""
    @State private var baseURL: String = ""
    @State private var apiKey: String = ""
    @State private var model: String = ""
    @State private var effort: AIReasoningEffort = .medium
    @State private var showKey: Bool = false
    @State private var savedBanner: String?

    var body: some View {
        HStack(spacing: 0) {
            // Left: Profile List
            VStack(spacing: 0) {
                HStack {
                    Text("模型配置")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button(action: addNewProfile) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(IslandTheme.blue)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(IslandTheme.blue.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                    .help("添加新的 OpenAI 格式模型")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().overlay(Color.white.opacity(0.08))

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(service.config.profiles) { profile in
                            let isSelected = profile.id == selectedID
                            let isActive = profile.id == service.config.activeProfileID
                            Button(action: { loadProfile(profile) }) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(profile.hasAPIKey ? IslandTheme.green : IslandTheme.amber)
                                        .frame(width: 6, height: 6)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            Text(profile.name)
                                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            if isActive {
                                                Text("当前")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(IslandTheme.blue)
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 0.5)
                                                    .background(Capsule().fill(IslandTheme.blue.opacity(0.18)))
                                            }
                                        }
                                        Text(profile.model)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.48))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? Color.white.opacity(0.13) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
            }
            .frame(width: 170)
            .background(Color.white.opacity(0.03))

            Divider().overlay(Color.white.opacity(0.08))

            // Right: Editor Form
            VStack(alignment: .leading, spacing: 12) {
                formField("配置名称") {
                    TextField("例如：DeepSeek / ProRiseHub", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                formField("接口地址（OpenAI Base URL）") {
                    TextField("https://api.deepseek.com/v1", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }

                formField("API 密钥（仅本机 0600 权限保存）") {
                    HStack(spacing: 6) {
                        if showKey {
                            TextField("sk-...", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        } else {
                            SecureField("sk-...", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        Button(action: { showKey.toggle() }) {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.65))
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                }

                formField("模型名称（Model ID）") {
                    TextField("deepseek-chat / deepseek-reasoner / gpt-4o-mini", text: $model)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }

                formField("模型思考强度（reasoning_effort）") {
                    Picker("", selection: $effort) {
                        ForEach(AIReasoningEffort.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if let banner = savedBanner {
                    Text(banner)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(IslandTheme.greenBright)
                }

                Spacer()

                HStack(spacing: 8) {
                    if service.config.profiles.count > 1 {
                        Button(role: .destructive, action: deleteCurrentProfile) {
                            Text("删除")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(IslandTheme.red)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button("取消") {
                        onDone(false)
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("保存并设为当前") {
                        saveCurrent(makeActive: true)
                        onDone(true)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 420)
        .background(Color(nsColor: NSColor(calibratedWhite: 0.10, alpha: 1.0)))
        .preferredColorScheme(.dark)
        .onAppear {
            loadProfile(service.activeProfile)
        }
    }

    private func formField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
            content()
        }
    }

    private func loadProfile(_ p: OpenAIModelProfile) {
        selectedID = p.id
        name = p.name
        baseURL = p.baseURL
        apiKey = p.apiKey
        model = p.model
        effort = p.reasoningEffort
        savedBanner = nil
    }

    private func addNewProfile() {
        let newProfile = OpenAIModelProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: "自定义模型",
            baseURL: "",
            apiKey: "",
            model: "gpt-4o-mini",
            reasoningEffort: .medium
        )
        service.upsertProfile(newProfile, makeActive: false)
        loadProfile(newProfile)
    }

    private func saveCurrent(makeActive: Bool) {
        let updated = OpenAIModelProfile(
            id: selectedID.isEmpty ? "custom-\(UUID().uuidString.prefix(8))" : selectedID,
            name: name,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            reasoningEffort: effort
        )
        service.upsertProfile(updated, makeActive: makeActive)
        savedBanner = "已保存并启用「\(updated.name)」"
    }

    private func deleteCurrentProfile() {
        service.deleteProfile(id: selectedID)
        loadProfile(service.activeProfile)
    }
}
