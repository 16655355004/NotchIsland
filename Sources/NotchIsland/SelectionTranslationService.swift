import AppKit
import Combine
import CryptoKit
import Foundation

enum TranslationProvider: String, Codable, CaseIterable {
    case youdao
    case agyCli

    var displayName: String {
        switch self {
        case .youdao: return "有道智云"
        case .agyCli: return "官方 agy CLI"
        }
    }
}

struct TranslationConfig: Codable, Equatable {
    var provider: TranslationProvider = .youdao
    var youdaoAppKey: String = ""
    var youdaoAppSecret: String = ""
}

/// Fast translation service supporting Youdao Cloud Translation API v3 (default) with optional `agy` CLI fallback.
/// Credentials are persisted locally in `~/Library/Application Support/NotchIsland/translation_config.json` (0600).
@MainActor
final class SelectionTranslationService: ObservableObject {
    @Published private(set) var translatedText: String = ""
    @Published private(set) var phoneticText: String = ""
    @Published private(set) var dictExplains: [String] = []
    @Published private(set) var isTranslating: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var needsYoudaoCredentials: Bool = false
    @Published private(set) var directionLabel: String = ""
    @Published private(set) var config: TranslationConfig

    private var activeTask: Task<Void, Never>?
    private var activeProcess: Process?
    private var currentRequestID: UUID?
    private var lastRequestedText: String?

