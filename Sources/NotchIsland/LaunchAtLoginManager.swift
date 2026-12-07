import Foundation

@MainActor
final class LaunchAtLoginManager: ObservableObject {
    @Published private(set) var isEnabled: Bool = false

    private let label = "com.dwh.NotchIsland"

    private var agentPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        isEnabled = FileManager.default.fileExists(atPath: agentPlistURL.path)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            enable()
        } else {
            disable()
        }
        refreshStatus()
    }

    func toggle() {
        setEnabled(!isEnabled)
    }

    private func enable() {
        let dir = agentPlistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let bundlePath = Bundle.main.bundlePath
        let programArgs: [String]
        if bundlePath.hasSuffix(".app") {
            programArgs = ["/usr/bin/open", "-a", bundlePath]
        } else if let execPath = Bundle.main.executablePath {
            programArgs = [execPath]
        } else {
            return
        }

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": programArgs,
            "RunAtLoad": true,
            "KeepAlive": false
        ]

        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: agentPlistURL, options: .atomic)
        }
    }

    private func disable() {
        try? FileManager.default.removeItem(at: agentPlistURL)
    }
}
