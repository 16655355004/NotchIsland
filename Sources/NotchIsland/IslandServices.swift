import Foundation

/// Centralized dependency container owning all domain monitors and services.
/// Keeps `AppDelegate`, `NotchPanelController`, and root SwiftUI views cleanly decoupled.
@MainActor
final class IslandServices {
    let metrics = SystemMetricsMonitor()
    let clipboard = ClipboardMonitor()
    let fileShelf = FileShelfStore()
    let quickApps = QuickAppsStore()
    let notes = NotesStore()
    let agyMonitor = AntigravityMonitor()
    let agyChat = AntigravityChatService()
    let agyQuota = AntigravityQuotaService()
    let agyEnv = AgyEnvironmentManager()
    let resetRadar = ResetRadarService()
    let nowPlaying = NowPlayingMonitor()
    let updater = AppUpdaterService()
    let portMonitor = PortMonitor()
    let systemEvents = SystemEventsMonitor()
    let downloadsMonitor = DownloadsMonitor()
    let focusTimer = FocusTimerManager()
    let hotKeys = HotKeyManager()
    let launchAtLogin = LaunchAtLoginManager()
    let selectionMonitor: TextSelectionMonitor
    let smoothScroll = SmoothScrollManager()
    let selectionTranslator = SelectionTranslationService()
    let selectionAI = SelectionAskAIService()
    let windowTasks = WindowTaskManager()
    let duoStatusBar: DuoStatusBarController

    init() {
        self.selectionMonitor = TextSelectionMonitor(clipboardMonitor: clipboard)
        self.duoStatusBar = DuoStatusBarController(systemEvents: systemEvents)
    }

    func stopAll() {
        duoStatusBar.stop()
        hotKeys.stop()
        selectionMonitor.stop()
        smoothScroll.stop()
        selectionTranslator.cancel()
        selectionAI.cancel()
        systemEvents.stop()
        downloadsMonitor.stop()
        agyMonitor.stop()
        agyQuota.stop()
        agyEnv.cancelCliInstall()
        resetRadar.stop()
        nowPlaying.stop()
        updater.stop()
        clipboard.stopMonitoring()
        focusTimer.stop()
        agyChat.stopGeneration()
        windowTasks.stop()
        notes.flushSave()
    }
}
