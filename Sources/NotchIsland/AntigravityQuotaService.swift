import Combine
import Darwin
import Foundation

struct AgyQuotaBucket: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let window: String // "5h" or "weekly"
    let remainingFraction: Double
    let resetDate: Date?
    let descriptionText: String

    var remainingPercent: Int {
        Int((min(max(remainingFraction, 0), 1) * 100.0).rounded())
    }

    var usedPercent: Int {
        max(0, 100 - remainingPercent)
    }

    var isFiveHourWindow: Bool {
        window.lowercased() == "5h"
    }

    var isWeeklyWindow: Bool {
        window.lowercased() == "weekly"
    }

    var windowTitle: String {
        switch window.lowercased() {
        case "5h": return "5 小时窗口"
        case "weekly": return "每周总额度"
        default: return name.isEmpty ? window : name
        }
    }

    var shortWindowLabel: String {
        switch window.lowercased() {
        case "5h": return "5h"
        case "weekly": return "周"
        default: return window
        }
    }

    var alertWindowName: String {
        switch window.lowercased() {
        case "5h": return "5 小时额度"
        case "weekly": return "每周额度"
        default: return windowTitle
        }
    }

    var iconName: String {
        switch window.lowercased() {
        case "5h": return "clock.fill"
        case "weekly": return "calendar"
        default: return "gauge.medium"
        }
    }

    var hasValidResetDate: Bool {
        guard let resetDate else { return false }
        return resetDate.timeIntervalSince1970 > 86_400
    }

    /// Quantized to 10-minute blocks so minor server timestamp jitter never triggers duplicate alerts.
    var resetCycleKey: String {
        guard let resetDate, hasValidResetDate else { return "none" }
        let block = Int((resetDate.timeIntervalSince1970 / 600.0).rounded())
        return "\(block)"
    }

    var resetCountdownText: String {
        resetCountdownText(relativeTo: Date())
    }

    func resetCountdownText(relativeTo now: Date) -> String {
        guard let resetDate, hasValidResetDate else {
            return remainingPercent >= 100 ? "当前满额 · 未开始重置倒计时" : "暂无重置时间"
        }
        let delta = Int(resetDate.timeIntervalSince(now))
        if delta <= 0 {
            return "即将刷新"
        }
        let days = delta / 86_400
        let hours = (delta % 86_400) / 3_600
        let mins = (delta % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)天\(hours)小时后" : "\(days)天后"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)小时\(mins)分后" : "\(hours)小时后"
        }
        return "\(max(1, mins))分钟后"
    }

    func exactResetClockText(relativeTo now: Date) -> String? {
        guard let resetDate, hasValidResetDate else { return nil }
        let cal = Calendar.current
        let timeStr = QuotaDateFormatterCache.shared.formatHourMinute(resetDate)
        if cal.isDate(resetDate, inSameDayAs: now) {
            return "今天 \(timeStr)"
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           cal.isDate(resetDate, inSameDayAs: tomorrow) {
            return "明天 \(timeStr)"
        }
        return QuotaDateFormatterCache.shared.formatMonthDayTime(resetDate)
    }
}

