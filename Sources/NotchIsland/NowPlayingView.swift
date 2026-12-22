import SwiftUI

/// Animated 4-bar equalizer rendered in the right notch ear while music is playing.
struct NotchMusicEqualizerView: View {
    let phase: Double
    let isPlaying: Bool

    private let barHeights: [CGFloat] = [5, 11, 8, 12]
    private let speeds: [Double] = [5.2, 6.8, 4.5, 6.1]
    private let offsets: [Double] = [0.0, 1.4, 2.7, 4.1]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                let wave = isPlaying
                    ? (0.35 + 0.65 * abs(sin(phase * speeds[idx] + offsets[idx])))
                    : 0.25
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.20, green: 0.94, blue: 0.68),
                                Color(red: 0.30, green: 0.78, blue: 1.00)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.2, height: max(3.5, barHeights[idx] * wave))
            }
        }
        .frame(height: 14)
    }
}

/// Sleek compact Now Playing bar docked at the bottom of the expanded Dynamic Island.
struct NowPlayingMiniBarView: View {
    @ObservedObject var nowPlaying: NowPlayingMonitor
    @State private var hoveredControl: String? = nil

    var body: some View {
        if let track = nowPlaying.track {
            HStack(spacing: 10) {
                // Album Cover Art + Click to Focus 汽水音乐
                Button(action: { nowPlaying.openPlayerApp() }) {
                    ZStack {
                        if let img = nowPlaying.artworkImage {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 30, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.16, green: 0.82, blue: 0.60).opacity(0.35),
                                            IslandTheme.blue.opacity(0.28)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Image(systemName: "music.note")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.28, green: 0.96, blue: 0.72))
                                )
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .help("打开\(track.appName)")

                // Track Metadata + Ultra-thin Progress Bar
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(1)

                        Text(track.artist)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.50))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if track.duration > 0 {
                            Text("\(track.elapsedText) / \(track.durationText)")
                                .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.42))
                        }
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.22, green: 0.94, blue: 0.68),
                                            Color(red: 0.34, green: 0.78, blue: 1.00)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(4, geo.size.width * track.progress))
                                .animation(.linear(duration: 0.45), value: track.progress)
                        }
                    }
                    .frame(height: 2.5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Playback Controls
                HStack(spacing: 3) {
                    controlButton(id: "prev", systemName: "backward.fill", size: 10, help: "上一首") {
                        nowPlaying.previousTrack()
                    }
                    controlButton(
                        id: "play",
                        systemName: nowPlaying.isPlaying ? "pause.fill" : "play.fill",
                        size: 11.5,
                        emphasized: true,
                        help: nowPlaying.isPlaying ? "暂停" : "播放"
                    ) {
                        nowPlaying.togglePlayPause()
                    }
                    controlButton(id: "next", systemName: "forward.fill", size: 10, help: "下一首") {
                        nowPlaying.nextTrack()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(0.055))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(IslandTheme.specularStroke(tint: .white, topOpacity: 0.12, bottomOpacity: 0.04), lineWidth: 0.6)
                    )
            )
            .padding(.top, 7)
        }
    }

    private func controlButton(
        id: String,
        systemName: String,
        size: CGFloat,
        emphasized: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredControl == id
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(
                    emphasized
                        ? Color.white
                        : (isHovered ? Color.white.opacity(0.95) : Color.white.opacity(0.68))
                )
                .frame(width: emphasized ? 26 : 22, height: 24)
                .background(
                    Circle()
                        .fill(
                            emphasized
                                ? Color.white.opacity(isHovered ? 0.22 : 0.14)
                                : Color.white.opacity(isHovered ? 0.10 : 0.0)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            hoveredControl = hovering ? id : (hoveredControl == id ? nil : hoveredControl)
        }
    }
}
