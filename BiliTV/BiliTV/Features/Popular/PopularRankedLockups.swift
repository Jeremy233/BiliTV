import SwiftUI
import BiliKit

// 排行榜 and 音乐榜: each lockup with its rank beside it, a large numeral in the type of the page
// (SPEC 3.2) and the colour of secondary text. No accent and no glow: the cover is what lights up.
// Videos rank three to a row, each a numeral and a lockup of the usual width; seasons rank four to
// a row, each a numeral and a poster.

/// One ranked video: a ranking entry, or a chart song shown through the video it links to.
struct PopularRankedVideo: Identifiable {
    let rank: Int
    let card: VideoCard
    /// Replaces the card's title (a song's name).
    var title: String? = nil
    /// Replaces the uploader and play count under the title (a song's singer).
    var meta: String? = nil

    var id: String { card.bvid }

    var model: LockupModel {
        var model = LockupModel(card)
        if let title { model.title = title }
        if let meta {
            model.ownerName = nil
            model.ownerFace = nil
            model.meta = meta
        }
        return model
    }
}

/// How a ranking is laid out: the numeral's column beside artwork of the usual width.
enum PopularRankLayout {
    case videos, posters

    var columns: Int { self == .videos ? 3 : 4 }
    var artworkWidth: CGFloat { self == .videos ? Theme.Metrics.columnWidth(4) : Theme.Metrics.columnWidth(6) }
    var artworkHeight: CGFloat { (self == .videos ? artworkWidth * 9 / 16 : artworkWidth * 1.5).rounded() }
    /// The rest of the column: room for "100" and the air that keeps it clear of lifted artwork.
    var numeralWidth: CGFloat { Theme.Metrics.columnWidth(columns) - artworkWidth }
}

/// The rank, right-aligned in its column with its baseline on the artwork's bottom edge.
struct PopularRankNumeral: View {
    let rank: Int
    let layout: PopularRankLayout

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear.frame(width: layout.numeralWidth, height: layout.artworkHeight)
            Text(String(rank))
                .font(Theme.Typography.heroTitle)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.secondaryText)
                .alignmentGuide(.bottom) { $0[.lastTextBaseline] }
                // Lifted artwork grows about 20pt to the side; the numeral stays clear of it.
                .padding(.trailing, 30)
                // The lockup says its rank ("第 1 名").
                .accessibilityHidden(true)
        }
    }
}

/// A ranking of videos, three to a row.
struct PopularRankedVideoGrid: View {
    let items: [PopularRankedVideo]
    var focus: FocusState<String?>.Binding
    let tracker: FocusTracker<String>
    let play: (PopularRankedVideo) -> Void

    var body: some View {
        LockupGrid(items: items, columns: PopularRankLayout.videos.columns, prefetch: { $0.model.coverURL }) { item in
            HStack(alignment: .top, spacing: 0) {
                PopularRankNumeral(rank: item.rank, layout: .videos)
                VideoLockup(model: item.model, width: PopularRankLayout.videos.artworkWidth) { play(item) }
                    .videoContextMenu(item.card)
                    .onPlayPauseCommand { play(item) }
                    .focused(focus, equals: item.id)
                    .tracksFocus(item.id, in: tracker)
                    .accessibilityValue("第 \(item.rank) 名")
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

/// A ranking of seasons, four to a row; Select opens the season.
struct PopularRankedPosterGrid: View {
    let seasons: [RankedSeason]
    /// 追番 for 番剧 and 国创, 追剧 for 电影, 电视剧, 纪录片 and 综艺.
    var follows = "追番"
    var focus: FocusState<String?>.Binding
    let tracker: FocusTracker<String>
    let open: (RankedSeason) -> Void

    var body: some View {
        LockupGrid(items: seasons, columns: PopularRankLayout.posters.columns, prefetch: { Self.posterURL($0) },
                   prefetchPixels: Self.posterPixels) { season in
            HStack(alignment: .top, spacing: 0) {
                PopularRankNumeral(rank: season.rank, layout: .posters)
                PosterLockup(model: Self.model(season, follows: follows), width: PopularRankLayout.posters.artworkWidth) { open(season) }
                    .focused(focus, equals: Self.focusID(season))
                    .tracksFocus(Self.focusID(season), in: tracker)
                    .accessibilityValue("第 \(season.rank) 名")
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }

    /// What `PosterLockup` decodes its artwork to.
    static let posterPixels = 780

    static func focusID(_ season: RankedSeason) -> String { "season.\(season.seasonID)" }

    /// The poster at the size it is shown, 260 × 390 pt.
    private static func posterURL(_ season: RankedSeason) -> URL? { discoverSizedImage(season.cover, 520, 780) }

    private static func model(_ season: RankedSeason, follows: String) -> PosterModel {
        // "9.4分 · 525.9万追番", or the episode count when the season has no score yet.
        let parts = [season.rating, season.followersText.map { "\($0)\(follows)" }].compactMap { $0 }
        return PosterModel(id: String(season.seasonID), title: season.title, posterURL: posterURL(season),
                           subtitle: parts.isEmpty ? season.episodesText : parts.joined(separator: " · "), badge: season.badge)
    }
}

/// The still skeleton of a ranking, one row of it: empty numeral columns beside placeholder artwork.
struct RankedSkeleton: View {
    let layout: PopularRankLayout

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
            ForEach(0..<layout.columns, id: \.self) { _ in
                HStack(alignment: .top, spacing: 0) {
                    Color.clear.frame(width: layout.numeralWidth, height: 1)
                    SkeletonLockup(width: layout.artworkWidth, aspect: layout == .videos ? 9 / 16 : 1.5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