struct AgyQuotaGroup: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let descriptionText: String
    let buckets: [AgyQuotaBucket]

    var shortTitle: String {
        let lower = name.lowercased()
        if lower.contains("gemini") { return "Gemini 系列" }
        if lower.contains("claude") || lower.contains("gpt") { return "Claude & GPT" }
        return name
    }

    var alertBrandTitle: String {
        let lower = name.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") || lower.contains("gpt") { return "Claude/GPT" }
        return name
    }

    var isGeminiGroup: Bool {
        name.localizedCaseInsensitiveContains("gemini")
    }

    var fiveHourBucket: AgyQuotaBucket? {
        buckets.first { $0.window.lowercased() == "5h" }
    }

    var weeklyBucket: AgyQuotaBucket? {
        buckets.first { $0.window.lowercased() == "weekly" }
    }

    var orderedBuckets: [AgyQuotaBucket] {
        var list: [AgyQuotaBucket] = []
        if let fh = fiveHourBucket { list.append(fh) }
        if let wk = weeklyBucket { list.append(wk) }
        for b in buckets where !list.contains(where: { $0.id == b.id }) {
            list.append(b)
        }
        return list
    }

    var lowestRemainingPercent: Int {
        buckets.map(\.remainingPercent).min() ?? 100
    }

    var statusLabel: String {
        let pct = lowestRemainingPercent
        if pct >= 100 { return "满额" }
        if pct >= 50 { return "充裕" }
        if pct >= 20 { return "注意" }
        return "偏低"
    }

    var modelNames: [String] {
        guard !descriptionText.isEmpty else { return [] }
        let cleaned: String
        if let colonRange = descriptionText.range(of: ":") {
            cleaned = String(descriptionText[colonRange.upperBound...])
        } else {
            cleaned = descriptionText
        }
        return cleaned
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private struct CachedQuotaSnapshot: Codable {
    let description: String
    let groups: [AgyQuotaGroup]
    let updatedAt: Date
    let accountEmail: String?
}

private struct QuotaBucketTracker: Codable {
    var cycleKey: String
    var lastResetTimestamp: TimeInterval?
    var lastPercent: Int
    var lowestPercentInCycle: Int
    var alertedThresholds: [Int]
    var alertedResetSoon: Bool
    var alertedRestoredForCycle: String?
}

/// Strictly compliant read-only quota monitor using the official `agy usage --json` CLI subcommand.
/// - Zero token consumption (`total_tokens: 0`).
/// - Never reads credentials, tokens, or undocumented local ports.
/// - Persists last known snapshot locally for instant rendering.
/// - Evaluates per-cycle threshold alerts (50% / 20% / 10% / 0%), upcoming reset reminders
///   (5h <= 1h, weekly <= 6h when remaining <= 50%), and post-reset full recovery alerts.
@MainActor
final class AntigravityQuotaService: ObservableObject {
    /// Descending milestone thresholds monitored for both 5h and weekly windows
    static let milestoneThresholds: [Int] = [50, 20, 10, 0]
    static let fiveHourResetLeadSeconds: TimeInterval = 3600       // 1 hour before 5h reset
    static let weeklyResetLeadSeconds: TimeInterval = 6 * 3600     // 6 hours before weekly reset
    static let resetReminderMaxRemainingPercent: Int = 50          // only notify reset when <= 50% left

    @Published private(set) var groups: [AgyQuotaGroup] = []
    @Published private(set) var summaryDescription: String = ""
    @Published private(set) var accountEmail: String?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isPreparingSwitch: Bool = false
    @Published private(set) var switchNotice: String?
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var errorMessage: String?
    @Published var pendingOpenQuotaTab: Bool = false
    @Published var autoRefreshEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoRefreshEnabled, forKey: autoRefreshEnabledKey)
            if autoRefreshEnabled {
                startMonitoring()
            } else {
                stopBackgroundMonitoring()
            }
        }
    }
    @Published var alertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(alertsEnabled, forKey: alertsEnabledKey)
            if alertsEnabled && autoRefreshEnabled {
                scheduleNextPrecisionResetCheck()
            } else if !alertsEnabled {
                precisionResetWorkItem?.cancel()
                precisionResetWorkItem = nil
            }
        }
    }

    var onQuotaAlert: ((AgyAlertEvent) -> Void)?
    var onBeforeAccountSwitch: (() -> Void)?

    private let cacheKey = "com.dwh.NotchIsland.cachedAgyQuotaSnapshot"
    private let trackerKey = "com.dwh.NotchIsland.quotaAlertTrackers"
    private let autoRefreshEnabledKey = "com.dwh.NotchIsland.quotaAutoRefreshEnabled"
    private let alertsEnabledKey = "com.dwh.NotchIsland.quotaAlertsEnabled"

    private let cacheTTL: TimeInterval = 180 // 3 minutes cache for UI opens
    private let backgroundPollInterval: TimeInterval = 10 * 60 // 10-minute lightweight patrol
    private let postTaskCooldown: TimeInterval = 45
    private let minManualInterval: TimeInterval = 2.0

    private var isDirty: Bool = true
    private var lastFetchAttemptAt: Date = .distantPast
    private var accountSwitchCooldownUntil: Date = .distantPast
    private var bucketTrackers: [String: QuotaBucketTracker] = [:]

    private var initialRefreshWorkItem: DispatchWorkItem?
    private var postTaskRefreshWorkItem: DispatchWorkItem?
    private var precisionResetWorkItem: DispatchWorkItem?
    private var switchNoticeClearWorkItem: DispatchWorkItem?
    private var staggeredAlertWorkItems: [DispatchWorkItem] = []
    private var backgroundPollTimer: Timer?

    private var isInAccountSwitchCooldown: Bool {
        Date() < accountSwitchCooldownUntil
    }

    init() {
        if UserDefaults.standard.object(forKey: autoRefreshEnabledKey) == nil {
            self.autoRefreshEnabled = true
        } else {
            self.autoRefreshEnabled = UserDefaults.standard.bool(forKey: autoRefreshEnabledKey)
        }
        if UserDefaults.standard.object(forKey: alertsEnabledKey) == nil {
            self.alertsEnabled = true
        } else {
            self.alertsEnabled = UserDefaults.standard.bool(forKey: alertsEnabledKey)
        }
        loadCachedSnapshot()
        loadTrackers()
    }

    var agyBinaryPath: String? {
        AgyEnvironmentManager.locateAgyCli()
    }

    var isCliAvailable: Bool {
        agyBinaryPath != nil
    }

    /// Primary headline remaining percentage (lowest Gemini bucket so low weekly or 5h limit is never hidden)
    var headlineRemainingPercent: Int? {
        if let gemini = groups.first(where: { $0.isGeminiGroup }) {
            return gemini.lowestRemainingPercent
        }
        return groups.flatMap(\.buckets).map(\.remainingPercent).min()
    }

    var relativeUpdatedText: String {
        relativeUpdatedText(relativeTo: Date())
    }

    func relativeUpdatedText(relativeTo now: Date) -> String {
        guard let lastUpdatedAt else { return "未查询" }
        let elapsed = max(0, Int(now.timeIntervalSince(lastUpdatedAt)))
        if elapsed < 10 { return "刚刚更新" }
        if elapsed < 60 { return "\(elapsed)秒前更新" }
        if elapsed < 3600 { return "\(elapsed / 60)分钟前更新" }
        return "\(elapsed / 3600)小时前更新"
    }

    func startMonitoring() {
        guard autoRefreshEnabled else { return }
        stopBackgroundMonitoring()

        // Gentle initial sync shortly after app launch
        let initWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.autoRefreshEnabled, !self.isInAccountSwitchCooldown, self.isCliAvailable else { return }
                self.refresh(force: false)
            }
        }
        initialRefreshWorkItem = initWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: initWork)

        // Low-frequency 10-minute patrol so thresholds & reset reminders fire even if island stays collapsed
        let timer = Timer.scheduledTimer(withTimeInterval: backgroundPollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.autoRefreshEnabled, !self.isInAccountSwitchCooldown, self.isCliAvailable else { return }
                self.refresh(force: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        backgroundPollTimer = timer

        scheduleNextPrecisionResetCheck()
    }

    func markStale() {
        isDirty = true
    }

    /// Called right after an Antigravity turn finishes so threshold crossings are caught within seconds.
    func schedulePostTaskRefresh() {
        isDirty = true
        guard autoRefreshEnabled, !isInAccountSwitchCooldown, isCliAvailable else { return }

        postTaskRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.autoRefreshEnabled, !self.isInAccountSwitchCooldown, !self.isLoading else { return }
                if Date().timeIntervalSince(self.lastFetchAttemptAt) >= self.postTaskCooldown {
                    self.refresh(force: false)
                }
            }
        }
        postTaskRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    func refreshIfStale() {
        guard autoRefreshEnabled, !isInAccountSwitchCooldown, !isLoading else { return }
        if isDirty || lastUpdatedAt == nil || groups.isEmpty {
            refresh(force: false)
            return
        }
        if let lastUpdatedAt, Date().timeIntervalSince(lastUpdatedAt) >= cacheTTL {
            refresh(force: false)
        }
    }

    /// Checks for and terminates any leftover standalone `agy` CLI processes so the user can
    /// safely switch accounts manually without stale refresh tokens overwriting the new login.
    /// Also pauses automatic background quota polling for 5 minutes (or until the user clicks "刷新").
    func prepareForAccountSwitch() {
        guard !isPreparingSwitch else { return }
        isPreparingSwitch = true
        errorMessage = nil

        // Pause background auto-refresh for 5 minutes while switching manually
        accountSwitchCooldownUntil = Date().addingTimeInterval(300)
        initialRefreshWorkItem?.cancel()
        initialRefreshWorkItem = nil
        postTaskRefreshWorkItem?.cancel()
        postTaskRefreshWorkItem = nil
        precisionResetWorkItem?.cancel()
        precisionResetWorkItem = nil
        for item in staggeredAlertWorkItems {
            item.cancel()
        }
        staggeredAlertWorkItems.removeAll()

        // Stop any in-app CLI chat process if active
        onBeforeAccountSwitch?()

        // Reset alert baseline so refreshing after switch won't emit cross-account false alerts
        bucketTrackers.removeAll()
        saveTrackers()
        isDirty = true

        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.terminateResidualAgyCliProcesses()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPreparingSwitch = false
                let message: String
                if result.foundCount == 0 {
                    message = "未发现残留 agy CLI 进程，已暂停自动刷新 5 分钟，可安全手动切号；切完后点击「刷新」"
                } else if result.failedCount == 0 {
                    message = "已关闭 \(result.closedCount) 个残留 agy CLI 进程并暂停自动刷新 5 分钟，可安全手动切号；切完后点击「刷新」"
                } else {
                    message = "已关闭 \(result.closedCount)/\(result.foundCount) 个 agy 进程（\(result.failedCount) 个未能关闭），请检查终端后再切号"
                }
                self.showSwitchNotice(message)
            }
        }
    }

    func dismissSwitchNotice() {
        switchNoticeClearWorkItem?.cancel()
        switchNoticeClearWorkItem = nil
        switchNotice = nil
    }

    private func showSwitchNotice(_ message: String) {
        switchNoticeClearWorkItem?.cancel()
        switchNotice = message
        let clearWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.switchNotice = nil
                self?.switchNoticeClearWorkItem = nil
            }
        }
        switchNoticeClearWorkItem = clearWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: clearWork)
    }

    func refresh(force: Bool = true) {
        guard !isLoading else { return }
        if !force && isInAccountSwitchCooldown {
            return
        }
        let now = Date()
        if !force, now.timeIntervalSince(lastFetchAttemptAt) < 8 {
            return
        }
        if force, now.timeIntervalSince(lastFetchAttemptAt) < minManualInterval {
            return
        }

        if force {
            // Manual refresh signals the user has finished switching accounts
            accountSwitchCooldownUntil = .distantPast
            dismissSwitchNotice()
        }

        guard let agyPath = agyBinaryPath else {
            errorMessage = "未检测到官方 agy CLI（预期路径 ~/.local/bin/agy）"
            return
        }

        isLoading = true
        if force {
            errorMessage = nil
        }
        lastFetchAttemptAt = now

        Task.detached(priority: .utility) { [weak self] in
            let outcome = Self.executeOfficialUsageCLI(binaryPath: agyPath)
            // Query active CLI email sequentially right after `agy usage` to avoid concurrent Keychain writes
            let detectedEmail = Self.executeOfficialLoginStatusCLI(binaryPath: agyPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isLoading = false

                let previousEmail = self.accountEmail?.lowercased()
                if let detectedEmail {
                    self.accountEmail = detectedEmail
                }
                let accountChanged = detectedEmail != nil && previousEmail != nil && detectedEmail?.lowercased() != previousEmail

                switch outcome {
                case .success(let payload):
                    let updatedAt = Date()
                    self.groups = payload.groups
                    self.summaryDescription = payload.description
                    self.lastUpdatedAt = updatedAt
                    self.isDirty = false
                    self.errorMessage = nil
                    if accountChanged {
                        // Reset per-bucket baseline trackers on account switch to prevent bogus cross-account alerts
                        self.bucketTrackers.removeAll()
                        self.saveTrackers()
                    }
                    self.saveCachedSnapshot(CachedQuotaSnapshot(
                        description: payload.description,
                        groups: payload.groups,
                        updatedAt: updatedAt,
                        accountEmail: self.accountEmail
                    ))
                    self.evaluateQuotaAlerts(groups: payload.groups, now: updatedAt)
                    self.scheduleNextPrecisionResetCheck()
                case .failure(let msg):
                    self.errorMessage = msg
                }
            }
        }
    }

    func stop() {
        isLoading = false
        stopBackgroundMonitoring()
    }

    private func stopBackgroundMonitoring() {
        initialRefreshWorkItem?.cancel()
        initialRefreshWorkItem = nil
        postTaskRefreshWorkItem?.cancel()
        postTaskRefreshWorkItem = nil
        precisionResetWorkItem?.cancel()
        precisionResetWorkItem = nil
        switchNoticeClearWorkItem?.cancel()
        switchNoticeClearWorkItem = nil
        for item in staggeredAlertWorkItems {
            item.cancel()
        }
        staggeredAlertWorkItems.removeAll()
        backgroundPollTimer?.invalidate()
        backgroundPollTimer = nil
    }

    // MARK: - Threshold & Reset Alert Evaluation
    private func evaluateQuotaAlerts(groups: [AgyQuotaGroup], now: Date) {
        var emittedAlerts: [AgyAlertEvent] = []
        var trackersDirty = false

        for group in groups {
            for bucket in group.orderedBuckets {
                let pct = bucket.remainingPercent
                let cycleKey = bucket.resetCycleKey
                let resetTs = bucket.hasValidResetDate ? bucket.resetDate?.timeIntervalSince1970 : nil

                // First-time baseline for this bucket: record state without spamming historical thresholds,
                // except upcoming reset reminder if already within lead window and depleted.
                guard var tracker = bucketTrackers[bucket.id] else {
                    let preSeededThresholds = Self.milestoneThresholds.filter { pct <= $0 }
                    var initTracker = QuotaBucketTracker(
                        cycleKey: cycleKey,
                        lastResetTimestamp: resetTs,
                        lastPercent: pct,
                        lowestPercentInCycle: pct,
                        alertedThresholds: preSeededThresholds,
                        alertedResetSoon: false,
                        alertedRestoredForCycle: nil
                    )

                    if alertsEnabled,
                       let resetAlert = makeUpcomingResetAlertIfNeeded(
                           group: group,
                           bucket: bucket,
                           tracker: &initTracker,
                           now: now
                       ) {
                        emittedAlerts.append(resetAlert)
                    }

                    bucketTrackers[bucket.id] = initTracker
                    trackersDirty = true
                    continue
                }

                // Detect a genuine reset / new quota cycle (reset timestamp moved forward > 10m,
                // or remaining quota jumped back up >= 25% into full/near-full state).
                let resetMovedForward: Bool = {
                    guard let newTs = resetTs, let oldTs = tracker.lastResetTimestamp else {
                        return false
                    }
                    return newTs > oldTs + 600
                }()
                let quotaReboundedToFull = (pct >= 95 && tracker.lowestPercentInCycle <= Self.resetReminderMaxRemainingPercent && pct >= tracker.lastPercent + 20)
                let isNewCycle = resetMovedForward || quotaReboundedToFull || (cycleKey != "none" && tracker.cycleKey == "none" && pct < 100)

                if isNewCycle {
                    let wasMeaningfullyDepleted = tracker.lowestPercentInCycle <= Self.resetReminderMaxRemainingPercent
                    let restoreCycleTag = "\(cycleKey)-\(Int(now.timeIntervalSince1970 / 1800))"
                    if alertsEnabled && wasMeaningfullyDepleted && pct >= 95 && tracker.alertedRestoredForCycle != restoreCycleTag {
                        emittedAlerts.append(AgyAlertEvent(
                            id: UUID().uuidString,
                            conversationId: "quota-restored-\(bucket.id)",
                            kind: .success,
                            title: "\(group.alertBrandTitle) \(bucket.alertWindowName)已恢复满额",
                            subtitle: "当前剩余 \(pct)% · 已进入全新额度周期",
                            workspace: "ModelQuota",
                            timestamp: now.timeIntervalSince1970
                        ))
                        tracker.alertedRestoredForCycle = restoreCycleTag
                    }

                    tracker.cycleKey = cycleKey
                    tracker.lastResetTimestamp = resetTs
                    tracker.lowestPercentInCycle = pct
                    tracker.alertedThresholds = Self.milestoneThresholds.filter { pct <= $0 }
                    tracker.alertedResetSoon = false
                    tracker.lastPercent = pct
                    bucketTrackers[bucket.id] = tracker
                    trackersDirty = true
                    continue
                }

                // Same cycle: track lowest point & evaluate downward milestone crossings
                tracker.lowestPercentInCycle = min(tracker.lowestPercentInCycle, pct)
                if resetTs != nil {
                    tracker.lastResetTimestamp = resetTs
                    tracker.cycleKey = cycleKey
                }

                let unalertedCrossed = Self.milestoneThresholds.filter { threshold in
                    pct <= threshold && !tracker.alertedThresholds.contains(threshold)
                }

                if let mostSevereThreshold = unalertedCrossed.min() {
                    // Mark all crossed thresholds so we only emit the single most urgent one
                    for t in unalertedCrossed {
                        tracker.alertedThresholds.append(t)
                    }

                    if alertsEnabled && pct < tracker.lastPercent {
                        emittedAlerts.append(makeThresholdAlert(
                            group: group,
                            bucket: bucket,
                            threshold: mostSevereThreshold,
                            currentPercent: pct,
                            now: now
                        ))
                    }
                    trackersDirty = true
                }

                // Evaluate upcoming reset countdown reminder (5h <= 1h, weekly <= 6h, when remaining <= 50%)
                if alertsEnabled,
                   let resetAlert = makeUpcomingResetAlertIfNeeded(
                       group: group,
                       bucket: bucket,
                       tracker: &tracker,
                       now: now
                   ) {
                    emittedAlerts.append(resetAlert)
                    trackersDirty = true
                }

                if tracker.lastPercent != pct {
                    tracker.lastPercent = pct
                    trackersDirty = true
                }

                bucketTrackers[bucket.id] = tracker
            }
        }

        if trackersDirty {
            saveTrackers()
        }

        guard alertsEnabled, !emittedAlerts.isEmpty else { return }

        // Deliver alerts cleanly (staggered if >1 fired simultaneously so each toast stays readable)
        for (idx, alert) in emittedAlerts.prefix(2).enumerated() {
            if idx == 0 {
                onQuotaAlert?(alert)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.onQuotaAlert?(alert)
                    }
                }
                staggeredAlertWorkItems.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 4.8, execute: work)
            }
        }
    }

    private func makeThresholdAlert(
        group: AgyQuotaGroup,
        bucket: AgyQuotaBucket,
        threshold: Int,
        currentPercent: Int,
        now: Date
    ) -> AgyAlertEvent {
        let kind: AgyAlertKind = threshold <= 10 ? .error : .approval
        let title: String
        switch threshold {
        case 0:
            title = "\(group.alertBrandTitle) \(bucket.alertWindowName)已用完"
        case 10:
            title = "\(group.alertBrandTitle) \(bucket.alertWindowName)告急（剩 \(currentPercent)%）"
        case 20:
            title = "\(group.alertBrandTitle) \(bucket.alertWindowName)仅剩 \(currentPercent)%"
        default:
            title = "\(group.alertBrandTitle) \(bucket.alertWindowName)已用过半（剩 \(currentPercent)%）"
        }

        let resetPart: String = {
            if let clock = bucket.exactResetClockText(relativeTo: now) {
                return "预计 \(clock) 重置（\(bucket.resetCountdownText(relativeTo: now))）"
            }
            return "点击查看完整模型额度详情"
        }()

        return AgyAlertEvent(
            id: UUID().uuidString,
            conversationId: "quota-threshold-\(bucket.id)-\(threshold)",
            kind: kind,
            title: title,
            subtitle: resetPart,
            workspace: "ModelQuota",
            timestamp: now.timeIntervalSince1970
        )
    }

    private func makeUpcomingResetAlertIfNeeded(
        group: AgyQuotaGroup,
        bucket: AgyQuotaBucket,
        tracker: inout QuotaBucketTracker,
        now: Date
    ) -> AgyAlertEvent? {
        guard !tracker.alertedResetSoon,
              bucket.remainingPercent <= Self.resetReminderMaxRemainingPercent,
              let resetDate = bucket.resetDate,
              bucket.hasValidResetDate else {
            return nil
        }

        let secondsLeft = resetDate.timeIntervalSince(now)
        let leadWindow: TimeInterval = bucket.isFiveHourWindow
            ? Self.fiveHourResetLeadSeconds
            : Self.weeklyResetLeadSeconds

        guard secondsLeft > 60 && secondsLeft <= leadWindow else {
            return nil
        }

        tracker.alertedResetSoon = true
        let countdown = bucket.resetCountdownText(relativeTo: now)
        let clockStr = bucket.exactResetClockText(relativeTo: now) ?? ""
        let title = "\(group.alertBrandTitle) \(bucket.alertWindowName)即将重置"
        let subtitle = clockStr.isEmpty
            ? "当前剩余 \(bucket.remainingPercent)% · \(countdown)恢复满额"
            : "当前剩余 \(bucket.remainingPercent)% · \(clockStr) 恢复满额（\(countdown)）"

        return AgyAlertEvent(
            id: UUID().uuidString,
            conversationId: "quota-reset-soon-\(bucket.id)-\(bucket.resetCycleKey)",
            kind: .success,
            title: title,
            subtitle: subtitle,
            workspace: "ModelQuota",
            timestamp: now.timeIntervalSince1970
        )
    }

    /// Schedules a single precision timer for the nearest upcoming reset-lead boundary or reset completion
    /// so "X hours until reset" and "quota restored" alerts fire accurately without busy polling.
    private func scheduleNextPrecisionResetCheck() {
        precisionResetWorkItem?.cancel()
        precisionResetWorkItem = nil

        guard autoRefreshEnabled, alertsEnabled, isCliAvailable else { return }

        let now = Date()
        var earliestDelay: TimeInterval?

        for group in groups {
            for bucket in group.orderedBuckets {
                guard bucket.remainingPercent <= Self.resetReminderMaxRemainingPercent,
                      let resetDate = bucket.resetDate,
                      bucket.hasValidResetDate else {
                    continue
                }

                let tracker = bucketTrackers[bucket.id]
                let leadWindow = bucket.isFiveHourWindow
                    ? Self.fiveHourResetLeadSeconds
                    : Self.weeklyResetLeadSeconds

                // 1. Trigger right when entering the "upcoming reset" lead window
                if tracker?.alertedResetSoon != true {
                    let leadFireDate = resetDate.addingTimeInterval(-leadWindow + 15)
                    let delay = leadFireDate.timeIntervalSince(now)
                    if delay > 5 && delay < backgroundPollInterval {
                        earliestDelay = min(earliestDelay ?? delay, delay)
                    }
                }

                // 2. Trigger ~45s after resetDate to announce full recovery
                let postResetDelay = resetDate.addingTimeInterval(45).timeIntervalSince(now)
                if postResetDelay > 5 && postResetDelay < 3600 * 12 {
                    earliestDelay = min(earliestDelay ?? postResetDelay, postResetDelay)
                }
            }
        }

        guard let delay = earliestDelay else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.autoRefreshEnabled, !self.isInAccountSwitchCooldown, self.alertsEnabled else { return }
                self.refresh(force: false)
            }
        }
        precisionResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func makePreviewQuotaAlert() -> AgyAlertEvent {
        let now = Date()
        if let group = groups.first(where: { $0.isGeminiGroup }) ?? groups.first,
           let bucket = group.fiveHourBucket ?? group.orderedBuckets.first {
            let clock = bucket.exactResetClockText(relativeTo: now) ?? "今天 14:15"
            let countdown = bucket.hasValidResetDate ? bucket.resetCountdownText(relativeTo: now) : "1小时20分后"
            return AgyAlertEvent(
                id: UUID().uuidString,
                conversationId: "quota-preview-\(UUID().uuidString)",
                kind: .approval,
                title: "\(group.alertBrandTitle) \(bucket.alertWindowName)仅剩 \(min(bucket.remainingPercent, 20))%",
                subtitle: "预计 \(clock) 重置（\(countdown)）· 点击查看额度",
                workspace: "ModelQuota",
                timestamp: now.timeIntervalSince1970
            )
        }
        return AgyAlertEvent(
            id: UUID().uuidString,
            conversationId: "quota-preview-\(UUID().uuidString)",
            kind: .approval,
            title: "Gemini 5 小时额度仅剩 20%",
            subtitle: "预计 今天 14:15 重置（45分钟后）· 点击查看额度",
            workspace: "ModelQuota",
            timestamp: now.timeIntervalSince1970
        )
    }

    // MARK: - Persistence
    private func loadCachedSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cached = try? JSONDecoder().decode(CachedQuotaSnapshot.self, from: data),
              !cached.groups.isEmpty else {
            return
        }
        self.groups = cached.groups
        self.summaryDescription = cached.description
        self.accountEmail = cached.accountEmail
        self.lastUpdatedAt = cached.updatedAt
        self.isDirty = Date().timeIntervalSince(cached.updatedAt) >= cacheTTL
    }

    private func saveCachedSnapshot(_ snapshot: CachedQuotaSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private func loadTrackers() {
        guard let data = UserDefaults.standard.data(forKey: trackerKey),
              let decoded = try? JSONDecoder().decode([String: QuotaBucketTracker].self, from: data) else {
            return
        }
        self.bucketTrackers = decoded
    }

    private func saveTrackers() {
        if let data = try? JSONEncoder().encode(bucketTrackers) {
            UserDefaults.standard.set(data, forKey: trackerKey)
        }
    }

    private enum FetchOutcome: Sendable {
        case success(ParsedQuotaPayload)
        case failure(String)
    }

    private struct ParsedQuotaPayload: Sendable {
        let description: String
        let groups: [AgyQuotaGroup]
    }

    nonisolated private static func executeOfficialUsageCLI(binaryPath: String) -> FetchOutcome {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["usage", "--json"]
        proc.standardInput = FileHandle.nullDevice

        proc.environment = AgyProcessEnvironment.sanitizedEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            return .failure("启动 agy usage 失败：\(error.localizedDescription)")
        }

        // 12-second safety timeout so slow network never hangs indefinitely
        let timeoutItem = DispatchWorkItem {
            if proc.isRunning {
                proc.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12.0, execute: timeoutItem)

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        timeoutItem.cancel()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if errText.isEmpty {
                return .failure("查询额度失败（退出码 \(proc.terminationStatus)），请确认已在 Antigravity 登录")
            }
            return .failure("查询额度失败：\(String(errText.prefix(120)))")
        }

        guard let parsed = parseUsageJSON(outData) else {
            return .failure("无法解析 agy usage 返回的数据")
        }
        return .success(parsed)
    }

    /// Reads the active signed-in email via official read-only `agy login --status` (never triggers login).
    nonisolated private static func executeOfficialLoginStatusCLI(binaryPath: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["login", "--status"]
        proc.standardInput = FileHandle.nullDevice
        proc.environment = AgyProcessEnvironment.sanitizedEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            return nil
        }

        let timeoutItem = DispatchWorkItem {
            if proc.isRunning {
                proc.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6.0, execute: timeoutItem)

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        timeoutItem.cancel()

        guard proc.terminationStatus == 0,
              let text = String(data: outData, encoding: .utf8) else {
            return nil
        }
        return parseSignedInEmail(from: text)
    }

    private struct ResidualCliCleanupResult: Sendable {
        let foundCount: Int
        let closedCount: Int
        let failedCount: Int
    }

    /// Finds and terminates only standalone `agy` CLI processes owned by the current user
    /// (exact executable basename `agy`), never touching Antigravity Desktop App or unrelated processes.
    nonisolated private static func terminateResidualAgyCliProcesses() -> ResidualCliCleanupResult {
        let pids = findRunningAgyCliPIDs()
        guard !pids.isEmpty else {
            return ResidualCliCleanupResult(foundCount: 0, closedCount: 0, failedCount: 0)
        }

        for pid in pids {
            _ = Darwin.kill(pid, SIGTERM)
        }

        // Wait up to 1.5s for graceful exit
        let deadline = Date().addingTimeInterval(1.5)
        var remaining = pids
        while !remaining.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            remaining = remaining.filter { Darwin.kill($0, 0) == 0 }
        }

        // Escalate stubborn leftover CLI processes to SIGKILL
        if !remaining.isEmpty {
            for pid in remaining {
                _ = Darwin.kill(pid, SIGKILL)
            }
            Thread.sleep(forTimeInterval: 0.15)
            remaining = remaining.filter { Darwin.kill($0, 0) == 0 }
        }

        let failedCount = remaining.count
        let closedCount = max(0, pids.count - failedCount)
        return ResidualCliCleanupResult(
            foundCount: pids.count,
            closedCount: closedCount,
            failedCount: failedCount
        )
    }

    nonisolated private static func findRunningAgyCliPIDs() -> [pid_t] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-ww", "-u", "\(getuid())", "-o", "pid=,comm="]
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return []
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var matched: [pid_t] = []

        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard let firstSpace = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let pidStr = String(line[..<firstSpace])
            let comm = String(line[firstSpace...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pid = pid_t(pidStr), pid > 0, pid != ownPID else { continue }

            let basename = (comm as NSString).lastPathComponent
            if basename == "agy" {
                matched.append(pid)
            }
        }
        return matched
    }

    nonisolated private static func parseSignedInEmail(from text: String) -> String? {
        let pattern = #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange),
              let range = Range(match.range, in: text) else {
            return nil
        }
        return String(text[range])
    }

    nonisolated private static func parseUsageJSON(_ data: Data) -> ParsedQuotaPayload? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let rawGroups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        let summaryDesc = (cmdData["description"] as? String) ?? ""

        var groups: [AgyQuotaGroup] = []

        for gObj in rawGroups {
            let groupName = (gObj["name"] as? String) ?? "Models"
            let groupDesc = (gObj["description"] as? String) ?? ""
            let rawBuckets = (gObj["buckets"] as? [[String: Any]]) ?? []

            var buckets: [AgyQuotaBucket] = []
            for bObj in rawBuckets {
                let id = (bObj["id"] as? String) ?? UUID().uuidString
                let name = (bObj["name"] as? String) ?? ""
                let window = (bObj["window"] as? String) ?? ""
                let fraction = (bObj["remaining_fraction"] as? Double)
                    ?? (bObj["remaining_fraction"] as? NSNumber)?.doubleValue
                    ?? 0
                let desc = (bObj["description"] as? String) ?? ""
                let resetStr = (bObj["reset_time"] as? String) ?? ""
                let resetDate = QuotaDateFormatterCache.shared.parseISO(resetStr)

                buckets.append(AgyQuotaBucket(
                    id: id,
                    name: name,
                    window: window,
                    remainingFraction: fraction,
                    resetDate: resetDate,
                    descriptionText: desc
                ))
            }

            if !buckets.isEmpty {
                groups.append(AgyQuotaGroup(
                    id: groupName,
                    name: groupName,
                    descriptionText: groupDesc,
                    buckets: buckets
                ))
            }
        }

        return ParsedQuotaPayload(description: summaryDesc, groups: groups)
    }
}

private final class QuotaDateFormatterCache: @unchecked Sendable {
    static let shared = QuotaDateFormatterCache()

    private let lock = NSLock()
    private let hmFormatter: DateFormatter
    private let mdhmFormatter: DateFormatter
    private let isoFractional: ISO8601DateFormatter
    private let isoStandard: ISO8601DateFormatter

    private init() {
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"
        self.hmFormatter = hm

        let md = DateFormatter()
        md.dateFormat = "MM/dd HH:mm"
        self.mdhmFormatter = md

        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFractional = frac

        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        self.isoStandard = std
    }

    func parseISO(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return isoFractional.date(from: raw) ?? isoStandard.date(from: raw)
    }

    func formatHourMinute(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return hmFormatter.string(from: date)
    }

    func formatMonthDayTime(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return mdhmFormatter.string(from: date)
    }
}
