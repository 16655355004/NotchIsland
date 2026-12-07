import SwiftUI

struct FocusTimerView: View {
    @ObservedObject var timer: FocusTimerManager

    private var accentColor: Color {
        if timer.isPaused {
            return Color(red: 1.0, green: 0.76, blue: 0.25)
        }
        return timer.isRunning
            ? Color(red: 0.34, green: 0.86, blue: 1.0)
            : Color(red: 0.48, green: 0.54, blue: 1.0)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                // Circular countdown ring
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.09), lineWidth: 5.5)

                    Circle()
                        .trim(from: 0, to: timer.isActive ? (1.0 - timer.progress) : 1.0)
                        .stroke(
                            AngularGradient(
                                colors: [accentColor.opacity(0.65), accentColor],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.3), value: timer.progress)

                    VStack(spacing: 1) {
                        Text(timer.formattedRemaining)
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                            .animation(.snappy(duration: 0.2), value: timer.remainingSeconds)
                        Text(timer.isRunning ? "专注中" : (timer.isPaused ? "已暂停" : "就绪"))
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(accentColor.opacity(0.9))
                    }
                }
                .frame(width: 78, height: 78)

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timer.label)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                        Text(timer.isActive ? "收起后将在刘海两侧常驻实时倒计时" : "选择专注时长，结束后灵动岛自动提醒")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(2)
                    }

                    // Preset pills
                    HStack(spacing: 5) {
                        ForEach(FocusTimerManager.presets) { preset in
                            let selected = !timer.isActive && timer.totalSeconds == preset.minutes * 60
                            Button(action: { timer.start(minutes: preset.minutes) }) {
                                Text(preset.label)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.75))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(selected ? accentColor.opacity(0.28) : Color.white.opacity(0.08))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            // Action controls
            HStack(spacing: 7) {
                Button(action: { timer.togglePauseResume() }) {
                    HStack(spacing: 5) {
                        Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(timer.isRunning ? "暂停计时" : (timer.isPaused ? "继续专注" : "开始专注"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accentColor.opacity(0.55), Color(red: 0.36, green: 0.44, blue: 0.98).opacity(0.45)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(accentColor.opacity(0.45), lineWidth: 0.7)
                            )
                    )
                }
                .buttonStyle(.plain)

                if timer.isActive {
                    Button(action: { timer.addMinutes(5) }) {
                        Text("+5m")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.09))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("延长 5 分钟")

                    Button(action: { timer.reset() }) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 1.0, green: 0.46, blue: 0.48))
                            .frame(width: 32, height: 29)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(red: 1.0, green: 0.30, blue: 0.36).opacity(0.16))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("停止并重置")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.075), lineWidth: 0.6)
                )
        )
    }
}
