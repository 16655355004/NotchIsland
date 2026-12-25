import Foundation
import Security

/// Zero-dependency macOS Keychain wrapper for storing API keys and secrets securely.
enum KeychainSecretStore {
    private static let serviceName = "com.dwh.NotchIsland.secrets"

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ secret: String, account: String) -> Bool {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return delete(account: account)
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Writes files atomically with explicit POSIX permissions from creation time,
/// eliminating TOCTOU permission-exposure windows.
enum SecureFileWriter {
    static func writeAtomically(_ data: Data, to destinationURL: URL, permissions: Int = 0o600) throws {
        let fm = FileManager.default
        let dir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let tmpURL = dir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
        let created = fm.createFile(
            atPath: tmpURL.path,
            contents: data,
            attributes: [.posixPermissions: permissions]
        )
        guard created else {
            throw NSError(
                domain: "SecureFileWriter",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "无法安全创建临时文件 \(tmpURL.lastPathComponent)"]
            )
        }
        do {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tmpURL)
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: destinationURL.path)
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }
    }
}

/// Shared URL validation and shell/AppleScript escaping helpers.
enum ShellSecurity {
    /// Strict POSIX single-quote escaping: `'foo'` -> `'foo'`, `a'b` -> `'a'\''b'`.
    static func posixSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escapes a string for safe inclusion inside AppleScript double quotes (`"..."`).
    static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }

    /// Allows only HTTPS URLs hosted on trusted GitHub release domains for this repository.
    static func isTrustedGitHubReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        let path = url.path
        guard !path.contains("..") else { return false }

        if host == "github.com" {
            let lowerPath = path.lowercased()
            let owner = AppUpdaterService.repoOwner.lowercased()
            let repo = AppUpdaterService.repoName.lowercased()
            return lowerPath == "/\(owner)/\(repo)/releases"
                || lowerPath.hasPrefix("/\(owner)/\(repo)/releases/")
        }

        let exactAssetHosts: Set<String> = [
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com"
        ]
        return exactAssetHosts.contains(host)
    }

    /// Allows HTTPS endpoints globally, and HTTP only for loopback (`localhost`, `127.0.0.1`, `::1`).
    static func isAllowedAIEndpointURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" {
            return host == "localhost" || host == "127.0.0.1" || host == "::1"
        }
        return false
    }
}

/// Shared sanitized environment builder for invoking the local `agy` CLI cleanly.
enum AgyProcessEnvironment {
    static func sanitizedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + (env["PATH"].map { ":\($0)" } ?? "")
        env.removeValue(forKey: "ANTIGRAVITY_LS_ADDRESS")
        env.removeValue(forKey: "ANTIGRAVITY_CSRF_TOKEN")
        env.removeValue(forKey: "ANTIGRAVITY_CONVERSATION_ID")
        return env
    }
}

/// Shared thread-safe line accumulator for streaming `Process` pipe output.
final class SharedProcessLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndExtractLines(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[..<newlineIndex]
            buffer.removeSubrange(...newlineIndex)
            if let str = String(data: lineData, encoding: .utf8) {
                lines.append(str)
            }
        }
        return lines
    }

    func flushRemainingLine() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return nil }
        let str = String(data: buffer, encoding: .utf8)
        buffer.removeAll()
        return str
    }
}

/// Shared thread-safe bounded byte accumulator for stderr/stdout capture.
final class SharedProcessDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let maxBytes: Int

    init(maxBytes: Int = 65_536) {
        self.maxBytes = maxBytes
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        if data.count < maxBytes {
            data.append(chunk.prefix(maxBytes - data.count))
        }
    }

    func snapshotString() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
