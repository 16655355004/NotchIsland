import Foundation
import SwiftUI

// MARK: - Reset Radar API Models

struct ResetRadarAPIResponse: Decodable {
    let code: Int?
    let message: String?
    let data: ResetRadarPayload?
}

struct ResetRadarPayload: Decodable {
    let providers: [ResetRadarProvider]
    let updatedAt: String?
}

struct ResetRadarProvider: Decodable, Identifiable, Equatable {
    let provider: String
    let current: ResetRadarEvent?
    let recent: [ResetRadarEvent]?
    let twitter: [ResetRadarTweet]?
    let primaryDisplay: ResetRadarPrimaryDisplay?
    let updatedAt: String?

    var id: String { provider }

    var displayName: String {
        switch provider.lowercased() {
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "claude": return "Claude"
        case "zcode": return "ZCode"
        case "grok": return "Grok"
        default: return provider.capitalized
        }
    }

    var probability: Int {
        primaryDisplay?.probability ?? current?.probability ?? 0
    }

    var stateCode: String {
        (primaryDisplay?.state ?? current?.state ?? "unknown").lowercased()
    }

    var isActiveNow: Bool {
        primaryDisplay?.activeNow == true || stateCode == "active" || stateCode == "in_progress"
    }

    var stateLabel: String {
        if isActiveNow { return "重置进行中" }
        switch stateCode {
        case "imminent", "confirmed": return "即将重置"
        case "likely": return "高概率预测"
        case "completed": return "刚完成重置"
        case "watching", "monitoring": return "信号监测中"
        default: return "等待时间信号"
        }
    }

    var badgeText: String {
        primaryDisplay?.badgeText ?? current?.resetTypeLabel ?? "额度重置"
    }

    var titleText: String {
        primaryDisplay?.title ?? current?.title ?? "\(displayName) 额度重置"
    }

    var summaryText: String {
        primaryDisplay?.summary ?? current?.summary ?? "暂无最新预测说明"
    }

    var mechanismSummary: String? {
        primaryDisplay?.mechanismSummary ?? current?.mechanismSummary
    }

    var expectationCount: Int {
        current?.expectationCount ?? 0
    }

    var lastCompletedAt: String? {
        current?.lastCompletedAt ?? recent?.first?.lastCompletedAt
    }

    var sourceUrl: String? {
        current?.sourceUrl
    }

    var sourceLabel: String? {
        current?.sourceLabel
    }

    var tweets: [ResetRadarTweet] {
        twitter ?? []
    }

    var recentEvents: [ResetRadarEvent] {
        recent ?? []
    }

    var accentColor: Color {
        switch provider.lowercased() {
        case "codex": return Color(red: 0.24, green: 0.88, blue: 0.62)
        case "gemini": return IslandTheme.blue
        case "claude": return Color(red: 0.96, green: 0.58, blue: 0.34)
        case "zcode": return IslandTheme.purple
        case "grok": return Color(red: 0.86, green: 0.88, blue: 0.94)
        default: return IslandTheme.blue
        }
    }
}

struct ResetRadarPrimaryDisplay: Decodable, Equatable {
    let source: String?
    let kind: String?
    let eventId: String?
    let title: String?
    let summary: String?
    let badgeText: String?
    let mechanismSummary: String?
    let activeNow: Bool?
    let probability: Int?
    let state: String?
    let plans: [String]?
    let cardStatus: String?
}

struct ResetRadarEvent: Decodable, Identifiable, Equatable {
    let id: String
    let provider: String?
    let state: String?
    let probability: Int?
    let resetType: String?
    let title: String?
    let summary: String?
    let windowStart: String?
    let windowEnd: String?
    let lastCompletedAt: String?
    let plans: [String]?
    let sourceLabel: String?
    let sourceUrl: String?
    let mechanismSummary: String?
    let expectationCount: Int?
    let updatedAt: String?
    let completionKind: String?

    var resetTypeLabel: String {
        switch (resetType ?? "").lowercased() {
        case "global": return "全局重置"
        case "banked": return "Banked"
        case "global_and_banked": return "Global + Banked"
        case "reset_card", "card": return "重置卡"
        default: return resetType?.isEmpty == false ? resetType! : "额度重置"
        }
    }
}

struct ResetRadarTweetParent: Decodable, Equatable {
    let displayName: String?
    let account: String?
    let text: String?
}

struct ResetRadarTweet: Decodable, Identifiable, Equatable {
    let id: String
    let displayName: String?
    let avatarUrl: String?
    let account: String?
    let tier: String?
    let kind: String?
    let title: String?
    let text: String?
    let parent: ResetRadarTweetParent?
    let url: String?
    let publishedAt: String?
    let provider: String?
    let syncedAt: String?

    var authorName: String {
        if let name = displayName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return account ?? "X"
    }

