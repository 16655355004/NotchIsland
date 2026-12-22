import AppKit
import ApplicationServices
import Combine
import CoreAudio
import Foundation

struct NowPlayingTrack: Equatable {
    let title: String
    let artist: String
    let artworkURL: URL?
    let elapsed: TimeInterval
    let duration: TimeInterval
    let isPlaying: Bool
    let appName: String
    let bundleID: String

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    var elapsedText: String {
        Self.formatTime(elapsed)
    }

    var durationText: String {
        Self.formatTime(duration)
    }

    static func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

/// Monitors currently playing music via sanctioned macOS APIs:
/// - Primary: 汽水音乐 (`com.soda.music`) via Electron Accessibility tree (`AXManualAccessibility`)
/// - Playback controls: Standard macOS HID media keys (`Play/Pause`, `Next`, `Previous`)
@MainActor
final class NowPlayingMonitor: ObservableObject {
    nonisolated static let sodaBundleID = "com.soda.music"

    @Published private(set) var track: NowPlayingTrack?
    @Published private(set) var artworkImage: NSImage?
    @Published private(set) var isPlaying: Bool = false

    private var pollTimer: Timer?
    private var isPolling: Bool = false
    private var enabledAXPIDs: Set<pid_t> = []
    private var cachedArtworkURL: URL?
    private var artworkTask: Task<Void, Never>?
    private var optimisticToggleUntil: Date?
    private var lastDOMElapsed: TimeInterval?
    private var lastDOMTitle: String?
    private var playheadAnchor: (elapsed: TimeInterval, timestamp: Date)?

    private let imageSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    func start() {
        stop()
        pollNow()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollNow()
            }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        artworkTask?.cancel()
        artworkTask = nil
    }

