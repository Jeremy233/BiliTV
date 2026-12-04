import SwiftUI
import BiliKit

/// One entry of the player's playlist: a part of a multi-part video, or an episode of its 合集.
struct PlaylistItem: Identifiable, Hashable {
    enum Target: Hashable {
        /// 1-based part of the playing video.
        case page(Int)
        /// Another video (合集 episode or related video).
        case video(String)
    }
    let id: String
    let card: VideoCard
    let target: Target
    let isCurrent: Bool
}

// MARK: - Down panel

/// Shown with Down while the transport bar is up: page 1 = 简介 · 评论, Right slides to page 2 =
/// the playlist row (if any) over the 相关推荐 row. See-through, so the video keeps playing behind.
/// Each page peeks in from the side of the other, so the focus engine can always reach it.
struct PlayerPanelView: View {
    @ObservedObject var session: PlayerSession
    let initialPage: PlayerSession.Overlay.Page
    let onClose: () -> Void

    @FocusState private var cardFocus: String?
    @FocusState private var descFocused: Bool

    private static let infoWidth: CGFloat = 1100
    private static let gap: CGFloat = 60
    /// How much of page 1 stays on screen while page 2 is showing.
    private static let infoPeek: CGFloat = 140

    private var onList: Bool { cardFocus != nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Darkened, not blurred: the video stays watchable behind the text.
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.62)], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea()

            // Wider than the screen: as an overlay it can't widen (and so re-centre) the panel.
            Color.clear.overlay(alignment: .topLeading) {
            HStack(alignment: .top, spacing: Self.gap) {
                infoPage
                    .frame(width: Self.infoWidth)
                    .opacity(onList ? 0.35 : 1)
                PlayerCardRows(session: session, focus: $cardFocus)
                    .frame(width: PlayerCardRows.width)
                    .opacity(onList ? 1 : 0.6)
            }
            .offset(x: onList ? -(Self.infoWidth + Self.gap - Self.infoPeek) : 0)
            .animation(.easeOut(duration: 0.3), value: onList)
            }
        }
        .onExitCommand(perform: onClose)
        .onPlayPauseCommand { session.togglePause() }
        .onChange(of: cardFocus) { old, new in
            // Coming over from 简介 · 评论: start on the playing playlist entry, not whichever
            // related card happened to be closest.
            guard old == nil, let new, !new.hasPrefix(PlayerCardRows.playlistPrefix),
                  let current = session.playlist.first(where: \.isCurrent) ?? session.playlist.first else { return }
            cardFocus = PlayerCardRows.playlistPrefix + current.id
        }
        .task {
            // Let the transport bar go away first, then take focus from AVKit.
            try? await Task.sleep(for: .milliseconds(150))
            if initialPage == .list { cardFocus = PlayerCardRows.initialFocus(session) } else { descFocused = true }
        }
    }

    private var infoPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(session.info?.title ?? "").font(.title3.bold()).lineLimit(2)
                    Text(statsLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                let desc = session.info?.desc.flatMap { $0 == "-" ? nil : $0 } ?? ""
                DescriptionCard(text: desc.isEmpty ? "这个视频没有简介" : desc)
                    .focused($descFocused)
                if let aid = session.info?.aid {
                    CommentsSection(aid: aid).id(aid)
                } else {
                    ProgressView()
                }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private var statsLine: String {
        guard let info = session.info else { return "" }
        var parts: [String] = []
        if let o = info.owner?.name { parts.append(o) }
        if let v = info.stat?.view { parts.append("\(BiliFormat.count(v)) 播放") }
        if let d = info.stat?.danmaku { parts.append("\(BiliFormat.count(d)) 弹幕") }
        if let ts = info.pubdate {
            parts.append(Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        parts.append("→ 播放列表 · 相关推荐")
        return parts.joined(separator: " · ")
    }
}

// MARK: - End screen

/// When the video ends (no 循环播放, no next part to auto-play): replay, the playlist, related.
struct PlayerEndView: View {
    @ObservedObject var session: PlayerSession
    let onLeave: () -> Void

    @FocusState private var cardFocus: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 32) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("播放结束").font(.caption.bold()).foregroundStyle(.secondary)
                        Text(session.info?.title ?? "").font(.headline).lineLimit(1)
                    }
                    Spacer()
                    Button { session.replay() } label: { Label("重播", systemImage: "arrow.counterclockwise") }
                    Button(action: onLeave) { Label("返回", systemImage: "chevron.backward") }
                }
                .font(.callout)
                .padding(.horizontal, PlayerCardRows.inset)
                PlayerCardRows(session: session, focus: $cardFocus)
            }
            .frame(width: PlayerCardRows.width)
            .frame(maxWidth: .infinity)
        }
        .onExitCommand(perform: onLeave)
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            cardFocus = PlayerCardRows.initialFocus(session, preferNext: true)
        }
    }
}

