import SwiftUI
import BiliKit

// 排行榜 and 音乐榜: lockups with the rank pressed big into the bottom-left corner of the cover
// (SPEC 6.3). The top three stand on a podium row of wider covers, their numerals in the accent
// colour; the rest follow in the usual grid.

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

/// The rank numeral and the shade behind it, drawn over a lockup's artwork.
///
/// Lockups take no custom overlay, so this goes over the lockup from outside, sized to the
/// artwork, and grows with it when the system lifts the focused lockup.
struct PopularRankOverlay: View {
    let rank: Int
    let artwork: CGSize
    let cornerRadius: CGFloat
    let isLifted: Bool

    /// How much tvOS grows lifted artwork (measured: a 410pt cover is 448pt wide when focused).
    static let lift: CGFloat = 1.09

    /// Digits about a third as tall as a cover; on a narrow poster, a quarter of its height.
    private var size: CGFloat { max(artwork.width * 0.27, artwork.height * 0.23).rounded() }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // The dark backing that keeps the numeral readable on bright artwork (SPEC 2).
            RadialGradient(colors: [.black.opacity(0.62), .black.opacity(0)], center: .bottomLeading,
                           startRadius: 0, endRadius: size * 1.9)
            Text(String(rank))
                .font(.system(size: size, weight: .heavy).width(.condensed))
                .italic()
                .monospacedDigit()
                .tracking(-size * 0.03)
                .foregroundStyle(rank <= 3 ? Theme.Palette.accent : Color.white)
                .shadow(color: .black.opacity(0.45), radius: size * 0.08, y: 2)
                .padding(.leading, size * 0.13)
                // The baseline, not the line box, sits a little above the corner.
                .alignmentGuide(.bottom) { $0[.lastTextBaseline] + size * 0.1 }
        }
        .frame(width: artwork.width, height: artwork.height)
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .scaleEffect(isLifted ? Self.lift : 1)
        .animation(Theme.Motion.spring, value: isLifted)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A video lockup with its rank.
struct PopularRankedVideoLockup: View {
    let item: PopularRankedVideo
    let width: CGFloat
    let isLifted: Bool
    let action: () -> Void

    var body: some View {
        VideoLockup(model: item.model, width: width, action: action)
            .overlay(alignment: .topLeading) {
                PopularRankOverlay(rank: item.rank, artwork: CGSize(width: width, height: (width * 9 / 16).rounded()),
                            cornerRadius: Theme.Metrics.coverRadius, isLifted: isLifted)
            }
            .accessibilityValue("第 \(item.rank) 名")
    }
}

/// A poster lockup with its rank, for the anime and film rankings.
struct PopularRankedPosterLockup: View {
    let season: RankedSeason
    let width: CGFloat
    let isLifted: Bool
    let action: () -> Void

    var body: some View {
        PosterLockup(model: PosterModel(id: String(season.seasonID), title: season.title, posterURL: season.cover,
                                        subtitle: subtitle, badge: season.badge),
                     width: width, action: action)
            .overlay(alignment: .topLeading) {
                PopularRankOverlay(rank: season.rank, artwork: CGSize(width: width, height: (width * 1.5).rounded()),
                            cornerRadius: Theme.Metrics.posterRadius, isLifted: isLifted)
            }
            .accessibilityValue("第 \(season.rank) 名")
    }

    /// "9.4分 · 525.9万追番", or the episode count when the season has no score yet.
    private var subtitle: String? {
        let parts = [season.rating, season.followersText.map { "\($0)追番" }].compactMap { $0 }
        return parts.isEmpty ? season.episodesText : parts.joined(separator: " · ")
    }
}

/// A ranking of videos: the top three on a podium of three wide covers, then four columns.
struct PopularRankedVideoGrid: View {
    let items: [PopularRankedVideo]
    var focus: FocusState<String?>.Binding
    let play: (PopularRankedVideo) -> Void

    var body: some View {
        let podium = Array(items.prefix(3)), rest = Array(items.dropFirst(3))
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(podium) { cell($0, width: Theme.Metrics.columnWidth(3)) }
            }
            .focusSection()
            if !rest.isEmpty {
                LockupGrid(items: rest) { cell($0, width: Theme.Metrics.columnWidth(4)) }
            }
        }
    }

    private func cell(_ item: PopularRankedVideo, width: CGFloat) -> some View {
        PopularRankedVideoLockup(item: item, width: width, isLifted: focus.wrappedValue == item.id) { play(item) }
            .videoContextMenu(item.card)
            .focused(focus, equals: item.id)
    }
}
