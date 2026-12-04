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
        return LockupModel(id: item.followingFocusID, title: title, coverURL: discoverSizedImage(episode.cover, 672, 378),
                           ownerName: season.isEmpty ? nil : name, meta: item.publishedText.discoverNonEmpty?.discoverSpacedNumbers,
                           badge: episode.badge, identifier: "episode.\(episode.episodeID)")
    }
}

/// The accent dot on the avatar of an uploader who posted something new. It sits on the avatar's
/// rim, at one o'clock, and moves out with the avatar when the system lifts it.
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

/// 动态 for someone signed out: what the page will hold, drawn with the page's own signs (a row of
/// people, one live, one with something new), and the QR login as the one action.
struct FollowingSignedOutView: View {
    let message: String

    @Environment(AccountStore.self) private var account: AccountStore?

    var body: some View {
        VStack(spacing: 34) {
            PeopleCluster()
            VStack(spacing: 16) {
                Text("登录后查看动态").font(.title2.weight(.semibold))
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 1240)
                Text("用手机上的哔哩哔哩扫码就能登录，不用在电视上输入密码。")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            Button("扫码登录") { account?.requireLogin() }
                .primaryAction()
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Five overlapping discs: the people the user follows. The middle one is live, the last has
/// posted something new.
private struct PeopleCluster: View {
    private let size: CGFloat = 96

    var body: some View {
        HStack(spacing: -26) {
            ForEach(0..<5, id: \.self) { index in
                disc(index)
                    .overlay(alignment: .topTrailing) {
                        if index == 4 {
                            Circle().fill(Theme.Palette.accent).frame(width: 22, height: 22)
                                .overlay { Circle().strokeBorder(.black, lineWidth: 4) }
                                .offset(x: -6, y: 6)
                        }
                    }
                    .zIndex(index == 2 ? 1 : 0)
            }
        }
        .accessibilityHidden(true)
    }

    private func disc(_ index: Int) -> some View {
        let live = index == 2
        return Circle()
            .fill(LinearGradient(colors: [.white.opacity(0.30 - Double(abs(index - 2)) * 0.05), .white.opacity(0.08)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Image(systemName: "person.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.27)
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(live ? 9 : 0)
            .overlay {
                if live {
                    Circle().strokeBorder(AngularGradient(colors: [Theme.Palette.accent, .orange, Theme.Palette.accent], center: .center),
                                          lineWidth: 5)
                }
            }
            .background(Circle().fill(.black).padding(-4))
            .frame(width: live ? size + 18 : size, height: live ? size + 18 : size)
    }
}

/// A row of round placeholders with names, while the avatar shelves load.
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

/// Round placeholders, each with a bar for the name, in rows. SkeletonLockup only draws 16:9 and
/// 2:3 artwork.
struct DiscoverAvatarSkeleton: View {
    var columns = 8
    var rows = 1
    var size: CGFloat = 150
    /// Width of one cell: an avatar lockup is 26pt wider than its avatar; a grid column may be wider.
    var cellWidth: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Pulses like SkeletonLockup, from the clock (never a repeat-forever animation).
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                ForEach(0..<rows, id: \.self) { _ in
                    HStack(spacing: Theme.Metrics.gutter) {
                        ForEach(0..<columns, id: \.self) { _ in
                            VStack(spacing: 22) {
                                Circle().fill(Theme.Palette.placeholder).frame(width: size, height: size)
                                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: size * 0.7, height: 24)
                            }
                            .frame(width: cellWidth ?? size + 26)
                        }
                    }
                }
            }
            .opacity(reduceMotion ? 1 : 0.725 + 0.275 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.9))
        }
        .accessibilityHidden(true)
    }
}