    private static var configFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("NotchIsland", isDirectory: true)
            .appendingPathComponent("translation_config.json", isDirectory: false)
    }

    var provider: TranslationProvider {
        config.provider
    }

    var hasYoudaoCredentials: Bool {
        !config.youdaoAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !config.youdaoAppSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var providerBadgeLabel: String {
        config.provider.displayName
    }

    init() {
        self.config = Self.loadConfigFromDisk()
    }

    // MARK: - Config Persistence

    func setProvider(_ newProvider: TranslationProvider) {
        config.provider = newProvider
        saveConfigToDisk()
    }

    func updateYoudaoCredentials(appKey: String, appSecret: String) {
        config.youdaoAppKey = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        config.youdaoAppSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        config.provider = .youdao
        saveConfigToDisk()
    }

    /// Presents a native modal dialog so the user can enter/edit their Youdao App ID & Secret (persisted locally).
    /// Returns `true` if the user saved changes.
    @discardableResult
    func presentYoudaoConfigDialog() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "配置有道智云翻译 API"
        alert.informativeText = """
        请输入有道智云「文本翻译」应用 ID 和应用密钥。
        应用密钥将安全保存在 macOS 系统钥匙串（Keychain）中，不会以明文写入本地配置文件或上传到其他服务器。
        """

        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 8
        container.frame = NSRect(x: 0, y: 0, width: 340, height: 98)

        let idLabel = NSTextField(labelWithString: "应用 ID（appKey）：")
        idLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let idField = PasteableTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        idField.placeholderString = "请输入有道智云应用 ID"
        idField.stringValue = config.youdaoAppKey
        idField.translatesAutoresizingMaskIntoConstraints = false
        idField.widthAnchor.constraint(equalToConstant: 340).isActive = true

        let secretLabel = NSTextField(labelWithString: "应用密钥（appSecret）：")
        secretLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let secretField = PasteableSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        secretField.placeholderString = "粘贴有道智云应用密钥（支持 ⌘V）"
        secretField.stringValue = config.youdaoAppSecret
        secretField.translatesAutoresizingMaskIntoConstraints = false
        secretField.widthAnchor.constraint(equalToConstant: 340).isActive = true

        container.addArrangedSubview(idLabel)
        container.addArrangedSubview(idField)
        container.addArrangedSubview(secretLabel)
        container.addArrangedSubview(secretField)
        container.layoutSubtreeIfNeeded()

        alert.accessoryView = container
        alert.addButton(withTitle: "保存并启用")
        alert.addButton(withTitle: "取消")

        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = config.youdaoAppKey.isEmpty ? idField : secretField
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return false }

        updateYoudaoCredentials(appKey: idField.stringValue, appSecret: secretField.stringValue)
        if hasYoudaoCredentials {
            needsYoudaoCredentials = false
            errorMessage = nil
        }
        return true
    }

    func retryLastTranslationIfPossible() {
        guard let last = lastRequestedText, !last.isEmpty else { return }
        translate(last)
    }

    private static let youdaoSecretAccount = "youdao-app-secret"

    private static func loadConfigFromDisk() -> TranslationConfig {
        let url = configFileURL
        var cfg: TranslationConfig
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(TranslationConfig.self, from: data) {
            cfg = decoded
        } else {
            cfg = TranslationConfig()
        }

        let legacySecret = cfg.youdaoAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacySecret.isEmpty {
            if KeychainSecretStore.save(legacySecret, account: youdaoSecretAccount) {
                Self.persistScrubbedConfig(cfg)
            }
            cfg.youdaoAppSecret = legacySecret
        } else if let keychainSecret = KeychainSecretStore.read(account: youdaoSecretAccount) {
            cfg.youdaoAppSecret = keychainSecret
        }
        return cfg
    }

    private func saveConfigToDisk() {
        KeychainSecretStore.save(config.youdaoAppSecret, account: Self.youdaoSecretAccount)
        Self.persistScrubbedConfig(config)
    }

    private static func persistScrubbedConfig(_ cfg: TranslationConfig) {
        var scrubbed = cfg
        scrubbed.youdaoAppSecret = ""
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(scrubbed) else { return }
        try? SecureFileWriter.writeAtomically(data, to: configFileURL, permissions: 0o600)
    }

    // MARK: - Translation Dispatch

    func translate(_ rawText: String) {
        cancel()

        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastRequestedText = text

        let targetIsEnglish = Self.isPrimarilyChinese(text)
        directionLabel = targetIsEnglish ? "中 → 英" : "外 → 中"
        translatedText = ""
        phoneticText = ""
        dictExplains = []
        errorMessage = nil
        needsYoudaoCredentials = false

        switch config.provider {
        case .youdao:
            translateWithYoudao(text, targetIsEnglish: targetIsEnglish)
        case .agyCli:
            translateWithAgyCli(text, targetIsEnglish: targetIsEnglish)
        }
    }

    func cancel() {
        currentRequestID = nil
        activeTask?.cancel()
        activeTask = nil
        if let proc = activeProcess {
            if proc.isRunning {
                proc.terminate()
            }
            activeProcess = nil
        }
        isTranslating = false
    }

    func reset() {
        cancel()
        translatedText = ""
        phoneticText = ""
        dictExplains = []
        errorMessage = nil
        needsYoudaoCredentials = false
        directionLabel = ""
        lastRequestedText = nil
    }

    // MARK: - Youdao Cloud Translation API v3

    private func translateWithYoudao(_ text: String, targetIsEnglish: Bool) {
        let appKey = config.youdaoAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let appSecret = config.youdaoAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !appKey.isEmpty, !appSecret.isEmpty else {
            isTranslating = false
            needsYoudaoCredentials = true
            errorMessage = appKey.isEmpty
                ? "尚未配置有道智云应用 ID 与密钥，请点击下方按钮填写。"
                : "已填入应用 ID（\(appKey)），还需填写有道应用密钥即可使用。"
            return
        }

        let clipped = String(text.prefix(4000))
        let salt = UUID().uuidString
        let curtime = String(Int(Date().timeIntervalSince1970))
        let input = Self.youdaoTruncate(clipped)
        let signRaw = "\(appKey)\(input)\(salt)\(curtime)\(appSecret)"
        let sign = Self.sha256Hex(signRaw)

        let params: [(String, String)] = [
            ("q", clipped),
            ("from", "auto"),
            ("to", targetIsEnglish ? "en" : "zh-CHS"),
            ("appKey", appKey),
            ("salt", salt),
            ("sign", sign),
            ("signType", "v3"),
            ("curtime", curtime)
        ]

        let bodyString = params
            .map { "\(Self.formURLEncode($0.0))=\(Self.formURLEncode($0.1))" }
            .joined(separator: "&")

        guard let url = URL(string: "https://openapi.youdao.com/api"),
              let bodyData = bodyString.data(using: .utf8) else {
            errorMessage = "无法构造有道翻译请求"
            isTranslating = false
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let requestID = UUID()
        currentRequestID = requestID
        isTranslating = true

        activeTask = Task { [weak self] in
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.currentRequestID == requestID else { return }
                    self.activeTask = nil
                    self.isTranslating = false
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        self.errorMessage = "有道接口 HTTP 错误（\(http.statusCode)）"
                        return
                    }
                    self.parseYoudaoResponse(data)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.currentRequestID == requestID else { return }
                    self.activeTask = nil
                    self.isTranslating = false
                    self.errorMessage = "网络请求失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func parseYoudaoResponse(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            errorMessage = "有道返回数据解析失败"
            return
        }

        let errorCode = (json["errorCode"] as? String) ?? "\(json["errorCode"] ?? "")"
        guard errorCode == "0" else {
            if errorCode == "108" || errorCode == "202" {
                needsYoudaoCredentials = true
            }
            errorMessage = Self.friendlyYoudaoError(code: errorCode)
            return
        }

        if let translations = json["translation"] as? [String], !translations.isEmpty {
            translatedText = translations
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }

        if let basic = json["basic"] as? [String: Any] {
            var phonetics: [String] = []
            if let us = basic["us-phonetic"] as? String, !us.isEmpty {
                phonetics.append("美 /\(us)/")
            }
            if let uk = basic["uk-phonetic"] as? String, !uk.isEmpty {
                phonetics.append("英 /\(uk)/")
            }
            if phonetics.isEmpty, let general = basic["phonetic"] as? String, !general.isEmpty {
                phonetics.append("/\(general)/")
            }
            phoneticText = phonetics.joined(separator: "  ")

            if let explains = basic["explains"] as? [String] {
                dictExplains = explains
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        }

        if translatedText.isEmpty && !dictExplains.isEmpty {
            translatedText = dictExplains.first ?? ""
        }
        if translatedText.isEmpty {
            errorMessage = "有道未返回译文内容"
        }
    }

    private static func youdaoTruncate(_ q: String) -> String {
        let scalars = Array(q.unicodeScalars)
        let len = scalars.count
        if len <= 20 {
            return q
        }
        let head = String(String.UnicodeScalarView(scalars.prefix(10)))
        let tail = String(String.UnicodeScalarView(scalars.suffix(10)))
        return "\(head)\(len)\(tail)"
    }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func formURLEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static func friendlyYoudaoError(code: String) -> String {
        switch code {
        case "108":
            return "有道应用 ID 无效（错误码 108），请核对后重新填写。"
        case "110":
            return "该应用尚未绑定「文本翻译」服务（错误码 110），请前往有道智云控制台绑定。"
        case "202":
            return "有道签名校验失败（错误码 202），请检查应用 ID 与密钥是否填写正确。"
        case "401":
            return "有道智云账户余额不足或欠费（错误码 401）。"
        case "411":
            return "访问频率受限（错误码 411），请稍后再试。"
        default:
            return "有道翻译返回错误（错误码 \(code)）。"
        }
    }

    // MARK: - Optional Fallback: Official agy CLI

    private func translateWithAgyCli(_ text: String, targetIsEnglish: Bool) {
        guard let agyPath = AgyEnvironmentManager.locateAgyCli() else {
            errorMessage = "未检测到官方 agy CLI，请先在灵动岛 AGY 页面一键安装，或切换为有道智云翻译。"
            isTranslating = false
            return
        }

        let prompt: String
        if targetIsEnglish {
            prompt = "请将以下中文内容精准、自然、地道地翻译成英文。只直接输出译文，不要加任何前缀、引号或额外解释：\n\n\(String(text.prefix(2500)))"
        } else {
            prompt = "请将以下内容精准、自然地翻译成简体中文。如果是单个单词或短语，请给出最常用中文释义。只直接输出译文，不要加任何前缀、引号或额外解释：\n\n\(String(text.prefix(2500)))"
        }

        let requestID = UUID()
        currentRequestID = requestID
        isTranslating = true

        let process = Process()
        process.executableURL = URL(fileURLWithPath: agyPath)
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.arguments = ["--output-format", "stream-json", "--sandbox", "-p", prompt]

        var env = ProcessInfo.processInfo.environment
        let extraPaths = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + (env["PATH"].map { ":\($0)" } ?? "")
        env.removeValue(forKey: "ANTIGRAVITY_LS_ADDRESS")
        env.removeValue(forKey: "ANTIGRAVITY_CSRF_TOKEN")
        env.removeValue(forKey: "ANTIGRAVITY_CONVERSATION_ID")
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        activeProcess = process

        let lineBuffer = TranslationLineBuffer()
        let errBuffer = TranslationDataBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let lines = lineBuffer.append(chunk)
            guard !lines.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, self.currentRequestID == requestID else { return }
                for line in lines {
                    self.handleStreamLine(line)
                }
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            errBuffer.append(chunk)
        }

        process.terminationHandler = { [weak self] proc in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            let trailing = lineBuffer.flushRemainder()
            let stderrText = errBuffer.string()

            Task { @MainActor [weak self] in
                guard let self, self.currentRequestID == requestID else { return }
                for line in trailing {
                    self.handleStreamLine(line)
                }
                self.activeProcess = nil
                self.isTranslating = false
                if proc.terminationStatus != 0 && self.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let msg = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.errorMessage = msg.isEmpty ? "翻译请求失败（exit \(proc.terminationStatus)）" : String(msg.prefix(160))
                }
            }
        }

        do {
            try process.run()
        } catch {
            activeProcess = nil
            isTranslating = false
            errorMessage = "启动翻译失败：\(error.localizedDescription)"
        }
    }

    private func handleStreamLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else {
            return
        }

        switch event {
        case "step_update":
            if let step = json["step_update"] as? [String: Any],
               let delta = step["text_delta"] as? String, !delta.isEmpty {
                translatedText += delta
            }
        case "result":
            if let res = json["result"] as? [String: Any] {
                let status = (res["status"] as? String) ?? "SUCCESS"
                let finalResponse = (res["response"] as? String) ?? ""
                let errMsg = (res["error"] as? String) ?? ""

                if status == "ERROR" || !errMsg.isEmpty {
                    errorMessage = errMsg.isEmpty ? "翻译服务返回错误" : errMsg
                } else if translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !finalResponse.isEmpty {
                    translatedText = finalResponse.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    translatedText = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            isTranslating = false
        default:
            break
        }
    }

    private static func isPrimarilyChinese(_ text: String) -> Bool {
        var cjkCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjkCount += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latinCount += 1
            }
        }
        return cjkCount > 0 && cjkCount >= latinCount
    }
}

// MARK: - Accessory-App Friendly Text Fields (Ensure ⌘A/⌘C/⌘V/⌘X/⌘Z work inside NSAlert)

private final class PasteableTextField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleStandardEditShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class PasteableSecureTextField: NSSecureTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleStandardEditShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

private extension NSControl {
    func handleStandardEditShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        switch chars {
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "z": return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
        default: return false
        }
    }
}

private final class TranslationLineBuffer: @unchecked Sendable {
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

private final class TranslationDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        if data.count < 16_384 {
            data.append(chunk)
        }
    }

    func string() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
