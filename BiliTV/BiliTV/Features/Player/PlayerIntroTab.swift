import SwiftUI
import BiliKit

/// 简介: the title, numbers, description, uploader and the actions, for a video or an episode, and
/// the AI summary as a section under them when the video has one (SPEC 6.14).
struct PlayerIntroTab: View {
    let session: PlaybackSession
    /// Down from the tab row lands on the first action, not on the description above it.
    @FocusState private var firstActionFocused: Bool

    var body: some View {
        PlayerPanelCard {
            ScrollView {
                Group {
                    if let season = session.season, let episode = session.currentEpisode {
                        EpisodeIntro(season: season, episode: episode, actions: session.actions, session: session,
                                     firstActionFocused: $firstActionFocused)
                    } else if let detail = session.detail {
                        VStack(alignment: .leading, spacing: 44) {
                            PlayerIntroHeader(detail: detail, watching: session.watching, actions: session.actions)
                            PlayerActionRow(actions: session.actions, aid: detail.aid, shareTitle: detail.title, shareURL: shareURL(detail),
                                            likeFocused: $firstActionFocused)
                            if let summary = session.summary {
                                PlayerSummarySection(summary: summary) { session.seek(to: Double($0)) }
                                    .padding(.top, 12)
                            }
                        }
                    } else {
                        IntroPlaceholder()
                    }
                }
                .padding(PlayerPanelMetrics.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .focusSection()
            .defaultFocus($firstActionFocused, true, priority: .userInitiated)
        }
    }

    private func shareURL(_ detail: VideoDetail) -> String {
        guard case let .video(_, page) = session.target, page > 1 else { return "https://www.bilibili.com/video/\(detail.bvid)/" }
        return "https://www.bilibili.com/video/\(detail.bvid)/?p=\(page)"
    }
}

/// Title, numbers and the description on the left; the uploader on the right.
struct PlayerIntroHeader: View {
    let detail: VideoDetail
    var watching: String? = nil
    let actions: PlayerVideoActions

    var body: some View {
        HStack(alignment: .top, spacing: 64) {
            VStack(alignment: .leading, spacing: 16) {
                Text(detail.title)
                    .font(Theme.Typography.section)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(2)
                PlayerStatLine(detail: detail, watching: watching)
                if !detail.description.isEmpty, detail.description != "-" {
                    PlayerDescription(text: detail.description)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayerUploaderButton(owner: detail.owner, actions: actions)
        }
    }
}

/// "128万 播放 · 8561 弹幕 · 2026年11月21日 · 1000+ 人在看".
struct PlayerStatLine: View {
    let detail: VideoDetail
    var watching: String? = nil

    var body: some View {
        Text(parts.joined(separator: " · "))
            .font(Theme.Typography.meta)
            .monospacedDigit()
            .foregroundStyle(Theme.Palette.secondaryText)
            .lineLimit(1)
    }

    private var parts: [String] {
        var parts = ["\(BiliFormat.count(detail.stats.views)) 播放", "\(BiliFormat.count(detail.stats.danmaku)) 弹幕"]
        if let date = detail.published {
            parts.append(date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        if let watching { parts.append("\(watching) 人在看") }
        if let honour = detail.honours.first { parts.append(honour.text) }
        return parts
    }
}

/// The description: three lines; Select shows all of it, and Select again folds it back.
struct PlayerDescription: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        Button { withAnimation(Theme.Motion.glide) { expanded.toggle() } } label: {
            Text(text)
                .font(.body)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineSpacing(8)
                .lineLimit(expanded ? nil : 3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
        }
        .buttonStyle(PlayerPanelCardStyle(focusedScale: 1.01))
        // The text lines up with the title; its fill reaches out past it when focused.
        .padding(.horizontal, -24)
        .accessibilityIdentifier("player.description")
    }
}

/// The uploader: avatar, name and followers, with the 关注 button. Unfollowing asks first.
struct PlayerUploaderButton: View {
    let owner: VideoOwner
    let actions: PlayerVideoActions
    @State private var confirmUnfollow = false

    var body: some View {
        HStack(spacing: 20) {
            AvatarImage(url: owner.face, size: 80)
            VStack(alignment: .leading, spacing: 6) {
                Text(owner.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(1)
                if owner.followers > 0 {
                    Text("\(BiliFormat.count(owner.followers)) 粉丝")
                        .font(Theme.Typography.meta)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if actions.isFollowingUploader { actions.guarded { confirmUnfollow = true } } else { actions.toggleFollow() }
            } label: {
                Label(actions.isFollowingUploader ? "已关注" : "关注",
                      systemImage: actions.isFollowingUploader ? "checkmark" : "plus")
            }
            .buttonStyle(PlayerPanelButtonStyle(height: 64))
            .accessibilityIdentifier("player.uploader")
        }
        .frame(width: 520)
        .confirmationDialog("不再关注 \(owner.name)？", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("取消关注", role: .destructive) { actions.toggleFollow() }
            Button("再想想", role: .cancel) {}
        }
    }
}

/// 点赞 · 投币 · 收藏 · 稍后再看 · 分享. Holding Select on 点赞 runs the ring around the first three
/// buttons; when it closes, all three turn on at once (一键三连). The folder picker and the share
/// code open from here, so focus comes back to the button that opened them.
struct PlayerActionRow: View {
    let actions: PlayerVideoActions
    let aid: Int
    let shareTitle: String
    let shareURL: String
    /// Bound to 点赞's focus, for a screen that starts focus there.
    var likeFocused: FocusState<Bool>.Binding? = nil

    @Environment(AccountStore.self) private var account
    @State private var ringStart: Date?
    @State private var holdTask: Task<Void, Never>?
    /// The press reached the ring: its release must not also toggle the like.
    @State private var heldLong = false
    @State private var confirmCoins = false
    @State private var sheet: ActionSheet?

    private enum ActionSheet: String, Identifiable {
        case favourite, share
        var id: String { rawValue }
    }

    /// `.focused(binding)` when there is a binding.
    private struct OptionalFocus: ViewModifier {
        let binding: FocusState<Bool>.Binding?
        func body(content: Content) -> some View {
            if let binding { content.focused(binding) } else { content }
        }
    }

    /// The ring starts after this long and closes `PlayerTripleRing.duration` later.
    static let ringDelay = Duration.milliseconds(240)

    var body: some View {
        HStack(spacing: 24) {
            Button {
                if heldLong { heldLong = false } else { actions.toggleLike() }
            } label: {
                Label(likeTitle, systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .buttonStyle(PlayerPanelButtonStyle(ringStart: ringStart, onPress: pressChanged))
            .modifier(OptionalFocus(binding: likeFocused))
            .accessibilityIdentifier("player.like")

            Button {
                actions.guarded {
                    if actions.coinsLeft == 0 {
                        ToastCenter.shared.show("这个视频已经投过 2 个硬币了", systemImage: "info.circle")
                    } else if let coins = account.details?.coins, coins < 1 {
                        ToastCenter.shared.show("硬币不够了", systemImage: "info.circle")
                    } else {
                        confirmCoins = true
                    }
                }
            } label: {
                Label(actions.relation.coin > 0 ? "已投 \(actions.relation.coin) 币" : "投币",
                      systemImage: actions.relation.coin > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle")
            }
            .buttonStyle(PlayerPanelButtonStyle(ringStart: ringStart))
            .accessibilityIdentifier("player.coin")
            .confirmationDialog("投币", isPresented: $confirmCoins, titleVisibility: .visible) {
                Button("投 1 个硬币") { actions.coin(1) }
                if actions.coinsLeft >= 2, account.details.map({ $0.coins >= 2 }) ?? true { Button("投 2 个硬币") { actions.coin(2) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text(coinMessage)
            }

            Button {
                actions.guarded { sheet = .favourite }
            } label: {
                Label(actions.relation.favorite ? "已收藏" : "收藏", systemImage: actions.relation.favorite ? "star.fill" : "star")
            }
            .buttonStyle(PlayerPanelButtonStyle(ringStart: ringStart))
            .accessibilityIdentifier("player.favorite")

            Button { actions.addToWatchLater() } label: { Label("稍后再看", systemImage: "text.badge.plus") }
                .buttonStyle(PlayerPanelButtonStyle())
                .accessibilityIdentifier("player.watchLater")

            Button { sheet = .share } label: { Label("分享", systemImage: "qrcode") }
                .buttonStyle(PlayerPanelButtonStyle())
                .accessibilityIdentifier("player.share")
        }
        .focusSection()
        .fullScreenCover(item: $sheet) { sheet in
            switch sheet {
            case .favourite: FavFolderSheet(aid: aid) { actions.favouriteChanged($0) }
            case .share: ShareSheet(title: shareTitle, url: shareURL)
            }
        }
    }

    private var likeTitle: String {
        let count = actions.likes.map(BiliFormat.count)
        return [actions.relation.like ? "已点赞" : "点赞", count].compactMap { $0 }.joined(separator: " ")
    }

    private var coinMessage: String {
        let balance = account.details.map { "你现在有 \(BiliFormat.coinCount($0.coins)) 个硬币。" } ?? ""
        return balance + "投出后不能撤回。"
    }

    private func pressChanged(_ pressed: Bool) {
        holdTask?.cancel()
        guard pressed else { ringStart = nil; return }
        heldLong = false
        holdTask = Task {
            try? await Task.sleep(for: Self.ringDelay)
            guard !Task.isCancelled else { return }
            heldLong = true
            ringStart = Date()
            try? await Task.sleep(for: .seconds(PlayerTripleRing.duration + 0.02))
            guard !Task.isCancelled else { return }
            ringStart = nil
            actions.triple()
        }
    }
}

extension BiliFormat {
    /// 硬币 may have one decimal: 128 → "128", 12.5 → "12.5".
    fileprivate static func coinCount(_ coins: Double) -> String {
        coins == coins.rounded() ? String(Int(coins)) : String(format: "%.1f", coins)
    }
}

/// 简介 for an episode: the season, the episode, the numbers, the synopsis; 追番, 点赞, 分享.
private struct EpisodeIntro: View {
    let season: PGCSeason
    let episode: PGCEpisode
    let actions: PlayerVideoActions
    let session: PlaybackSession
    let firstActionFocused: FocusState<Bool>.Binding
    @State private var sharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            HStack(alignment: .top, spacing: 64) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(season.title)
                        .font(Theme.Typography.section)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(2)
                    Text(statLine)
                        .font(Theme.Typography.meta)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(1)
                    if !season.synopsis.isEmpty {
                        PlayerDescription(text: season.synopsis)
                            .padding(.top, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RemoteImage(url: season.cover, maxPixel: 360)
                    .frame(width: 180, height: 240)
                    .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            }
            HStack(spacing: 24) {
                Button { session.toggleSeasonFollow() } label: {
                    Label(session.seasonFollowed ? "已追番" : "追番", systemImage: session.seasonFollowed ? "heart.fill" : "heart")
                }
                .buttonStyle(PlayerPanelButtonStyle())
                .focused(firstActionFocused)
                .accessibilityIdentifier("player.follow")
                Button { actions.toggleLike() } label: {
                    Label(actions.relation.like ? "已点赞" : "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .buttonStyle(PlayerPanelButtonStyle())
                .accessibilityIdentifier("player.like")
                Button { sharing = true } label: { Label("分享", systemImage: "qrcode") }
                    .buttonStyle(PlayerPanelButtonStyle())
                    .accessibilityIdentifier("player.share")
            }
            .focusSection()
            .fullScreenCover(isPresented: $sharing) {
                ShareSheet(title: "\(season.title) \(episode.displayTitle)", url: "https://www.bilibili.com/bangumi/play/ep\(episode.id)")
            }
        }
    }

    private var statLine: String {
        var parts = [episode.displayTitle]
        if let rating = season.rating { parts.append(String(format: "%.1f 分", rating)) }
        if let follow = season.stats.followText { parts.append(follow) }
        if let update = season.updateText { parts.append(update) }
        return parts.joined(separator: " · ")
    }
}

/// The shape of the intro while the detail loads: still, as every placeholder (SPEC 3.5).
private struct IntroPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            RoundedRectangle(cornerRadius: 10).fill(Theme.Palette.placeholder).frame(width: 860, height: 44)
            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 460, height: 28)
            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 1080, height: 110).padding(.top, 8)
            HStack(spacing: 24) {
                ForEach(0..<5, id: \.self) { _ in Capsule().fill(Theme.Palette.placeholder).frame(width: 180, height: 72) }
            }
            .padding(.top, 24)
        }
        .accessibilityHidden(true)
    }
}
