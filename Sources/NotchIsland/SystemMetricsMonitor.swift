import AppKit
import Foundation
import Darwin
import Combine

enum MemoryPressureLevel: String {
    case normal = "正常"
    case warning = "偏高"
    case critical = "紧张"
}

struct MemorySnapshot {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let appBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let cachedBytes: UInt64
    let purgeableBytes: UInt64
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let pressure: MemoryPressureLevel
    let timestamp: Date

    var usageRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var usagePercent: Int {
        Int((usageRatio * 100).rounded())
    }

    var swapRatio: Double {
        guard swapTotalBytes > 0 else { return 0 }
        return min(max(Double(swapUsedBytes) / Double(swapTotalBytes), 0), 1)
    }

    static let empty = MemorySnapshot(
        totalBytes: ProcessInfo.processInfo.physicalMemory,
        usedBytes: 0,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        cachedBytes: 0,
        purgeableBytes: 0,
        swapUsedBytes: 0,
        swapTotalBytes: 0,
        pressure: .normal,
        timestamp: Date()
    )
}

struct AppMemoryUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let bundlePath: String?
    let bytes: UInt64
    let processCount: Int
    let pids: [Int32]
    let trimmablePids: [Int32]
    let trimmableBytes: UInt64
    let trimLabel: String?
    let totalPhysicalMemory: UInt64
    let isProtected: Bool

    var ratio: Double {
        guard totalPhysicalMemory > 0 else { return 0 }
        return min(max(Double(bytes) / Double(totalPhysicalMemory), 0), 1)
    }

    var percentText: String {
        String(format: "%.1f%%", ratio * 100.0)
    }

    var isCLIProcess: Bool {
        bundlePath == nil
    }

    var canTrim: Bool {
        !isProtected && !trimmablePids.isEmpty && trimmableBytes >= 30 * 1024 * 1024
    }
}

@MainActor
final class SystemMetricsMonitor: ObservableObject {
    @Published private(set) var snapshot: MemorySnapshot = .empty
    @Published private(set) var history: [Double] = []
    @Published private(set) var topApps: [AppMemoryUsage] = []
    @Published private(set) var cpuUsagePercent: Int = 0
    @Published private(set) var netDownloadBytesPerSec: UInt64 = 0
    @Published private(set) var netUploadBytesPerSec: UInt64 = 0
    @Published private(set) var isCleaning: Bool = false
    @Published private(set) var trimmingAppID: String?
    @Published private(set) var cleanResultMessage: String?

    private var timer: Timer?
    private var appPollTick: Int = 0
    private let maxHistoryPoints = 24
    private var isFastPolling = false
    private var isScanningApps = false
    private var clearMessageTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetSample: (inBytes: UInt64, outBytes: UInt64, time: Date)?

    init() {
        refresh()
    }

    func icon(for app: AppMemoryUsage) -> NSImage {
        let key = app.bundlePath ?? "__generic__"
        if let cached = iconCache[key] {
            return cached
        }
        let img: NSImage
        if let path = app.bundlePath {
            img = NSWorkspace.shared.icon(forFile: path)
        } else {
            img = NSImage(systemSymbolName: "gearshape.2.fill", accessibilityDescription: nil) ?? NSImage()
        }
        img.size = NSSize(width: 22, height: 22)
        if iconCache.count >= 80 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[key] = img
        return img
    }

    func setActive(_ active: Bool) {
        guard active != isFastPolling || timer == nil else { return }
        isFastPolling = active
        timer?.invalidate()
        timer = nil

        if active {
            appPollTick = 0
            refresh()
            refreshTopApps()
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.refresh()
                    self.appPollTick += 1
                    if self.appPollTick % 2 == 0 {
                        self.refreshTopApps()
                    }
                }
            }
            if let timer {
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }

    func refresh() {
        let newSnapshot = Self.readMemorySnapshot()
        snapshot = newSnapshot
        history.append(newSnapshot.usageRatio)
        if history.count > maxHistoryPoints {
            history.removeFirst(history.count - maxHistoryPoints)
        }
        updateCPULoad()
        updateNetworkThroughput()
    }

