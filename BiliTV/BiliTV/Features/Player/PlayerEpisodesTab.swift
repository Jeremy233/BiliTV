import SwiftUI
import BiliKit

/// One entry of the 选集 row: a part, a 合集 video or an episode.
struct PlayerEpisodeItem: Identifiable, Hashable {
    let id: String
    let target: PlaybackTarget
    /// The big numeral on the card.
    let number: String
    let title: String
    let cover: URL?
    let duration: String?
    /// 会员, 预告, 受限 …: a neutral chip.
    let badge: String?
    var isCurrent = false
}

extension PlaybackSession {
    /// The 选集 row: the season's episodes, the 合集, or the parts; with a title and a note.
    var episodeList: (title: String, note: String, items: [PlayerEpisodeItem])? {
        switch target {
        case let .episode(epID):
            guard let season, season.episodes.count > 1 else { return nil }
            let items = season.episodes.enumerated().map { i, e in
                PlayerEpisodeItem(id: "ep\(e.id)", target: .episode(epID: e.id), number: e.title.isEmpty ? "\(i + 1)" : e.title,
                            title: e.longTitle.isEmpty ? e.displayTitle : e.longTitle, cover: e.cover,
                            duration: e.duration > 0 ? BiliFormat.duration(Int(e.duration)) : nil, badge: e.badge?.text,
                            isCurrent: e.id == epID)
            }
            return (season.title, season.updateText ?? "共 \(season.episodes.count) 话", items)
        case let .video(bvid, page):
            guard let detail else { return nil }
            if let collection = detail.collection, collection.episodes.count > 1 {
                let items = collection.episodes.enumerated().map { i, e in
                    PlayerEpisodeItem(id: e.bvid, target: .video(bvid: e.bvid, page: 1), number: "\(i + 1)", title: e.title, cover: e.cover,
                                duration: e.durationText, badge: nil, isCurrent: e.bvid == bvid)
                }
                return (collection.title, "共 \(collection.episodeCount) 集", items)
            }
            guard detail.parts.count > 1 else { return nil }
            let items = detail.parts.map { p in
                PlayerEpisodeItem(id: "\(detail.bvid)#\(p.page)", target: .video(bvid: detail.bvid, page: p.page), number: "P\(p.page)",
                            title: p.title, cover: detail.cover, duration: p.durationText, badge: nil, isCurrent: p.page == page)
            }
            return ("分集", "共 \(detail.parts.count) P", items)
        }
    }
}

/// 选集: the row of parts, 合集 videos or episodes. Focus starts on the one playing; Select plays one.
struct PlayerEpisodesTab: View {
    let session: PlaybackSession

    var body: some View {
        PlayerPanelCard {
            if let list = session.episodeList {
                PlayerEpisodeRow(title: list.title, note: list.note, items: list.items, inset: PlayerPanelMetrics.inset) {
                    session.play($0.target, title: $0.title, cover: $0.cover)
                }
                .padding(.top, 40)
            }
        }
    }
}

/// A titled row of episode cards that scrolls to the current one and starts focus there.
struct PlayerEpisodeRow: View {
    let title: String
    let note: String
    let items: [PlayerEpisodeItem]
    var cardWidth: CGFloat = 402
    /// Side inset of the title and the first card: the safe area on a screen, less inside a panel.
    var inset = Theme.Metrics.safeH
    /// Whether the current item is playing (the player) or only the one on screen (the detail page).
    var isPlaying = true
    let select: (PlayerEpisodeItem) -> Void

    @FocusState private var focused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(title).font(.headline).lineLimit(1)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, inset)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 28) {
                        ForEach(items) { item in
                            EpisodeCard(item: item, width: cardWidth, isPlaying: isPlaying) { select(item) }
                                .focused($focused, equals: item.id)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
                .fixedSize(horizontal: false, vertical: true)
                .onAppear {
                    if let current = items.first(where: \.isCurrent) { proxy.scrollTo(current.id, anchor: .center) }
                }
            }
            .defaultFocus($focused, items.first(where: \.isCurrent)?.id)
            .focusSection()
        }
    }
}

/// A 16:9 card with the episode's numeral, "正在播放" on the current one, and its title below.
private struct EpisodeCard: View {
    let item: PlayerEpisodeItem
    let width: CGFloat
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { EpisodeCardLabel(item: item, width: width, isPlaying: isPlaying) }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.coverRadius))
            .accessibilityIdentifier("player.episode.\(item.id)")
    }
}

private struct EpisodeCardLabel: View {
    let item: PlayerEpisodeItem
    let width: CGFloat
    let isPlaying: Bool
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let height = (width * 9 / 16).rounded()
        VStack(alignment: .leading, spacing: 16) {
            RemoteImage(url: item.cover, maxPixel: 720)
                .frame(width: width, height: height)
                .overlay {
                    // Parts share the video's cover: dim it so the numeral carries the card.
                    if item.number.hasPrefix("P") { Color.black.opacity(0.45) }
                }
                .overlay(alignment: .topLeading) {
                    Text(item.number)
                        .font(.system(size: item.number.hasPrefix("P") ? 56 : 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                .overlay(alignment: .topTrailing) { if let badge = item.badge { TagLabel(text: badge).padding(12) } }
                .overlay(alignment: .bottomTrailing) {
                    if item.isCurrent, isPlaying { PlayerNowPlayingBadge().padding(14) }
                    else if item.isCurrent { TagLabel(text: "当前").padding(12) }
                    else if let duration = item.duration { TagLabel(text: duration).padding(12) }
                }
                .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
                .hoverEffect(.highlight)
            Text(item.title)
                .font(.callout)
                .foregroundStyle(isFocused || item.isCurrent ? Color.white : Theme.Palette.restingTitle)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .offset(y: isFocused ? Theme.Metrics.liftOffset(height) : 0)
        }
        .frame(width: width, alignment: .leading)
        .animation(Theme.Motion.quick, value: isFocused)
    }
}

/// 相关推荐: a row of videos; Select plays one in place of the current video.
struct PlayerRelatedTab: View {
    let session: PlaybackSession

    var body: some View {
        PlayerPanelCard {
            if let related = session.detail?.related, !related.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("相关推荐").font(.headline).padding(.horizontal, PlayerPanelMetrics.inset)
                    PlayerVideoRow(cards: Array(related.prefix(20)), width: 402, inset: PlayerPanelMetrics.inset) {
                        session.play(.video(bvid: $0.bvid, page: 1), title: $0.title, cover: $0.cover)
                    }
                }
                .padding(.top, 40)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("player.related")
            }
        }
    }
}

/// A horizontal row of video lockups inside the player.
struct PlayerVideoRow: View {
    let cards: [VideoCard]
    var width: CGFloat = 402
    var inset = Theme.Metrics.safeH
    let select: (VideoCard) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 28) {
                ForEach(cards) { card in
                    VideoLockup(model: LockupModel(card), width: width) { select(card) }
                }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 26)
        }
        .scrollClipDisabled()
        .fixedSize(horizontal: false, vertical: true)
        .focusSection()
    }
}
