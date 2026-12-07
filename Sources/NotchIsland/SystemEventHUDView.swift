import SwiftUI

struct SystemEventHUDView: View {
    let event: SystemHUDEvent
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    var accentColor: Color {
        switch event.kind {
        case .powerConnected:
            return Color(red: 0.22, green: 0.88, blue: 0.56)
        case .powerDisconnected:
            return Color(red: 0.45, green: 0.78, blue: 1.0)
        case .lowBattery:
            return Color(red: 1.0, green: 0.36, blue: 0.38)
        case .audioDeviceChanged(_, let isBT, _, _):
            return isBT ? Color(red: 0.32, green: 0.76, blue: 1.0) : Color.white.opacity(0.75)
        case .volume(_, let isMuted):
            return isMuted ? Color(red: 1.0, green: 0.38, blue: 0.40) : Color.white
        }
    }

    private var earLeftLabel: String {
        switch event.kind {
        case .powerConnected, .powerDisconnected, .lowBattery: return "电源状态"
        case .audioDeviceChanged(_, let isBT, _, _): return isBT ? "蓝牙音频" : "音频输出"
        case .volume: return "系统音量"
        }
    }

    private var earLeftIcon: String {
        switch event.kind {
        case .powerConnected: return "bolt.fill"
        case .powerDisconnected: return "battery.75"
        case .lowBattery: return "battery.25"
        case .audioDeviceChanged(_, let isBT, let isAirPods, _):
            if isAirPods { return "airpodspro" }
            return isBT ? "headphones" : "speaker.wave.2.fill"
        case .volume(let level, let isMuted):
            return volumeIconName(level: level, isMuted: isMuted)
        }
    }

    private var earRightBadge: String {
        switch event.kind {
        case .powerConnected(_, let watts, _):
            return watts.map { "\($0)W" } ?? "AC"
        case .powerDisconnected(let pct, _):
            return "\(pct)%"
        case .lowBattery(let pct):
            return "\(pct)%"
        case .audioDeviceChanged(_, let isBT, _, let batt):
            if let batt { return "\(batt)%" }
            return isBT ? "已连接" : "已切换"
        case .volume(let level, let isMuted):
            return isMuted ? "静音" : "\(Int((level * 100).rounded()))%"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top ear header flanking the physical camera notch
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: earLeftIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text(earLeftLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer().frame(width: notchWidth)

                Text(earRightBadge)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: max(notchHeight, 34))

            // Compact Alcove-style main HUD body
            contentBody
                .padding(.top, 5)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var contentBody: some View {
        switch event.kind {
        case .powerConnected(let percent, let watts, let timeToFull):
            HStack(spacing: 12) {
                glowingCircleIcon(systemName: "bolt.fill", color: accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(percent >= 100 ? "电池已充满" : "正在充电")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)

                    Text(powerConnectedSubtitle(watts: watts, timeToFull: timeToFull))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                miniPercentRing(percent: percent, color: accentColor)
            }

        case .powerDisconnected(let percent, let remaining):
            HStack(spacing: 12) {
                glowingCircleIcon(systemName: "battery.75", color: accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("已切换至电池供电")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)

                    Text(remaining.map { "预计可用 \(formatMinutes($0))" } ?? "当前剩余电量 \(percent)%")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                miniPercentRing(percent: percent, color: accentColor)
            }

        case .lowBattery(let percent):
            HStack(spacing: 12) {
                glowingCircleIcon(systemName: "battery.25", color: accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("电池电量偏低")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("剩余 \(percent)%，建议尽快连接电源")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                miniPercentRing(percent: percent, color: accentColor)
            }

        case .audioDeviceChanged(let name, let isBT, let isAirPods, let battery):
            HStack(spacing: 12) {
                glowingCircleIcon(
                    systemName: isAirPods ? "airpodspro" : (isBT ? "headphones" : "hifispeaker.fill"),
                    color: accentColor
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(isBT ? "已连接蓝牙音频" : "已切换系统音频输出")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let battery {
                    miniPercentRing(percent: battery, color: Color(red: 0.22, green: 0.88, blue: 0.56))
                } else {
                    Text("已就绪")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accentColor.opacity(0.16)))
                }
            }

        case .volume(let level, let isMuted):
            HStack(spacing: 11) {
                Image(systemName: volumeIconName(level: level, isMuted: isMuted))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isMuted ? accentColor : .white.opacity(0.92))
                    .frame(width: 22)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.14))

                        Capsule()
                            .fill(
                                isMuted
                                    ? AnyShapeStyle(Color(red: 1.0, green: 0.36, blue: 0.40).opacity(0.65))
                                    : AnyShapeStyle(LinearGradient(
                                        colors: [Color.white.opacity(0.85), Color.white],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ))
                            )
                            .frame(width: max(isMuted ? 0 : (level > 0 ? 6 : 0), proxy.size.width * CGFloat(isMuted ? 0 : level)))
                            .animation(.easeOut(duration: 0.12), value: level)
                    }
                }
                .frame(height: 6.5)

                Text(isMuted ? "静音" : "\(Int((level * 100).rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isMuted ? accentColor : .white.opacity(0.88))
                    .frame(width: 38, alignment: .trailing)
            }
            .padding(.vertical, 6)
        }
    }

    private func glowingCircleIcon(systemName: String, color: Color) -> some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.18))
                .frame(width: 32, height: 32)
            Image(systemName: systemName)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.45), radius: 4)
        }
    }

    private func miniPercentRing(percent: Int, color: Color) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 3.2)
            Circle()
                .trim(from: 0, to: Double(percent) / 100.0)
                .stroke(color, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(percent)")
                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
        }
        .frame(width: 30, height: 30)
    }

    private func volumeIconName(level: Float, isMuted: Bool) -> String {
        if isMuted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func powerConnectedSubtitle(watts: Int?, timeToFull: Int?) -> String {
        var parts: [String] = []
        if let watts { parts.append("\(watts)W 电源适配器") }
        if let timeToFull { parts.append("约 \(formatMinutes(timeToFull)) 充满") }
        return parts.isEmpty ? "已接通外接电源" : parts.joined(separator: " · ")
    }

    private func formatMinutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 {
            return m > 0 ? "\(h)小时\(m)分" : "\(h)小时"
        }
        return "\(m)分钟"
    }
}
