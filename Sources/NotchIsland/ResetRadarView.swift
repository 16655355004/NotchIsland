import AppKit
import SwiftUI

struct ResetRadarView: View {
    @ObservedObject var radar: ResetRadarService

    private enum FeedSubTab: String, CaseIterable {
        case timeline = "X 实时动态"
        case history = "重置历史"
    }

    @State private var subTab: FeedSubTab = .timeline
    @State private var hoveredTweetID: String? = nil
    @State private var hoveredHistoryID: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            topBar

            if radar.providers.isEmpty {
                emptyOrLoadingState
            } else if let provider = radar.selectedProvider {
                predictionCard(for: provider)
                feedHeader(for: provider)

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        switch subTab {
                        case .timeline:
                            if provider.tweets.isEmpty {
                                subtleEmptyRow("暂无同步到的 X 动态")
                            } else {
                                ForEach(provider.tweets) { tweet in
                                    tweetRow(tweet, accent: provider.accentColor)
                                }
                            }
                        case .history:
                            if provider.recentEvents.isEmpty {
                                subtleEmptyRow("暂无历史重置记录")
                            } else {
                                ForEach(provider.recentEvents) { event in
                                    historyRow(event, accent: provider.accentColor)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            radar.setActive(true)
        }
        .onDisappear {
            radar.setActive(false)
        }
    }

    // MARK: - Top Provider Switcher & Controls

    private var topBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(radar.providers) { item in
                    let isSelected = item.id == radar.selectedProvider?.id
                    Button(action: {
                        withAnimation(IslandMotion.microFade) {
                            radar.selectedProviderID = item.id
                        }
                    }) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(probabilityColor(for: item))
                                .frame(width: 5.5, height: 5.5)

                            Text(item.displayName)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.62))

                            Text("\(item.probability)%")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(probabilityColor(for: item).opacity(isSelected ? 1.0 : 0.82))
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.045))
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            isSelected ? item.accentColor.opacity(0.45) : Color.white.opacity(0.06),
                                            lineWidth: 0.7
                                        )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 4)

            if let err = radar.errorMessage, !radar.providers.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(IslandTheme.amber)
                    .help(err)
            }

            Button(action: { radar.refresh(force: true) }) {
                ZStack {
                    if radar.isLoading {
                        ProgressView()
                            .scaleEffect(0.42)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .disabled(radar.isLoading)
            .help("刷新重置雷达与 X 动态（上次同步 \(ResetRadarService.formatClock(radar.updatedAt))）")

            Button(action: { NSWorkspace.shared.open(ResetRadarService.webPageURL) }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .help("在浏览器中打开完整重置雷达页面")
        }
    }

    // MARK: - Prediction Summary Card

    private func predictionCard(for provider: ResetRadarProvider) -> some View {
        let probColor = probabilityColor(for: provider)
        let progress = max(0.04, min(Double(provider.probability) / 100.0, 1.0))

        return HStack(spacing: 12) {
            // Circular Probability Gauge
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 4.5)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        probColor,
                        style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 0) {
                    Text("\(provider.probability)%")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    Text("概率")
                        .font(.system(size: 7.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(provider.titleText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)

                    Text(provider.stateLabel)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(probColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(probColor.opacity(0.16)))

                    Text(provider.badgeText)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.07)))

                    Spacer(minLength: 2)

                    if let srcUrl = provider.sourceUrl, let url = URL(string: srcUrl) {
                        Button(action: { NSWorkspace.shared.open(url) }) {
                            HStack(spacing: 2.5) {
                                Text("官方信号")
                                    .font(.system(size: 9, weight: .medium))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                            .foregroundStyle(provider.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(provider.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help(provider.sourceLabel ?? srcUrl)
                    }
                }

                Text(provider.summaryText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if let last = ResetRadarService.formatShortDateTime(provider.lastCompletedAt) {
                        metaChip(icon: "clock.arrow.circlepath", text: "上次 \(last)")
                    }
                    metaChip(icon: "flame", text: "期待 \(provider.expectationCount)")
                    if let mech = provider.mechanismSummary, !mech.isEmpty {
                        metaChip(icon: "dot.radiowaves.left.and.right", text: mech)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [provider.accentColor.opacity(0.11), IslandTheme.cardFill],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(IslandTheme.specularStroke(tint: provider.accentColor, topOpacity: 0.22, bottomOpacity: 0.05), lineWidth: 0.7)
                )
        )
    }

    private func metaChip(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
    }

    // MARK: - Sub-Tab Bar

    private func feedHeader(for provider: ResetRadarProvider) -> some View {
        HStack(spacing: 6) {
            ForEach(FeedSubTab.allCases, id: \.self) { tab in
                let isSelected = subTab == tab
                let count = tab == .timeline ? provider.tweets.count : provider.recentEvents.count
                Button(action: {
                    withAnimation(IslandMotion.microFade) {
                        subTab = tab
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: tab == .timeline ? "bubble.left.and.text.bubble.right" : "calendar.badge.clock")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        Text("\(count)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(isSelected ? 0.75 : 0.42))
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.55))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.white.opacity(0.12) : Color.white.opacity(0.04))
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text("同步于 \(ResetRadarService.formatClock(radar.updatedAt))")
                .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.38))
        }
    }

    // MARK: - X Timeline Row

    private func tweetRow(_ tweet: ResetRadarTweet, accent: Color) -> some View {
        let isHovered = hoveredTweetID == tweet.id

        return Button(action: {
            if let raw = tweet.url, let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(tweet.authorName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)

                    if !tweet.handleText.isEmpty {
                        Text(tweet.handleText)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }

                    if let tier = tweet.tierLabel {
                        Text(tier)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 0.5)
                            .background(Capsule().fill(accent.opacity(0.16)))
                    }

                    Spacer(minLength: 4)

                    Text(ResetRadarService.formatRelative(tweet.publishedAt))
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))

                    if isHovered && tweet.url != nil {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }

                Text(tweet.bodyText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.80))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let parent = tweet.parent, let pText = parent.text, !pText.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(accent.opacity(0.55))
                            .frame(width: 2)

                        VStack(alignment: .leading, spacing: 1.5) {
                            if let pAccount = parent.account, !pAccount.isEmpty {
                                Text("引用 \(parent.displayName ?? "") \(pAccount)")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.48))
                                    .lineLimit(1)
                            }
                            Text(pText)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.58))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? IslandTheme.rowHoverFill : IslandTheme.rowFill)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTweetID = hovering ? tweet.id : (hoveredTweetID == tweet.id ? nil : hoveredTweetID)
        }
    }

    // MARK: - Reset History Row

    private func historyRow(_ event: ResetRadarEvent, accent: Color) -> some View {
        let isHovered = hoveredHistoryID == event.id

        return Button(action: {
            if let raw = event.sourceUrl, let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }
        }) {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    Text(event.title ?? "额度重置记录")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)

                    Text(event.resetTypeLabel)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(accent.opacity(0.16)))

                    Spacer(minLength: 4)

                    if let timeStr = ResetRadarService.formatShortDateTime(event.lastCompletedAt ?? event.updatedAt) {
                        Text(timeStr)
                            .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.46))
                    }
                }

                if let summary = event.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let src = event.sourceLabel, !src.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "link")
                            .font(.system(size: 8.5))
                        Text(src)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.42))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? IslandTheme.rowHoverFill : IslandTheme.rowFill)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredHistoryID = hovering ? event.id : (hoveredHistoryID == event.id ? nil : hoveredHistoryID)
        }
    }

    // MARK: - States & Styling

    private var emptyOrLoadingState: some View {
        VStack(spacing: 8) {
            if radar.isLoading {
                ProgressView()
                    .scaleEffect(0.7)
                Text("正在同步重置雷达与 X 实时动态…")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            } else {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.35))
                Text(radar.errorMessage ?? "暂无重置雷达数据")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.58))
                Button("重新加载") {
                    radar.refresh(force: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(IslandTheme.blue.opacity(0.32)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func subtleEmptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.white.opacity(0.42))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private func probabilityColor(for provider: ResetRadarProvider) -> Color {
        if provider.isActiveNow || provider.probability >= 60 {
            return IslandTheme.greenBright
        }
        if provider.probability >= 35 {
            return IslandTheme.amber
        }
        return IslandTheme.blue
    }
}
