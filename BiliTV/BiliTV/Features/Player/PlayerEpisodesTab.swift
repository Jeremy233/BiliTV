import SwiftUI
import BiliKit

/// One entry of the 选集 row: a part, a 合集 video or an episode.
struct PlayerEpisodeItem: Identifiable, Hashable {
    let id: String
    let target: PlaybackTarget
    /// "P2" for a part, the episode's number otherwise.
    let number: String
    /// The caption: the part's or the video's title, "第1话 启航" for an episode.
    let title: String
    let cover: URL?
    let duration: String?
    /// 会员, 预告, 受限 …: a neutral tag on the cover.
    let badge: String?
    var isCurrent = false

    /// The lockup of the item. The parts of a video share its cover, so a part carries its number
    /// on it; the one playing says so.
    func lockup(isPlaying: Bool) -> LockupModel {
        let tag = isCurrent ? (isPlaying ? "正在播放" : "当前") : badge ?? (number.hasPrefix("P") ? number : nil)
        return LockupModel(id: id, title: title, coverURL: cover, durationText: duration, badge: tag,
                           identifier: "player.episode.\(id)")
    }
}

extension PlaybackSession {
    /// The 选集 row: the season's episodes, the 合集, or the parts; with a title and a note.
    var episodeList: (title: String, note: String, items: [PlayerEpisodeItem])? {
        switch target {
        case let .episode(epID):
            guard let season, season.episodes.count > 1 else { return nil }
            let items = season.episodes.enumerated().map { i, e in
                PlayerEpisodeItem(id: "ep\(e.id)", target: .episode(epID: e.id), number: e.title.isEmpty ? "\(i + 1)" : e.title,
                            title: e.displayTitle, cover: e.cover,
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
                PlayerEpisodeRow(title: list.title, note: list.note, items: list.items, cardWidth: PlayerPanelMetrics.lockupWidth,
                                 inset: PlayerPanelMetrics.inset) {
                    session.play($0.target, title: $0.title, cover: $0.cover)
                }
                .padding(.vertical, PlayerPanelMetrics.inset)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("player.episodes")
            }
        }
    }
}

/// A titled row of episode lockups that scrolls to the current one and starts focus there.
struct PlayerEpisodeRow: View {
    let title: String
    let note: String
    let items: [PlayerEpisodeItem]
    var cardWidth: CGFloat = Theme.Metrics.columnWidth(4)
    /// Side inset of the title and the first lockup: the safe area on a screen, less inside a panel.
    var inset = Theme.Metrics.safeH
    /// Whether the current item is playing (the player) or only the one on screen (the detail page).
    var isPlaying = true
    let select: (PlayerEpisodeItem) -> Void

    /// Down into the row lands on the current item (SPEC 6.14). Only a focus state steers a move
    /// of the user's like that (a default in a focus scope does not), and holding one runs this
    /// body again on every move of focus: the lockups are equatable, so none of them redraws.
    @FocusState private var focused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title, note: note)
                .padding(.horizontal, inset)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    // Built whole up to two dozen, so every cover loads before it scrolls into view
                    // (as `Shelf`); a long season stays lazy.
                    if items.count <= 24 {
                        HStack(alignment: .top, spacing: Theme.Metrics.gutter) { lockups }
                            .padding(.horizontal, inset)
                    } else {
                        LazyHStack(alignment: .top, spacing: Theme.Metrics.gutter) { lockups }
                            .padding(.horizontal, inset)
                    }
                }
                .scrollClipDisabled()
                .onAppear {
                    // Into the middle: an item near the start stays where it is, at the inset.
                    if let current = items.first(where: \.isCurrent) { proxy.scrollTo(current.id, anchor: .center) }
                }
            }
            .defaultFocus($focused, items.first(where: \.isCurrent)?.id, priority: .userInitiated)
            .focusSection()
        }
    }

    private var lockups: some View {
        ForEach(items) { item in
            EpisodeLockup(item: item, width: cardWidth, isPlaying: isPlaying, select: select)
                .equatable()
                .focused($focused, equals: item.id)
                .id(item.id)
        }
    }
}

/// One item of the row, redrawn only when what it shows changes: SwiftUI cannot compare the
/// closure a lockup holds, so without this every lockup would redraw whenever the row does.
private struct EpisodeLockup: View, Equatable {
    let item: PlayerEpisodeItem
    let width: CGFloat
    let isPlaying: Bool
    let select: (PlayerEpisodeItem) -> Void

    var body: some View {
        VideoLockup(model: item.lockup(isPlaying: isPlaying), width: width) { select(item) }
    }

    static func == (a: EpisodeLockup, b: EpisodeLockup) -> Bool {
        a.item == b.item && a.width == b.width && a.isPlaying == b.isPlaying
    }
}

/// 推荐: a row of related videos; Select plays one in place of the current video.
struct PlayerRelatedTab: View {
    let session: PlaybackSession

    var body: some View {
        PlayerPanelCard {
            if let related = session.detail?.related, !related.isEmpty {
                PlayerVideoRow(cards: Array(related.prefix(20)), width: PlayerPanelMetrics.lockupWidth, inset: PlayerPanelMetrics.inset) {
                    session.play(.video(bvid: $0.bvid, page: 1), title: $0.title, cover: $0.cover)
                }
                .padding(.vertical, PlayerPanelMetrics.inset)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("player.related")
            }
        }
    }
}

/// A horizontal row of video lockups inside the player: two dozen at most.
struct PlayerVideoRow: View {
    let cards: [VideoCard]
    var width: CGFloat = Theme.Metrics.columnWidth(4)
    var inset = Theme.Metrics.safeH
    let select: (VideoCard) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            // A short row, built whole so its covers load ahead (as `Shelf`).
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(cards) { card in
                    VideoLockup(model: LockupModel(card), width: width) { select(card) }
                }
            }
            .padding(.horizontal, inset)
        }
        .scrollClipDisabled()
        .focusSection()
    }
}
