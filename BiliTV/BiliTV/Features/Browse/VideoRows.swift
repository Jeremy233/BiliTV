import SwiftUI
import BiliKit

/// One entry of a video's playlist: a part of a multi-part video, or an episode of its 合集.
struct PlaylistItem: Identifiable, Hashable {
    enum Target: Hashable {
        /// 1-based part of the video.
        case page(Int)
        /// Another video (合集 episode, uploader video or related video).
        case video(String)
    }
    let id: String
    let card: VideoCard
    let target: Target
    let isCurrent: Bool
}

extension VideoView {
    /// The parts of a multi-part video, else the episodes of its 合集; empty if neither.
    /// `currentPage`: the part being played (nil on the detail page: no part is "current").
    func playlistItems(currentPage: Int?) -> [PlaylistItem] {
        if let pages, pages.count > 1 {
            return pages.map { p in
                PlaylistItem(id: "p\(p.page)",
                             card: VideoCard(bvid: bvid, title: p.part.isEmpty ? "P\(p.page)" : p.part,
                                             cover: BiliFormat.imageURL(pic), ownerName: "P\(p.page)", ownerMID: 0,
                                             durationText: BiliFormat.duration(p.duration), durationSeconds: p.duration,
                                             viewsText: nil, published: nil),
                             target: .page(p.page), isCurrent: p.page == currentPage)
            }
        }
        if let eps = ugcSeason?.episodes, eps.count > 1 {
            return eps.map { PlaylistItem(id: "e\($0.id)", card: $0.card, target: .video($0.bvid), isCurrent: $0.bvid == bvid) }
        }
        return []
    }

    var playlistTitle: String {
        if let pages, pages.count > 1 { return "分集（\(pages.count)）" }
        if let s = ugcSeason { return "合集 · \(s.title)（\(s.episodes.count)）" }
        return "播放列表"
    }
}

/// What the 播放列表 / UP主最近投稿 / 相关推荐 rows show, for the player and the detail page.
struct VideoRowsContent {
    var bvid = ""
    var playlist: [PlaylistItem] = []
    var playlistTitle = "播放列表"
    var ownerName = ""
    var recent: [VideoCard] = []
    var related: [VideoCard] = []
    /// Still fetching (shows 加载中… instead of 暂无).
    var isLoading = true

    init() {}

    init(info: VideoView?, currentPage: Int?, recent: [VideoCard], related: [VideoCard], isLoading: Bool) {
        guard let info else { self.isLoading = isLoading; return }
        bvid = info.bvid
        playlist = info.playlistItems(currentPage: currentPage)
        playlistTitle = info.playlistTitle
        ownerName = info.owner?.name ?? ""
        self.recent = recent
        self.related = related
        self.isLoading = isLoading
    }

    /// Most cards in the 最近投稿 and 相关推荐 rows (the playlist row shows every entry).
    static let maxCards = 12

    static let playlistPrefix = "p:"
    static let recentPrefix = "u:"
    static let relatedPrefix = "r:"

    struct Entry: Identifiable {
        let id: String
        let card: VideoCard
        let target: PlaylistItem.Target
        var isCurrent = false
    }

    struct Row: Identifiable {
        let id: String
        let title: String
        let entries: [Entry]
    }

    /// 播放列表 (if any), then the uploader's latest videos (if any), then 相关推荐. A video shows in
    /// one row only, and never the one this page is about.
    var rows: [Row] {
        var seen: Set<String> = [bvid]
        func unique(_ cards: [VideoCard], _ prefix: String) -> [Entry] {
            cards.filter { seen.insert($0.bvid).inserted }.prefix(Self.maxCards)
                .map { Entry(id: prefix + $0.bvid, card: $0, target: .video($0.bvid)) }
        }
        var out: [Row] = []
        if !playlist.isEmpty {
            playlist.forEach { seen.insert($0.card.bvid) }
            out.append(Row(id: "playlist", title: playlistTitle,
                           entries: playlist.map { Entry(id: Self.playlistPrefix + $0.id, card: $0.card, target: $0.target, isCurrent: $0.isCurrent) }))
        }
        let recentEntries = unique(recent, Self.recentPrefix)
        if !recentEntries.isEmpty {
            out.append(Row(id: "recent", title: ownerName.isEmpty ? "UP主最近投稿" : "\(ownerName) 的最近投稿", entries: recentEntries))
        }
        out.append(Row(id: "related", title: "相关推荐", entries: unique(related, Self.relatedPrefix)))
        return out
    }

    /// Focus target when the rows appear: the next playlist entry (end screen) or the current one,
    /// else the first card.
    func initialFocus(preferNext: Bool = false) -> String? {
        if let i = playlist.firstIndex(where: \.isCurrent) {
            let j = preferNext && i + 1 < playlist.count ? i + 1 : i
            return Self.playlistPrefix + playlist[j].id
        }
        return rows.lazy.compactMap { $0.entries.first?.id }.first
    }
}

/// Horizontally scrolling rows of 4 visible cards (see `VideoRowsContent.rows`), `rowWidth` wide
/// (the cards grow to fill it); a row pages whole cards and shows a translucent arrow on a side
/// with more cards.
struct VideoCardRows: View {
    let content: VideoRowsContent
    var focus: FocusState<String?>.Binding
    /// Badge on the current playlist entry.
    var currentLabel = "正在播放"
    /// Detail page: other videos open their own detail page instead of calling `onSelect`.
    var navigatesToVideos = false
    /// Width of the rows, including `inset` on each side.
    var rowWidth: CGFloat = VideoCardRows.width
    let onSelect: (PlaylistItem.Target) -> Void

