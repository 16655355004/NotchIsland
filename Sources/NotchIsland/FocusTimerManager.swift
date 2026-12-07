import Combine
import Foundation

struct FocusPreset: Identifiable, Equatable {
    let minutes: Int
    let label: String
    var id: Int { minutes }
}

@MainActor
final class FocusTimerManager: ObservableObject {
    static let presets: [FocusPreset] = [
        FocusPreset(minutes: 5, label: "5m"),
        FocusPreset(minutes: 15, label: "15m"),
        FocusPreset(minutes: 25, label: "25m"),
        FocusPreset(minutes: 45, label: "45m")
    ]

    @Published private(set) var totalSeconds: Int = 25 * 60
    @Published private(set) var remainingSeconds: Int = 25 * 60
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isPaused: Bool = false
    @Published var label: String = "专注计时"

    var onCompleted: ((String, Int) -> Void)?

    private var timer: Timer?
    private var targetEndDate: Date?

    var isActive: Bool {
        isRunning || isPaused
    }

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        let elapsed = Double(totalSeconds - remainingSeconds)
        return min(max(elapsed / Double(totalSeconds), 0), 1)
    }

    var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func start(minutes: Int, title: String? = nil) {
        let clamped = max(1, min(minutes, 180))
        stopTimer()
        totalSeconds = clamped * 60
        remainingSeconds = totalSeconds
        label = title ?? (clamped == 25 ? "番茄专注" : "\(clamped)分钟倒计时")
        targetEndDate = Date().addingTimeInterval(TimeInterval(remainingSeconds))
        isRunning = true
        isPaused = false
        scheduleTick()
    }

    func togglePauseResume() {
        if isRunning {
            pause()
        } else if isPaused {
            resume()
        } else {
            start(minutes: max(1, totalSeconds / 60))
        }
    }

    func pause() {
        guard isRunning else { return }
        syncRemainingFromClock()
        stopTimer()
        targetEndDate = nil
        isRunning = false
        isPaused = true
    }

    func resume() {
        guard isPaused, remainingSeconds > 0 else { return }
        targetEndDate = Date().addingTimeInterval(TimeInterval(remainingSeconds))
        isRunning = true
        isPaused = false
        scheduleTick()
    }

    func addMinutes(_ extraMinutes: Int) {
        let delta = extraMinutes * 60
        totalSeconds += delta
        remainingSeconds += delta
        if isRunning, let end = targetEndDate {
            targetEndDate = end.addingTimeInterval(TimeInterval(delta))
        }
    }

    func reset() {
        stopTimer()
        targetEndDate = nil
        isRunning = false
        isPaused = false
        remainingSeconds = totalSeconds
    }

    func stop() {
        stopTimer()
    }

    private func scheduleTick() {
        stopTimer()
        let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func syncRemainingFromClock() {
        guard let end = targetEndDate else { return }
        remainingSeconds = max(0, Int(ceil(end.timeIntervalSinceNow)))
    }

    private func tick() {
        guard isRunning else { return }
        syncRemainingFromClock()
        if remainingSeconds <= 0 {
            let finishedLabel = label
            let finishedMins = max(1, totalSeconds / 60)
            stopTimer()
            targetEndDate = nil
            isRunning = false
            isPaused = false
            remainingSeconds = totalSeconds
            onCompleted?(finishedLabel, finishedMins)
        }
    }
}