    var handleText: String {
        guard let account, !account.isEmpty else { return "" }
        return account.hasPrefix("@") ? account : "@\(account)"
    }

    var bodyText: String {
        let raw = (text ?? title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "（无正文内容，点击查看原帖）" : raw
    }

    var tierLabel: String? {
        switch (tier ?? "").lowercased() {
        case "official": return "官方"
        case "team": return "团队"
        case "exec", "founder": return "核心"
        case "community": return "社区"
        default: return nil
        }
    }
}

// MARK: - Reset Radar Service

@MainActor
final class ResetRadarService: ObservableObject {
    static let endpointURL = URL(string: "https://www.aipromonow.com/api/reset-radar/reset-monitor")!

    static let allowedProviderOrder: [String] = ["gemini", "codex", "claude"]

    @Published private(set) var providers: [ResetRadarProvider] = []
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?
    @Published var selectedProviderID: String = "gemini"

    private var autoRefreshTimer: Timer?
    private var fetchTask: Task<Void, Never>?
    private var lastFetchAttempt: Date?
    private let staleInterval: TimeInterval = 90
    private let autoRefreshInterval: TimeInterval = 180

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    var selectedProvider: ResetRadarProvider? {
        providers.first(where: { $0.id == selectedProviderID }) ?? providers.first
    }

    /// True if any tracked service has an active reset or high reset probability (>= 50%).
    var hasHotSignal: Bool {
        providers.contains(where: { $0.isActiveNow || $0.probability >= 50 })
    }

    func setActive(_ active: Bool) {
        autoRefreshTimer?.invalidate()
        autoRefreshTimer = nil

        if active {
            refreshIfStale()
            let timer = Timer.scheduledTimer(withTimeInterval: autoRefreshInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh(force: true)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            autoRefreshTimer = timer
        }
    }

    func stop() {
        autoRefreshTimer?.invalidate()
        autoRefreshTimer = nil
        fetchTask?.cancel()
        fetchTask = nil
    }

    func refreshIfStale() {
        if providers.isEmpty {
            refresh(force: true)
            return
        }
        if let last = lastFetchAttempt, Date().timeIntervalSince(last) < staleInterval {
            return
        }
        refresh(force: false)
    }

    func refresh(force: Bool = true) {
        if isLoading && !force { return }
        fetchTask?.cancel()
        isLoading = true
        if force {
            errorMessage = nil
        }
        lastFetchAttempt = Date()

        fetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                var req = URLRequest(url: Self.endpointURL)
                req.httpMethod = "GET"
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("NotchIsland/1.0", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await self.session.data(for: req)
                guard !Task.isCancelled else { return }

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }

                let decoded = try JSONDecoder().decode(ResetRadarAPIResponse.self, from: data)
                guard let payload = decoded.data else {
                    throw URLError(.cannotDecodeContentData)
                }

                let filteredProviders = payload.providers
                    .filter { Self.allowedProviderOrder.contains($0.provider.lowercased()) }
                    .sorted { lhs, rhs in
                        let li = Self.allowedProviderOrder.firstIndex(of: lhs.provider.lowercased()) ?? Int.max
                        let ri = Self.allowedProviderOrder.firstIndex(of: rhs.provider.lowercased()) ?? Int.max
                        return li < ri
                    }

                self.providers = filteredProviders
                self.updatedAt = Self.parseISO8601(payload.updatedAt) ?? Date()
                self.errorMessage = nil
                if !filteredProviders.contains(where: { $0.id == self.selectedProviderID }),
                   let first = filteredProviders.first {
                    self.selectedProviderID = first.id
                }
                self.isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                if self.providers.isEmpty {
                    self.errorMessage = "拉取重置雷达失败，请检查网络后重试"
                } else {
                    self.errorMessage = "刷新失败，当前显示缓存数据"
                }
            }
        }
    }

    // MARK: - Date Formatting Helpers

    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        f.timeZone = .current
        return f
    }()

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = .current
        return f
    }()

    static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return isoWithFractional.date(from: raw) ?? isoBasic.date(from: raw)
    }

    static func formatShortDateTime(_ raw: String?) -> String? {
        guard let date = parseISO8601(raw) else { return nil }
        return shortDateTimeFormatter.string(from: date)
    }

    static func formatClock(_ date: Date?) -> String {
        guard let date else { return "--:--" }
        return clockFormatter.string(from: date)
    }

    static func formatRelative(_ raw: String?) -> String {
        guard let date = parseISO8601(raw) else { return "" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60)分钟前" }
        if seconds < 86_400 { return "\(seconds / 3600)小时前" }
        let days = seconds / 86_400
        if days < 7 { return "\(days)天前" }
        return shortDateTimeFormatter.string(from: date)
    }
}