    private func updateCPULoad() {
        guard let current = Self.readCPUTicks() else { return }
        if let prev = prevCPUTicks {
            let dUser = current.user >= prev.user ? current.user - prev.user : 0
            let dSys = current.system >= prev.system ? current.system - prev.system : 0
            let dIdle = current.idle >= prev.idle ? current.idle - prev.idle : 0
            let dNice = current.nice >= prev.nice ? current.nice - prev.nice : 0
            let total = dUser + dSys + dIdle + dNice
            if total > 0 {
                let active = Double(dUser + dSys + dNice) / Double(total)
                cpuUsagePercent = min(100, max(0, Int((active * 100.0).rounded())))
            }
        }
        prevCPUTicks = current
    }

    private func updateNetworkThroughput() {
        let now = Date()
        let totals = Self.readNetworkBytes()
        if let prev = prevNetSample {
            let dt = now.timeIntervalSince(prev.time)
            if dt >= 0.25 {
                let dIn = totals.inBytes >= prev.inBytes ? totals.inBytes - prev.inBytes : 0
                let dOut = totals.outBytes >= prev.outBytes ? totals.outBytes - prev.outBytes : 0
                netDownloadBytesPerSec = UInt64(Double(dIn) / dt)
                netUploadBytesPerSec = UInt64(Double(dOut) / dt)
                prevNetSample = (totals.inBytes, totals.outBytes, now)
            }
        } else {
            prevNetSample = (totals.inBytes, totals.outBytes, now)
        }
    }

    func refreshTopApps() {
        guard !isScanningApps else { return }
        isScanningApps = true
        let totalMem = ProcessInfo.processInfo.physicalMemory

        Task.detached(priority: .utility) {
            let apps = Self.scanGroupedAppMemory(totalPhysicalMemory: totalMem)
            await MainActor.run { [weak self] in
                self?.topApps = apps
                self?.isScanningApps = false
            }
        }
    }

