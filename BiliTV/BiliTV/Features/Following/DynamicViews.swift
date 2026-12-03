import SwiftUI
import BiliKit

// The pieces of 动态: feed lockups for videos and episode updates, the "new posts" dot on an
// uploader's avatar, and the avatar row's skeleton.

extension DynamicItem {
    /// The id focus is bound to: the bvid of a video, `ep<id>` for an episode.
    var focusID: String {
        switch content {
        case let .video(card): card.bvid
        case let .episode(episode): "ep\(episode.episodeID)"
        case let .live(room): "live\(room.roomID)"
        }
    }
}

extension DynamicEpisode {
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
struct EpisodeUpdateLockup: View {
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
        return LockupModel(id: item.focusID, title: title, coverURL: sizedImage(episode.cover, 672, 378),
                           ownerName: season.isEmpty ? nil : name, meta: DynamicTime.spaced(item.publishedText),
                           badge: episode.badge, identifier: "episode.\(episode.episodeID)")
    }
}

/// The accent dot on the avatar of an uploader who posted something new. It sits on the avatar's
/// rim, at one o'clock, and moves out with the avatar when the system lifts it.
struct UpdateDot: View {
    /// The `AvatarLockup` size.
    let avatarSize: CGFloat
    let isLifted: Bool

    /// How much tvOS grows a lifted avatar.
    static let lift: CGFloat = 1.16

    var body: some View {
        let radius = avatarSize / 2
        let along = radius * 0.72 * (isLifted ? Self.lift : 1)
        Circle()
            .fill(Theme.Palette.accent)
            .frame(width: 22, height: 22)
            .overlay { Circle().strokeBorder(.black, lineWidth: 4) }
            // AvatarLockup centres the avatar in a frame 26pt wider than it.
            .position(x: 13 + radius + along, y: radius - along)
            .frame(width: avatarSize + 26, height: avatarSize, alignment: .topLeading)
            .animation(Theme.Motion.spring, value: isLifted)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A row of round placeholders with names, while the avatar shelves load.
struct AvatarRowSkeleton: View {
    let title: String
    var size: CGFloat = 150

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            // Pulses like SkeletonLockup, from the clock (never a repeat-forever animation).
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                HStack(spacing: Theme.Metrics.gutter) {
                    ForEach(0..<8, id: \.self) { _ in
                        VStack(spacing: 22) {
                            Circle().fill(Theme.Palette.placeholder).frame(width: size, height: size)
                            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: size * 0.7, height: 24)
                        }
                        .frame(width: size + 26)
                    }
                }
                .opacity(reduceMotion ? 1 : 0.725 + 0.275 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.9))
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .accessibilityHidden(true)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// An image URL with Bilibili's resize suffix, so a list asks for what it shows. `mock://` art
/// ignores the suffix.
func sizedImage(_ url: URL?, _ width: Int, _ height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}