// MARK: - Card rows

/// Two horizontally scrolling rows of 4 visible cards: playlist over 相关推荐, or (no playlist)
/// two rows of 相关推荐. Pressing a card plays it in place of the current video.
struct PlayerCardRows: View {
    @ObservedObject var session: PlayerSession
    var focus: FocusState<String?>.Binding

    static let cardWidth: CGFloat = 370
    static let spacing: CGFloat = 40
    /// Room for the focused card's growth inside the clipped rows.
    static let inset: CGFloat = 24
    static let width = 4 * cardWidth + 3 * spacing + 2 * inset
    static let playlistPrefix = "p:"
    static let relatedPrefix = "r:"

    /// Focus target when the rows appear: the next playlist entry (end screen) or the playing one,
    /// else the first related video.
    static func initialFocus(_ session: PlayerSession, preferNext: Bool = false) -> String? {
        let list = session.playlist
        if let i = list.firstIndex(where: \.isCurrent) {
            let j = preferNext && i + 1 < list.count ? i + 1 : i
            return playlistPrefix + list[j].id
        }
        if let first = list.first { return playlistPrefix + first.id }
        return session.related.first.map { relatedPrefix + $0.bvid }
    }

    var body: some View {
        let playlist = session.playlist
        let related = session.related
        VStack(alignment: .leading, spacing: 4) {
            if !playlist.isEmpty {
                row(session.playlistTitle,
                    playlist.map { Entry(id: Self.playlistPrefix + $0.id, card: $0.card, target: $0.target, isCurrent: $0.isCurrent) })
                row("相关推荐", entries(related))
            } else {
                // No playlist: both rows are 相关推荐.
                let half = (related.count + 1) / 2
                row("相关推荐", entries(Array(related.prefix(half))))
                row("更多推荐", entries(Array(related.dropFirst(half))))
            }
        }
        .focusSection()
    }

    private struct Entry: Identifiable {
        let id: String
        let card: VideoCard
        let target: PlaylistItem.Target
        var isCurrent = false
    }

    private func entries(_ cards: [VideoCard]) -> [Entry] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.bvid).inserted }
            .map { Entry(id: Self.relatedPrefix + $0.bvid, card: $0, target: .video($0.bvid)) }
    }

    @ViewBuilder
    private func row(_ title: String, _ items: [Entry]) -> some View {
        Text(title).font(.callout.bold()).padding(.leading, Self.inset).padding(.top, 8)
        if items.isEmpty {
            Text(session.info == nil ? "加载中…" : "暂无").font(.caption).foregroundStyle(.secondary)
                .frame(height: 300, alignment: .center).padding(.leading, Self.inset)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Self.spacing) {
                        ForEach(items) { e in
                            Button { session.play(e.target) } label: { PlayerCardView(card: e.card, isCurrent: e.isCurrent) }
                                .buttonStyle(BiliCardStyle(focusedScale: 1.05))
                                .frame(width: Self.cardWidth)
                                .focused(focus, equals: e.id)
                                .id(e.id)
                        }
                    }
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 20)
                }
                .onAppear {
                    if let current = items.first(where: \.isCurrent) { proxy.scrollTo(current.id, anchor: .leading) }
                }
            }
        }
    }
}

/// A compact video card for the player's rows (shorter than the browse grid's).
struct PlayerCardView: View {
    let card: VideoCard
    var isCurrent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CoverImage(url: card.coverURL(width: 480, height: 270))
                .overlay(alignment: .bottomTrailing) {
                    if let d = card.durationText {
                        Text(d)
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.white)
                            .padding(10)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isCurrent {
                        Label("正在播放", systemImage: "play.fill")
                            .font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.pink, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.white)
                            .padding(10)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.caption)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private var subtitle: String {
        var parts = [card.ownerName]
        if let v = card.viewsText { parts.append("\(v) 播放") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