    /// Gracefully quits a user App (equivalent to Cmd+Q) or terminates a non-system background group.
    func quitApp(_ app: AppMemoryUsage) {
        guard !app.isProtected else {
            showCleanFeedback("系统核心进程已受保护")
            return
        }

        var sentTerminate = false
        if let bundlePath = app.bundlePath {
            let running = NSWorkspace.shared.runningApplications.filter {
                $0.bundleURL?.path == bundlePath
            }
            for runningApp in running {
                if runningApp.terminate() {
                    sentTerminate = true
                }
            }
        }

        if !sentTerminate {
            for pid in app.pids {
                if Darwin.kill(pid, SIGTERM) == 0 {
                    sentTerminate = true
                }
            }
        }

        if sentTerminate {
            showCleanFeedback("正在关闭 \(app.name)…")
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                self?.refresh()
                self?.refreshTopApps()
            }
        } else {
            showCleanFeedback("无法关闭 \(app.name)")
        }
    }

    /// Safely terminates only whitelisted self-restarting auxiliary helper processes (e.g. QQEXDOC, WeChatAppEx)
    /// without quitting the main app or interrupting active chat sessions.
    func trimApp(_ app: AppMemoryUsage) {
        guard app.canTrim, trimmingAppID == nil, !isCleaning else { return }
        trimmingAppID = app.id
        let appName = app.name
        let targetPids = app.trimmablePids
        let beforeAppBytes = app.bytes
        let targetID = app.id

        showCleanFeedback("正在为 \(appName) 瘦身…")

        Task.detached(priority: .userInitiated) {
            let terminatedCount = Self.terminateHelperPIDsSafely(targetPids)
            // Wait ~1.8s so any host-side respawn settles before measuring real net drop
            try? await Task.sleep(for: .milliseconds(1800))
            let totalMem = ProcessInfo.processInfo.physicalMemory
            let afterSnapshot = Self.readMemorySnapshot()
            let updatedApps = Self.scanGroupedAppMemory(totalPhysicalMemory: totalMem)

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.trimmingAppID = nil
                self.snapshot = afterSnapshot
                self.topApps = updatedApps

                if terminatedCount == 0 {
                    self.showCleanFeedback("\(appName) 当前无需瘦身")
                    return
                }
                let afterAppBytes = updatedApps.first(where: { $0.id == targetID })?.bytes ?? beforeAppBytes
                let actualDrop: UInt64 = beforeAppBytes > afterAppBytes ? (beforeAppBytes - afterAppBytes) : 0
                if actualDrop >= 24 * 1024 * 1024 {
                    self.showCleanFeedback("已为 \(appName) 瘦身 \(Self.formatBytes(actualDrop))（未掉线）")
                } else {
                    self.showCleanFeedback("\(appName) 已自动拉起常驻渲染进程，建议关闭小程序或重启 \(appName)")
                }
            }
        }
    }

    nonisolated private static func terminateHelperPIDsSafely(_ pids: [Int32]) -> Int {
        var sentPIDs: [Int32] = []
        for pid in pids where pid > 1 {
            if Darwin.kill(pid, SIGTERM) == 0 {
                sentPIDs.append(pid)
            }
        }
        guard !sentPIDs.isEmpty else { return 0 }

        // Chromium/CEF renderer helpers often ignore SIGTERM; escalate only stubborn survivors after 300ms
        usleep(300_000)
        for pid in sentPIDs {
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
        return sentPIDs.count
    }

    /// Safe user-space macOS memory reclamation (no root/sudo required).
    /// Also safely trims whitelisted self-restarting auxiliary helpers (e.g. QQEXDOC, WeChatAppEx)
    /// and applies a short, strictly-bounded memory pressure pulse to flush purgeable/cached pools.
    func reclaimMemory() {
        guard !isCleaning, trimmingAppID == nil else { return }
        isCleaning = true
        cleanResultMessage = "正在整理缓存并瘦身…"

        let beforeSnapshot = Self.readMemorySnapshot()

        Task.detached(priority: .userInitiated) {
            let totalMem = beforeSnapshot.totalBytes
            let beforeApps = Self.scanGroupedAppMemory(totalPhysicalMemory: totalMem)
            let trimTargets = beforeApps.filter(\.canTrim)
            let trimTargetIDs = Set(trimTargets.map(\.id))
            let trimBeforeBytes = trimTargets.reduce(UInt64(0)) { $0 + $1.bytes }
            let trimNames = trimTargets.map(\.name)

            var trimmedAny = false
            if !trimTargets.isEmpty {
                let helperPids = trimTargets.flatMap(\.trimmablePids)
                trimmedAny = Self.terminateHelperPIDsSafely(helperPids) > 0
                if trimmedAny {
                    try? await Task.sleep(for: .milliseconds(650))
                }
            }

            Self.performSafePressureReclaim(initial: beforeSnapshot)
            try? await Task.sleep(for: .milliseconds(450))

            let afterSnapshot = Self.readMemorySnapshot()
            let updatedApps = Self.scanGroupedAppMemory(totalPhysicalMemory: afterSnapshot.totalBytes)

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = afterSnapshot
                self.topApps = updatedApps
                self.isCleaning = false

                let freedUsed = beforeSnapshot.usedBytes > afterSnapshot.usedBytes
                    ? (beforeSnapshot.usedBytes - afterSnapshot.usedBytes) : 0
                let freedCached = beforeSnapshot.cachedBytes > afterSnapshot.cachedBytes
                    ? (beforeSnapshot.cachedBytes - afterSnapshot.cachedBytes) : 0
                let trimAfterBytes = updatedApps.filter { trimTargetIDs.contains($0.id) }.reduce(UInt64(0)) { $0 + $1.bytes }
                let freedTrimmed = trimBeforeBytes > trimAfterBytes ? (trimBeforeBytes - trimAfterBytes) : 0
                let totalReclaimed = max(freedUsed, freedCached, freedTrimmed)

                let trimPrefix = (trimmedAny && !trimNames.isEmpty)
                    ? "已瘦身 \(trimNames.joined(separator: "、")) · "
                    : ""

                if freedUsed >= 48 * 1024 * 1024 {
                    self.showCleanFeedback("\(trimPrefix)释放 \(Self.formatBytes(freedUsed)) · 当前 \(afterSnapshot.usagePercent)%")
                } else if totalReclaimed >= 48 * 1024 * 1024 {
                    self.showCleanFeedback("\(trimPrefix)清理 \(Self.formatBytes(totalReclaimed)) · 当前 \(afterSnapshot.usagePercent)%")
                } else if trimmedAny && !trimNames.isEmpty {
                    self.showCleanFeedback("已为 \(trimNames.joined(separator: "、")) 瘦身并整理缓存 · 当前 \(afterSnapshot.usagePercent)%")
                } else {
                    self.showCleanFeedback("缓存已整理 · 可关闭下方高占用 App 释放更多")
                }
            }
        }
    }

    private func showCleanFeedback(_ text: String) {
        cleanResultMessage = text
        clearMessageTask?.cancel()
        clearMessageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4.2))
            guard !Task.isCancelled else { return }
            self?.cleanResultMessage = nil
        }
    }

    nonisolated private static func performSafePressureReclaim(initial: MemorySnapshot) {
        let chunkSize = 64 * 1024 * 1024 // 64 MB per step
        let pageStride = 16 * 1024       // 16 KB page stride on Apple Silicon

        // Cap transient pulse safely to at most ~20% of RAM (max 4 GB) so it stays snappy and never stalls
        let dynamicBudget = max(initial.cachedBytes / 3 + initial.purgeableBytes, 1_024 * 1024 * 1024)
        let hardCap = min(initial.totalBytes / 5, UInt64(4) * 1024 * 1024 * 1024)
        let targetBytes = min(dynamicBudget, hardCap)
        let maxChunks = max(4, Int(targetBytes / UInt64(chunkSize)))

        let initialSwap = initial.swapUsedBytes
        // Use direct kernel mmap/munmap instead of Swift allocate/malloc so libmalloc never retains freed RSS.
        var mappedRegions: [UnsafeMutableRawPointer] = []
        mappedRegions.reserveCapacity(maxChunks)

        defer {
            for ptr in mappedRegions {
                _ = Darwin.munmap(ptr, chunkSize)
            }
        }

        for _ in 0..<maxChunks {
            let current = readMemorySnapshot()
            // Hard safety guards: stop immediately before pushing into swap or critical pressure
            if current.pressure == .critical || current.usageRatio >= 0.90 {
                break
            }
            if current.swapUsedBytes > initialSwap + 48 * 1024 * 1024 {
                break
            }

            let rawPtr = Darwin.mmap(nil, chunkSize, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
            if rawPtr == MAP_FAILED || rawPtr == nil {
                break
            }
            let bytePtr = rawPtr!.assumingMemoryBound(to: UInt8.self)
            var offset = 0
            while offset < chunkSize {
                bytePtr[offset] = 1
                offset += pageStride
            }
            mappedRegions.append(rawPtr!)
        }

        // Hold briefly so running apps receive the gentle pressure callback before kernel munmap returns 100% of pages
        usleep(120_000)
    }

    nonisolated private static func scanGroupedAppMemory(totalPhysicalMemory: UInt64) -> [AppMemoryUsage] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,rss=,comm="]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }

        let protectedNames: Set<String> = [
            "windowserver", "finder", "loginwindow", "dock", "systemuiserver",
            "controlcenter", "launchd", "kernel_task", "mds", "mds_stores",
            "notchisland", "coreaudiod", "bluetoothd", "airportd", "spotlight"
        ]

        struct Accumulator {
            var name: String
            var bundlePath: String?
            var bytes: UInt64
            var pids: [Int32]
            var trimmablePids: [Int32]
            var trimmableBytes: UInt64
            var trimLabel: String?
        }

        // Strict whitelist of self-restarting embedded mini-app / document browser helpers
        // that can be safely terminated without logging out or disrupting the main app.
        func safeHelperLabel(bundleName: String, comm: String) -> String? {
            let lowerBundle = bundleName.lowercased()
            let execName = URL(fileURLWithPath: comm).lastPathComponent
            let lowerExec = execName.lowercased()

            if lowerBundle == "wechat" || lowerBundle == "微信" {
                // Only trim Renderer helpers (not the WeChatAppEx host/GPU process),
                // otherwise WeChat main process detects host exit and immediately respawns the entire pool.
                if (comm.contains("WeChatAppEx") && comm.contains("(Renderer)")) || lowerExec == "weapp" {
                    return "小程序与内置网页渲染进程"
                }
            } else if lowerBundle == "qq" {
                if comm.contains("QQEXDOC") {
                    return "腾讯文档常驻浏览器进程"
                }
            } else if lowerBundle == "企业微信" || lowerBundle == "wecom" || lowerBundle == "wework" {
                if (comm.contains("WeWorkAppEx") || comm.contains("WeChatAppEx")) && comm.contains("(Renderer)") {
                    return "微文档与内置网页渲染进程"
                }
            } else if lowerBundle == "dingtalk" || lowerBundle == "钉钉" {
                if comm.contains("DingTalkMiniApp") || lowerExec.contains("miniapp") {
                    return "小程序渲染子进程"
                }
            }
            return nil
        }

        var grouped: [String: Accumulator] = [:]

        for rawLine in output.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Parse "<pid> <rss_kb> <comm...>"
            var idx = trimmed.startIndex
            func nextToken() -> Substring? {
                while idx < trimmed.endIndex && trimmed[idx].isWhitespace {
                    idx = trimmed.index(after: idx)
                }
                guard idx < trimmed.endIndex else { return nil }
                let start = idx
                while idx < trimmed.endIndex && !trimmed[idx].isWhitespace {
                    idx = trimmed.index(after: idx)
                }
                return trimmed[start..<idx]
            }

            guard let pidTok = nextToken(), let pid = Int32(pidTok),
                  let rssTok = nextToken(), let rssKB = UInt64(rssTok),
                  rssKB > 0 else {
                continue
            }

            while idx < trimmed.endIndex && trimmed[idx].isWhitespace {
                idx = trimmed.index(after: idx)
            }
            guard idx < trimmed.endIndex else { continue }
            let comm = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)

            let bytes = rssKB * 1024
            let groupKey: String
            let displayName: String
            let bundlePath: String?

            if let appRange = comm.range(of: ".app/") {
                let topBundle = String(comm[..<appRange.upperBound].dropLast())
                bundlePath = topBundle
                groupKey = topBundle
                let rawBundleName = URL(fileURLWithPath: topBundle).deletingPathExtension().lastPathComponent
                displayName = rawBundleName
            } else {
                bundlePath = nil
                let execName = URL(fileURLWithPath: comm).lastPathComponent
                groupKey = "proc::\(execName)"
                displayName = execName
            }

            let helperLabel = bundlePath != nil ? safeHelperLabel(bundleName: displayName, comm: comm) : nil

            if var existing = grouped[groupKey] {
                existing.bytes += bytes
                existing.pids.append(pid)
                if let helperLabel {
                    existing.trimmablePids.append(pid)
                    existing.trimmableBytes += bytes
                    if existing.trimLabel == nil {
                        existing.trimLabel = helperLabel
                    }
                }
                grouped[groupKey] = existing
            } else {
                grouped[groupKey] = Accumulator(
                    name: displayName,
                    bundlePath: bundlePath,
                    bytes: bytes,
                    pids: [pid],
                    trimmablePids: helperLabel != nil ? [pid] : [],
                    trimmableBytes: helperLabel != nil ? bytes : 0,
                    trimLabel: helperLabel
                )
            }
        }

        let sorted = grouped.values
            .filter { $0.bytes >= 40 * 1024 * 1024 } // Ignore tiny <40MB processes
            .sorted { $0.bytes > $1.bytes }
            .prefix(12)

        return sorted.map { acc in
            let lower = acc.name.lowercased()
            let isProtected = protectedNames.contains(lower)
                || acc.bundlePath?.hasPrefix("/System/Library/CoreServices") == true
            return AppMemoryUsage(
                id: acc.bundlePath ?? "proc::\(acc.name)",
                name: acc.name,
                bundlePath: acc.bundlePath,
                bytes: acc.bytes,
                processCount: acc.pids.count,
                pids: acc.pids,
                trimmablePids: acc.trimmablePids,
                trimmableBytes: acc.trimmableBytes,
                trimLabel: acc.trimLabel,
                totalPhysicalMemory: totalPhysicalMemory,
                isProtected: isProtected
            )
        }
    }

    nonisolated static func readMemorySnapshot() -> MemorySnapshot {
        let totalMemory = ProcessInfo.processInfo.physicalMemory

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pageBytes = UInt64(pageSize > 0 ? pageSize : 16384)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var appBytes: UInt64 = 0
        var wiredBytes: UInt64 = 0
        var compressedBytes: UInt64 = 0
        var cachedBytes: UInt64 = 0
        var purgeableBytes: UInt64 = 0
        var usedBytes: UInt64 = 0

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vmStats.internal_page_count)
            let purgeablePages = UInt64(vmStats.purgeable_count)
            let externalPages = UInt64(vmStats.external_page_count)
            let wiredPages = UInt64(vmStats.wire_count)
            let compressedPages = UInt64(vmStats.compressor_page_count)

            let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
            appBytes = appPages * pageBytes
            wiredBytes = wiredPages * pageBytes
            compressedBytes = compressedPages * pageBytes
            purgeableBytes = purgeablePages * pageBytes
            cachedBytes = (externalPages + purgeablePages) * pageBytes
            usedBytes = min(appBytes + wiredBytes + compressedBytes, totalMemory)
        }

        var swapUsage = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0
        if sysctlbyname("vm.swapusage", &swapUsage, &swapSize, nil, 0) == 0 {
            swapUsed = swapUsage.xsu_used
            swapTotal = swapUsage.xsu_total
        }

        var pressureRaw: Int32 = 0
        var pressureSize = MemoryLayout<Int32>.size
        let usageRatio = totalMemory > 0 ? Double(usedBytes) / Double(totalMemory) : 0
        let pressure: MemoryPressureLevel
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &pressureSize, nil, 0) == 0 {
            switch pressureRaw {
            case 4...:
                pressure = .critical
            case 2:
                pressure = .warning
            default:
                pressure = usageRatio >= 0.88 ? .critical : (usageRatio >= 0.76 ? .warning : .normal)
            }
        } else {
            if usageRatio >= 0.88 {
                pressure = .critical
            } else if usageRatio >= 0.75 {
                pressure = .warning
            } else {
                pressure = .normal
            }
        }

        return MemorySnapshot(
            totalBytes: totalMemory,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            purgeableBytes: purgeableBytes,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            pressure: pressure,
            timestamp: Date()
        )
    }

    nonisolated private static func readCPUTicks() -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return (
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    nonisolated private static func readNetworkBytes() -> (inBytes: UInt64, outBytes: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (0, 0) }
        defer { freeifaddrs(firstAddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = current.pointee.ifa_data {
                let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalIn += UInt64(ifData.ifi_ibytes)
                totalOut += UInt64(ifData.ifi_obytes)
            }
            cursor = current.pointee.ifa_next
        }
        return (totalIn, totalOut)
    }

    static func formatSpeed(_ bytesPerSec: UInt64) -> String {
        if bytesPerSec < 1024 { return "0 K/s" }
        let kb = Double(bytesPerSec) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.0f K/s", kb)
        }
        let mb = kb / 1024.0
        return mb >= 10.0 ? String(format: "%.1f M/s", mb) : String(format: "%.2f M/s", mb)
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        if bytes == 0 { return "0 MB" }
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return gb >= 10.0 ? String(format: "%.1f GB", gb) : String(format: "%.2f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1.0 {
            return String(format: "%.0f MB", mb)
        }
        let kb = Double(bytes) / 1_024.0
        return String(format: "%.0f KB", max(kb, 1))
    }
}