    static let visible = 4
    static let spacing: CGFloat = 40
    /// Room for the focused card's growth inside the clipped rows.
    static let inset: CGFloat = 24
    /// Default `rowWidth` (player overlays): 370-point cards.
    static let width = rowWidth(cardWidth: 370)

    static func rowWidth(cardWidth: CGFloat) -> CGFloat {
        CGFloat(visible) * cardWidth + CGFloat(visible - 1) * spacing + 2 * inset
    }

    static func cardWidth(rowWidth: CGFloat) -> CGFloat {
        (rowWidth - 2 * inset - CGFloat(visible - 1) * spacing) / CGFloat(visible)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(content.rows) { row in
                CardRow(row: row, isLoading: content.isLoading, focus: focus, currentLabel: currentLabel,
                        navigatesToVideos: navigatesToVideos, width: rowWidth, onSelect: onSelect)
            }
        }
        .frame(width: rowWidth, alignment: .leading)
        .focusSection()
    }
}

/// One titled row. Its own view (and scroll state), so scrolling one row never moves another.
private struct CardRow: View {
    let row: VideoRowsContent.Row
    let isLoading: Bool
    var focus: FocusState<String?>.Binding
    let currentLabel: String
    let navigatesToVideos: Bool
    let width: CGFloat
    let onSelect: (PlaylistItem.Target) -> Void

    private var cardWidth: CGFloat { VideoCardRows.cardWidth(rowWidth: width) }

    /// Index of the leftmost card shown. Moves only as far as needed to keep the focused card in
    /// view, and always by whole cards, so the row never shows a sliver of a card.
    @State private var start = 0

    /// `scrollTo` anchor that puts a card's leading edge `inset` in from the row's leading edge.
    private var leadingAnchor: UnitPoint { UnitPoint(x: VideoCardRows.inset / (width - cardWidth), y: 0.5) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.title).font(.callout.bold()).lineLimit(1)
                .padding(.leading, VideoCardRows.inset).padding(.top, 8)
            if row.entries.isEmpty {
                Text(isLoading ? "加载中…" : "暂无").font(.caption).foregroundStyle(.secondary)
                    .frame(height: 300, alignment: .center).padding(.leading, VideoCardRows.inset)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: VideoCardRows.spacing) {
                            ForEach(row.entries) { e in
                                card(e)
                                    .frame(width: cardWidth)
                                    .focused(focus, equals: e.id)
                                    .id(e.id)
                            }
                        }
                        .padding(.horizontal, VideoCardRows.inset)
                        .padding(.vertical, 20)
                    }
                    // Clipped (the insets leave room for the focused card's growth), so cards
                    // scrolled out don't show beside the row. Explicit: the pages around the rows
                    // use scrollClipDisabled(), which would otherwise carry down to here.
                    .scrollClipDisabled(false)
                    .frame(width: width)
                    .clipped()
                    .overlay(alignment: .leading) { arrow("chevron.left", shown: start > 0).offset(x: -Self.arrowOutset) }
                    .overlay(alignment: .trailing) {
                        arrow("chevron.right", shown: start + VideoCardRows.visible < row.entries.count).offset(x: Self.arrowOutset)
                    }
                    .onAppear {
                        guard let i = row.entries.firstIndex(where: \.isCurrent) else { return }
                        start = min(i, max(0, row.entries.count - VideoCardRows.visible))
                        proxy.scrollTo(row.entries[start].id, anchor: leadingAnchor)
                    }
                    .onChange(of: focus.wrappedValue) { _, id in
                        guard let id, let i = row.entries.firstIndex(where: { $0.id == id }) else { return }
                        let s = i < start ? i : (i >= start + VideoCardRows.visible ? i - VideoCardRows.visible + 1 : start)
                        // Also when unchanged: undo the focus engine's own (partial-card) scrolling.
                        start = s
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(row.entries[s].id, anchor: leadingAnchor)
                        }
                    }
                }
                // Up / Down leave the row; Left / Right stay in it.
                .focusSection()
            }
        }
    }

    /// How far the arrows sit outside the row (in the margin beside the first / last card).
    private static let arrowOutset: CGFloat = 40

    private func arrow(_ symbol: String, shown: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 26, weight: .bold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 56, height: 56)
            .background(.black.opacity(0.35), in: Circle())
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: shown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func card(_ e: VideoRowsContent.Entry) -> some View {
        let label = RowCardView(card: e.card, currentLabel: e.isCurrent ? currentLabel : nil)
        if navigatesToVideos, case .video = e.target {
            NavigationLink(value: e.card) { label }.buttonStyle(BiliCardStyle(focusedScale: 1.05))
        } else {
            Button { onSelect(e.target) } label: { label }.buttonStyle(BiliCardStyle(focusedScale: 1.05))
        }
    }
}

/// A compact video card for the rows (shorter than the browse grid's).
struct RowCardView: View {
    let card: VideoCard
    /// Badge text (正在播放 / 当前视频), or nil.
    var currentLabel: String?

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
                    if let currentLabel {
                        Label(currentLabel, systemImage: "play.fill")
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

enum VideoRowsLoader {
    /// The uploader's latest videos (first page of their space), or none.
    static func recent(mid: Int?, interact: any InteractService) async -> [VideoCard] {
        guard let mid, mid > 0 else { return [] }
        return Array(((try? await interact.uploaderVideos(mid: mid, page: 1).cards) ?? []).prefix(20))
    }
}
