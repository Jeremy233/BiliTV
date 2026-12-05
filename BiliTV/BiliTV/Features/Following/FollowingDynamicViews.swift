import SwiftUI
import BiliKit

// The pieces of 动态: feed lockups for videos and episode updates, the "new posts" dot on an
// uploader's avatar, and the avatar row's skeleton.

extension DynamicItem {
    /// The id focus is bound to: the bvid of a video, `ep<id>` for an episode.
    var followingFocusID: String {
        switch content {
        case let .video(card): card.bvid
        case let .episode(episode): "ep\(episode.episodeID)"
        case let .live(room): "live\(room.roomID)"
        }
    }

    /// The cover its lockup shows, at the size it asks for, so the grid can load it ahead.
    var followingCoverURL: URL? {
        switch content {
        case let .video(card): LockupModel(card).coverURL
        case let .episode(episode): discoverSizedImage(episode.cover, 672, 378)
        case .live: nil
        }
    }
}

fileprivate extension DynamicEpisode {
    /// "第 12 话" and "归途" from a feed title such as "第12话 归途"; a title without the episode
    /// number is all name.
    var parts: (number: String?, name: String?) {
        let pattern = #/^\s*第\s*([0-9.]+)\s*([话集期])\s*[:：·-]?\s*(.*)$/#
        if let match = title.wholeMatch(of: pattern) {
            let name = match.3.trimmingCharacters(in: .whitespaces)
            return ("第 \(match.1) \(match.2)", name.isEmpty ? nil : name)
        }
        let name = title.trimmingCharacters(in: .whitespaces)
        return (nil, name.isEmpty ? nil : name)
    }
}

/// A new episode of a followed season: a 16:9 lockup titled "剧名 第 N 话" that plays the episode.
/// Its menu opens the season.
struct FollowingEpisodeLockup: View {
    let item: DynamicItem
    let episode: DynamicEpisode
    let play: () -> Void

    @Environment(Navigator.self) private var navigator: Navigator?

    var body: some View {
        VideoLockup(model: model, action: play)
            .onPlayPauseCommand(perform: play)
            .contextMenu {
                Button("查看剧集", systemImage: "info.circle") { navigator?.push(.season(.season(episode.seasonID))) }
                    .accessibilityIdentifier("menu.season")
            }
    }

    private var model: LockupModel {
        let (number, name) = episode.parts
        let season = item.authorName
        let title = switch (season.isEmpty, number) {
        case (false, let number?): "\(season) \(number)"
        case (false, nil): season
        case (true, _): [number, name].compactMap { $0 }.joined(separator: " ")
        }
        return LockupModel(id: item.followingFocusID, title: title, coverURL: item.followingCoverURL,
                           ownerName: season.isEmpty ? nil : name, meta: item.publishedText.discoverNonEmpty?.discoverSpacedNumbers,
                           badge: episode.badge, identifier: "episode.\(episode.episodeID)")
    }
}

/// An uploader in the row of 动态: the avatar, with the dot when they posted something new. The view
/// keeps whether its avatar is lifted itself, from the avatar's own focus report, so the dot can move
/// out with it while the page reads no focus at all.
struct FollowingUploaderLockup: View {
    let uploader: FollowedUploader
    let open: () -> Void

    @State private var isLifted = false

    var body: some View {
        AvatarLockup(model: AvatarModel(id: String(uploader.mid), name: uploader.name,
                                        avatarURL: discoverSizedImage(uploader.face, 300, 300)), action: open)
            .onFocusReport { isLifted = $0 }
            .overlay(alignment: .topLeading) {
                if uploader.hasUpdate { FollowingUpdateDot(avatarSize: 150, isLifted: isLifted) }
            }
    }
}

/// The dot on the avatar of an uploader who posted something new: white, ringed in black so it
/// reads on any picture, on the avatar's rim at one o'clock. It moves out with the avatar when the
/// system lifts it, with the caption's timing, so the lifted avatar never covers it.
struct FollowingUpdateDot: View {
    /// The `AvatarLockup` size.
    let avatarSize: CGFloat
    let isLifted: Bool

    /// How much tvOS grows a lifted avatar (measured: a 150pt avatar is 190pt wide when focused).
    static let lift: CGFloat = 1.26

    var body: some View {
        let radius = avatarSize / 2
        let along = radius * 0.72 * (isLifted ? Self.lift : 1)
        Circle()
            .fill(Theme.Palette.primaryText)
            .frame(width: 22, height: 22)
            .overlay { Circle().strokeBorder(.black, lineWidth: 4) }
            // AvatarLockup centres the avatar in a frame 26pt wider than it.
            .position(x: 13 + radius + along, y: radius - along)
            .frame(width: avatarSize + 26, height: avatarSize, alignment: .topLeading)
            .animation(Theme.Motion.focus, value: isLifted)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A shelf title over a row of still round placeholders, while the avatar rows load.
struct FollowingAvatarRowSkeleton: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            DiscoverAvatarSkeleton()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}
