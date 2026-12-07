import AppKit
import Combine
import Foundation

/// Lightweight, isolated streaming translation service backed by the official local `agy` CLI (`--sandbox`).
/// Kept separate from `AntigravityChatService` so quick word/sentence translations never clutter chat history.
@MainActor
final class SelectionTranslationService: ObservableObject {
    @Published private(set) var translatedText: String = ""
    @Published private(set) var isTranslating: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var directionLabel: String = ""

    private var activeProcess: Process?
    private var currentRequestID: UUID?

    func translate(_ rawText: String) {
        cancel()

        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        guard let agyPath = AgyEnvironmentManager.locateAgyCli() else {
            errorMessage = "未检测到官方 agy CLI，请先在灵动岛 AGY 页面一键安装。"
            isTranslating = false
            return
        }

        let targetIsEnglish = Self.isPrimarilyChinese(text)
        directionLabel = targetIsEnglish ? "中 → 英" : "外 → 中"
        translatedText = ""
        errorMessage = nil
        isTranslating = true

        let prompt: String
        if targetIsEnglish {
            prompt = "请将以下中文内容精准、自然、地道地翻译成英文。只直接输出译文，不要加任何前缀、引号或额外解释：\n\n\(String(text.prefix(2500)))"
        } else {
            prompt = "请将以下内容精准、自然地翻译成简体中文。如果是单个单词或短语，请给出最常用中文释义。只直接输出译文，不要加任何前缀、引号或额外解释：\n\n\(String(text.prefix(2500)))"
        }

        let requestID = UUID()
        currentRequestID = requestID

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

    func cancel() {
        currentRequestID = nil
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
        errorMessage = nil
        directionLabel = ""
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
