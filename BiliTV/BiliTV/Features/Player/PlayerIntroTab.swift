import SwiftUI
import BiliKit

/// 简介: the title and numbers, the uploader, the actions, then the description and, when the video
/// has one, the AI summary as a section (SPEC 6.14). The uploader and the actions come before the
/// description: Down from the tab row lands on the uploader, Down again on 点赞, and the text that
/// goes on below them is reached by going on down.
struct PlayerIntroTab: View {
    let session: PlaybackSession

    var body: some View {
        PlayerPanelCard {
            PlayerPanelScroll {
                Group {
                    if let season = session.season, let episode = session.currentEpisode {
                        EpisodeIntro(season: season, episode: episode, actions: session.actions, session: session)
                    } else if let detail = session.detail {
                        VStack(alignment: .leading, spacing: 40) {
                            PlayerIntroHeader(detail: detail, watching: session.watching)
                            PlayerUploaderRow(owner: detail.owner, actions: session.actions) { session.openUploader(detail.owner) }
                            PlayerActionRow(actions: session.actions, aid: detail.aid, shareTitle: detail.title, shareURL: shareURL(detail))
                            if !detail.description.isEmpty, detail.description != "-" {
                                PlayerDescription(text: detail.description)
                            }
                            if let summary = session.summary {
                                PlayerSummarySection(summary: summary) { session.seek(to: Double($0)) }
                                    .padding(.top, 16)
                            }
                        }
                    } else {
                        IntroPlaceholder()
                    }
                }
                .padding(PlayerPanelMetrics.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func shareURL(_ detail: VideoDetail) -> String {
        guard case let .video(_, page) = session.target, page > 1 else { return "https://www.bilibili.com/video/\(detail.bvid)/" }
        return "https://www.bilibili.com/video/\(detail.bvid)/?p=\(page)"
    }
}

/// Title and numbers.
struct PlayerIntroHeader: View {
    let detail: VideoDetail
    var watching: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(detail.title)
                .font(Theme.Typography.section)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(2)
            PlayerStatLine(detail: detail, watching: watching)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                .frame(maxWidth: PlayerPanelMetrics.readingWidth, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
        }
        .buttonStyle(PlayerPanelCardStyle(focusedScale: 1.01))
        // The text lines up with the title; its fill reaches out past it when focused.
        .padding(.horizontal, -24)
        .accessibilityIdentifier("player.description")
    }
}

/// The uploader, in a row of its own over the actions. The avatar with the name and followers is a
/// button that leaves the player for the uploader's page; 关注 beside it follows at once.
/// Unfollowing asks first.
struct PlayerUploaderRow: View {
    let owner: VideoOwner
    let actions: PlayerVideoActions
    /// Leaves the player for the uploader's page.
    let open: () -> Void
    @Environment(AccountStore.self) private var account
    @State private var confirmUnfollow = false
    @State private var showsLogin = false

    var body: some View {
        HStack(spacing: 24) {
            Button(action: open) { PlayerUploaderLabel(owner: owner) }
                .buttonStyle(PlayerPanelButtonStyle(height: 88))
                .disabled(owner.mid <= 0)
                .accessibilityIdentifier("player.uploader")
            Button {
                if !account.isLoggedIn { showsLogin = true }
                else if actions.isFollowingUploader { confirmUnfollow = true } else { actions.toggleFollow() }
            } label: {
                Label(actions.isFollowingUploader ? "已关注" : "关注",
                      systemImage: actions.isFollowingUploader ? "checkmark" : "plus")
            }
            .buttonStyle(PlayerPanelButtonStyle())
            .accessibilityIdentifier("player.followUploader")
        }
        .focusSection()
        .confirmationDialog("不再关注 \(owner.name)？", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("取消关注", role: .destructive) { actions.toggleFollow() }
            Button("再想想", role: .cancel) {}
        }
        .playerLogin(isPresented: $showsLogin)
    }
}

/// Avatar, name and followers in the uploader's button, with a chevron: it opens a page.
private struct PlayerUploaderLabel: View {
    let owner: VideoOwner
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(spacing: 18) {
            AvatarImage(url: owner.face, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(owner.name)
                    .font(.body.weight(.semibold))
                if owner.followers > 0 {
                    Text("\(BiliFormat.count(owner.followers)) 粉丝")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(quiet)
                }
            }
            Image(systemName: "chevron.right")
                .font(Theme.Typography.meta.weight(.semibold))
                .foregroundStyle(quiet)
                .padding(.leading, 6)
        }
        // The avatar sits in the round end of the capsule.
        .padding(.leading, -20)
        .padding(.trailing, -4)
    }

    private var quiet: Color { isFocused ? PlayerPanelPalette.ink.opacity(0.6) : Theme.Palette.secondaryText }
}

/// 点赞 · 投币 · 收藏 · 稍后再看 · 分享. Holding Select on 点赞 runs the ring around the first three
/// buttons; when it closes, all three turn on at once (一键三连). The folder picker and the share
/// code open from here, so focus comes back to the button that opened them.
struct PlayerActionRow: View {
    let actions: PlayerVideoActions
    let aid: Int
    let shareTitle: String
    let shareURL: String

    @Environment(AccountStore.self) private var account
    @State private var showsLogin = false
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

    /// The ring starts after this long and closes `PlayerTripleRing.duration` later.
    static let ringDelay = Duration.milliseconds(240)

    var body: some View {
        HStack(spacing: 24) {
            Button {
                if heldLong { heldLong = false } else { signedIn { actions.toggleLike() } }
            } label: {
                Label(likeTitle, systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .buttonStyle(PlayerPanelButtonStyle(ringStart: ringStart, onPress: pressChanged))
            .accessibilityIdentifier("player.like")

            Button {
                signedIn {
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
                signedIn { sheet = .favourite }
            } label: {
                Label(actions.relation.favorite ? "已收藏" : "收藏", systemImage: actions.relation.favorite ? "star.fill" : "star")
            }
            .buttonStyle(PlayerPanelButtonStyle(ringStart: ringStart))
            .accessibilityIdentifier("player.favorite")

            Button { signedIn { actions.addToWatchLater() } } label: { Label("稍后再看", systemImage: "text.badge.plus") }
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
        .playerLogin(isPresented: $showsLogin)
    }

    /// Runs an action that needs an account, or opens the QR login over this row, so focus comes
    /// back to the button when it closes.
    private func signedIn(_ action: () -> Void) {
        if account.isLoggedIn { action() } else { showsLogin = true }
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
        // Signed out, the press is a plain 点赞, which asks for the login.
        guard pressed, account.isLoggedIn else { ringStart = nil; return }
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

/// 简介 for an episode: the season, the episode and the numbers, 追番 · 点赞 · 分享 under them, then
/// the synopsis; the season's poster on the right.
private struct EpisodeIntro: View {
    let season: PGCSeason
    let episode: PGCEpisode
    let actions: PlayerVideoActions
    let session: PlaybackSession
    @Environment(AccountStore.self) private var account
    @State private var sharing = false
    @State private var showsLogin = false

    var body: some View {
        HStack(alignment: .top, spacing: 64) {
            VStack(alignment: .leading, spacing: 40) {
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
                }
                HStack(spacing: 24) {
                    Button { signedIn { session.toggleSeasonFollow() } } label: {
                        Label(session.seasonFollowed ? "已追番" : "追番", systemImage: session.seasonFollowed ? "heart.fill" : "heart")
                    }
                    .buttonStyle(PlayerPanelButtonStyle())
                    .accessibilityIdentifier("player.follow")
                    Button { signedIn { actions.toggleLike() } } label: {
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
                .playerLogin(isPresented: $showsLogin)
                if !season.synopsis.isEmpty {
                    PlayerDescription(text: season.synopsis)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RemoteImage(url: season.cover, maxPixel: 360)
                .frame(width: 180, height: 240)
                .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
        }
    }

    private func signedIn(_ action: () -> Void) {
        if account.isLoggedIn { action() } else { showsLogin = true }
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
