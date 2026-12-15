import AppKit
import SwiftUI

enum AIBrand: String, CaseIterable {
    case gemini = "logo-gemini.png"
    case claude = "logo-claude.png"
    case openai = "logo-openai.png"

    var displayName: String {
        switch self {
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        case .openai: return "ChatGPT"
        }
    }

    var accentColor: Color {
        switch self {
        case .gemini: return Color(red: 0.36, green: 0.72, blue: 1.0)
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .openai: return Color(red: 0.08, green: 0.76, blue: 0.58)
        }
    }

    static func resolve(modelName: String?, source: String? = nil) -> AIBrand {
        if let src = source?.lowercased(), src == "chatgpt" || src == "codex" || src == "openai" {
            return .openai
        }
        guard let raw = modelName?.lowercased(), !raw.isEmpty else {
            return .gemini
        }
        if raw.contains("claude") || raw.contains("opus") || raw.contains("sonnet") || raw.contains("haiku") || raw.contains("anthropic") {
            return .claude
        }
        if raw.contains("gpt") || raw.contains("openai") || raw.contains("codex") || raw.contains("chatgpt")
            || raw.contains("o1") || raw.contains("o3") || raw.contains("o4") || raw.contains("astra") {
            return .openai
        }
        return .gemini
    }
}

/// Zero-overhead cached loader for bundled official AI brand PNG logos (`Assets/logo-*.png`).
/// Pre-caches decoded `NSImage` instances in memory so 120Hz scrolling and redraws never hit disk.
@MainActor
enum BrandLogoLoader {
    private static var cache: [AIBrand: NSImage] = [:]
    private static var cachedAppLogo: NSImage?

    static func appLogo() -> NSImage? {
        if let cachedAppLogo {
            return cachedAppLogo
        }
        let fm = FileManager.default
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("AppIcon.icns"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Assets/AppIcon-1024.png"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Assets/AppIcon.icns")
        ]
        for url in candidates.compactMap({ $0 }) {
            if fm.fileExists(atPath: url.path), let img = NSImage(contentsOf: url) {
                cachedAppLogo = img
                return img
            }
        }
        if let appIcon = NSApp.applicationIconImage {
            cachedAppLogo = appIcon
            return appIcon
        }
        return nil
    }

    static func logo(for brand: AIBrand) -> NSImage? {
        if let cached = cache[brand] {
            return cached
        }
        let fm = FileManager.default
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(brand.rawValue),
            URL(fileURLWithPath: fm.currentDirectoryPath)
                .appendingPathComponent("Assets")
                .appendingPathComponent(brand.rawValue)
        ]
        for url in candidates.compactMap({ $0 }) {
            if fm.fileExists(atPath: url.path), let img = NSImage(contentsOf: url) {
                cache[brand] = img
                return img
            }
        }
        return nil
    }
}