    func pollNow() {
        guard !isPolling else { return }

        guard let sodaApp = NSRunningApplication.runningApplications(withBundleIdentifier: Self.sodaBundleID).first,
              !sodaApp.isTerminated else {
            if track != nil || isPlaying {
                track = nil
                isPlaying = false
                artworkImage = nil
                cachedArtworkURL = nil
                lastDOMElapsed = nil
                lastDOMTitle = nil
                playheadAnchor = nil
            }
            enabledAXPIDs.removeAll()
            return
        }

        let pid = sodaApp.processIdentifier
        let needsAXEnable = !enabledAXPIDs.contains(pid)
        if needsAXEnable {
            enabledAXPIDs.insert(pid)
        }
        let previousTrack = track

        isPolling = true
        Task.detached(priority: .utility) { [weak self] in
            let audioRunning = Self.isAppOutputtingAudio(bundlePrefix: Self.sodaBundleID)
            let snapshot = Self.readSodaMusicAX(pid: pid, enableManualAX: needsAXEnable)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPolling = false
                self.applySodaSnapshot(snapshot, audioRunning: audioRunning, previous: previousTrack)
            }
        }
    }

    // MARK: - Playback Controls (Standard HID Media Keys)

    func togglePlayPause() {
        Self.postMediaKey(16) // NX_KEYTYPE_PLAY
        let nextPlaying = !isPlaying
        optimisticToggleUntil = Date().addingTimeInterval(3.2)
        isPlaying = nextPlaying
        if let t = track {
            track = NowPlayingTrack(
                title: t.title,
                artist: t.artist,
                artworkURL: t.artworkURL,
                elapsed: t.elapsed,
                duration: t.duration,
                isPlaying: nextPlaying,
                appName: t.appName,
                bundleID: t.bundleID
            )
        }
    }

    func nextTrack() {
        Self.postMediaKey(17) // NX_KEYTYPE_NEXT
        optimisticToggleUntil = Date().addingTimeInterval(2.5)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            self?.pollNow()
        }
    }

    func previousTrack() {
        Self.postMediaKey(18) // NX_KEYTYPE_PREVIOUS
        optimisticToggleUntil = Date().addingTimeInterval(2.5)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            self?.pollNow()
        }
    }

    func openPlayerApp() {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.sodaBundleID).first {
            app.activate(options: [.activateAllWindows])
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.sodaBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: - State Reconciliation

    private struct SodaSnapshot: Sendable {
        let title: String?
        let artist: String?
        let artworkURLString: String?
        let elapsed: TimeInterval?
        let duration: TimeInterval?
    }

    private func applySodaSnapshot(_ snap: SodaSnapshot?, audioRunning: Bool, previous: NowPlayingTrack?) {
        let resolvedTitle = (snap?.title?.isEmpty == false) ? snap!.title! : (previous?.title ?? "")
        guard !resolvedTitle.isEmpty else {
            // Even if title wasn't readable yet, still reflect CoreAudio playback state if needed
            if isPlaying != audioRunning && track != nil {
                isPlaying = audioRunning
            }
            return
        }

        let resolvedArtist = (snap?.artist?.isEmpty == false) ? snap!.artist! : (previous?.artist ?? "汽水音乐")
        let resolvedArtworkURL: URL? = {
            if let raw = snap?.artworkURLString, let url = URL(string: raw) {
                return url
            }
            return previous?.artworkURL
        }()
        let resolvedDuration = snap?.duration ?? previous?.duration ?? 0

        // Primary rock-solid signal: CoreAudio per-process output state (`com.soda.music` / `com.soda.music.helper`).
        // Unlike Electron DOM timers (which throttle in background), CoreAudio is 100% continuous while audio plays.
        var resolvedPlaying = audioRunning
        if let until = optimisticToggleUntil, Date() < until {
            resolvedPlaying = isPlaying
        } else {
            optimisticToggleUntil = nil
        }

        // Smooth local playhead interpolation so occluded Electron DOM throttling never freezes at 00:00
        let now = Date()
        let domElapsed = snap?.elapsed
        let titleChanged = (lastDOMTitle != nil && lastDOMTitle != resolvedTitle)
        lastDOMTitle = resolvedTitle

        if titleChanged {
            let startElapsed = domElapsed ?? 0
            lastDOMElapsed = domElapsed
            playheadAnchor = (startElapsed, now)
        } else if let domElapsed, lastDOMElapsed == nil || abs(domElapsed - (lastDOMElapsed ?? -1)) >= 0.5 {
            // DOM actually updated (user focused app or seeked) -> re-sync anchor
            lastDOMElapsed = domElapsed
            playheadAnchor = (domElapsed, now)
        } else if playheadAnchor == nil {
            playheadAnchor = (domElapsed ?? previous?.elapsed ?? 0, now)
        }

        let resolvedElapsed: TimeInterval
        if let anchor = playheadAnchor {
            if resolvedPlaying {
                let estimated = anchor.elapsed + now.timeIntervalSince(anchor.timestamp)
                resolvedElapsed = resolvedDuration > 0 ? min(estimated, resolvedDuration) : estimated
            } else {
                // Freeze anchor while paused
                let frozen = previous?.elapsed ?? anchor.elapsed
                playheadAnchor = (frozen, now)
                resolvedElapsed = frozen
            }
        } else {
            resolvedElapsed = domElapsed ?? previous?.elapsed ?? 0
        }

        let updated = NowPlayingTrack(
            title: resolvedTitle,
            artist: resolvedArtist,
            artworkURL: resolvedArtworkURL,
            elapsed: resolvedElapsed,
            duration: resolvedDuration,
            isPlaying: resolvedPlaying,
            appName: "汽水音乐",
            bundleID: Self.sodaBundleID
        )

        if track != updated {
            track = updated
        }
        if isPlaying != resolvedPlaying {
            isPlaying = resolvedPlaying
        }

        if let url = resolvedArtworkURL, url != cachedArtworkURL {
            loadArtwork(from: url)
        }
    }

    /// Queries macOS 14.2+ CoreAudio process objects to check whether the app (or its Electron audio helper)
    /// is actively outputting audio right now.
    nonisolated private static func isAppOutputtingAudio(bundlePrefix: String) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            return false
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var procs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &procs) == noErr else {
            return false
        }

        for obj in procs {
            var bAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfStr: Unmanaged<CFString>?
            var bSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(obj, &bAddr, 0, nil, &bSize, &cfStr) == noErr,
                  let bid = cfStr?.takeRetainedValue() as String? else {
                continue
            }
            guard bid == bundlePrefix || bid.hasPrefix(bundlePrefix + ".") else {
                continue
            }

            var rAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var rSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(obj, &rAddr, 0, nil, &rSize, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    private func loadArtwork(from url: URL) {
        cachedArtworkURL = url
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let (data, response) = try await self.imageSession.data(from: url)
                guard !Task.isCancelled else { return }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
                }
                if let img = NSImage(data: data) {
                    self.artworkImage = img
                }
            } catch {
                // Keep previous artwork or fallback icon silently
            }
        }
    }

    // MARK: - Soda Music Accessibility Reader

    nonisolated private static func readSodaMusicAX(pid: pid_t, enableManualAX: Bool) -> SodaSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        if enableManualAX {
            AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }

        var winsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &winsRef) == .success,
              let windows = winsRef as? [AXUIElement],
              let mainWindow = windows.first else {
            return nil
        }

        var title: String?
        var artists: [String] = []
        var artworkURL: String?
        var timePairs: [(elapsed: TimeInterval, duration: TimeInterval)] = []

        func attrString(_ el: AXUIElement, _ attr: String) -> String? {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
            if let s = ref as? String { return s }
            if let u = ref as? URL { return u.absoluteString }
            if let arr = ref as? [String] { return arr.joined(separator: " ") }
            return nil
        }

        func children(_ el: AXUIElement) -> [AXUIElement] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success,
                  let kids = ref as? [AXUIElement] else {
                return []
            }
            return kids
        }

        func parseTimePair(_ text: String) -> (TimeInterval, TimeInterval)? {
            let parts = text.split(separator: "/")
            guard parts.count == 2 else { return nil }
            guard let e = parseClock(parts[0].trimmingCharacters(in: .whitespaces)),
                  let d = parseClock(parts[1].trimmingCharacters(in: .whitespaces)),
                  d > 0 else {
                return nil
            }
            return (e, d)
        }

        func parseClock(_ s: String) -> TimeInterval? {
            let comps = s.split(separator: ":").compactMap { Int($0) }
            if comps.count == 2 {
                return TimeInterval(comps[0] * 60 + comps[1])
            } else if comps.count == 3 {
                return TimeInterval(comps[0] * 3600 + comps[1] * 60 + comps[2])
            }
            return nil
        }

        func firstStaticText(in root: AXUIElement, depth: Int = 0) -> String? {
            if depth > 6 { return nil }
            if attrString(root, kAXRoleAttribute) == "AXStaticText",
               let val = attrString(root, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty {
                return val
            }
            for child in children(root) {
                if let found = firstStaticText(in: child, depth: depth + 1) {
                    return found
                }
            }
            return nil
        }

        func extractPlayerBox(_ el: AXUIElement, depth: Int = 0) {
            if depth > 7 { return }
            let cls = attrString(el, "AXDOMClassList") ?? ""
            if cls.contains("lyrics-container") || cls.contains("lyrics-view") {
                return
            }

            if artworkURL == nil && cls.contains("real-image") {
                if let url = attrString(el, kAXURLAttribute), url.hasPrefix("http") {
                    artworkURL = url
                }
            }
            if title == nil && cls.contains("marquee") {
                title = firstStaticText(in: el)
                return
            }
            if cls.contains("artist-link") {
                let name = attrString(el, kAXDescriptionAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? firstStaticText(in: el)
                if let name, !name.isEmpty, !artists.contains(name) {
                    artists.append(name)
                }
                return
            }

            for child in children(el) {
                extractPlayerBox(child, depth: depth + 1)
            }
        }

        var indicatorTime: (elapsed: TimeInterval, duration: TimeInterval)?

        func extractBottomPlayer(_ el: AXUIElement, depth: Int = 0) {
            if depth > 6 { return }
            let cls = attrString(el, "AXDOMClassList") ?? ""
            if cls.contains("slider-tip") {
                return
            }
            if cls.contains("indicator"),
               let txt = firstStaticText(in: el),
               txt.contains("/"),
               let pair = parseTimePair(txt) {
                indicatorTime = pair
                return
            }
            let role = attrString(el, kAXRoleAttribute) ?? ""
            if role == "AXStaticText",
               let val = attrString(el, kAXValueAttribute),
               val.contains("/"),
               let pair = parseTimePair(val) {
                timePairs.append(pair)
                return
            }
            for child in children(el) {
                extractBottomPlayer(child, depth: depth + 1)
            }
        }

        var foundPlayerBox = false
        var foundBottomPlayer = false
        var visitedNodes = 0

        func walk(_ el: AXUIElement, depth: Int) {
            if depth > 14 || visitedNodes > 260 || (foundPlayerBox && foundBottomPlayer) { return }
            visitedNodes += 1
            let cls = attrString(el, "AXDOMClassList") ?? ""

            // Skip unrelated heavy subtrees early
            if cls.contains("sidebar") || cls.contains("topbar") || cls.contains("lyrics-container") {
                return
            }

            if !foundPlayerBox && cls.contains("player-box") {
                foundPlayerBox = true
                extractPlayerBox(el)
                return
            }
            if !foundBottomPlayer && cls.contains("bottom-player") {
                foundBottomPlayer = true
                extractBottomPlayer(el)
                return
            }

            for child in children(el) {
                walk(child, depth: depth + 1)
                if foundPlayerBox && foundBottomPlayer { return }
            }
        }

        walk(mainWindow, depth: 0)

        let liveTime = indicatorTime ?? timePairs.last
        if title == nil && liveTime == nil {
            return nil
        }

        return SodaSnapshot(
            title: title,
            artist: artists.isEmpty ? nil : artists.joined(separator: " / "),
            artworkURLString: artworkURL,
            elapsed: liveTime?.elapsed,
            duration: liveTime?.duration
        )
    }

    // MARK: - System Media Key Dispatch

    nonisolated private static func postMediaKey(_ keyType: Int32) {
        func send(isDown: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00)
            let data1 = Int((keyType << 16) | (isDown ? 0xA00 : 0xB00))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent else { return }
            event.post(tap: .cghidEventTap)
        }
        send(isDown: true)
        send(isDown: false)
    }
}
