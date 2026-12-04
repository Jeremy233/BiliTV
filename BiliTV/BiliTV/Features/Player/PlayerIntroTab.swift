import SwiftUI
import BiliKit

/// 简介: the title, numbers, description, uploader and the actions, for a video or an episode.
struct PlayerIntroTab: View {
    let session: PlaybackSession

    var body: some View {
        PlayerPanelCard {
            Group {
                if let season = session.season, let episode = session.currentEpisode {
                    EpisodeIntro(season: season, episode: episode, actions: session.actions, session: session)
                } else if let detail = session.detail {
                    VStack(alignment: .leading, spacing: 0) {
                        PlayerIntroHeader(detail: detail, watching: session.watching, actions: session.actions)
                        Spacer(minLength: 20)
                        PlayerActionRow(actions: session.actions, aid: detail.aid, shareTitle: detail.title, shareURL: shareURL(detail))
                    }
                } else {
                    IntroPlaceholder()
                }
            }
            .padding(.horizontal, PlayerPanelMetrics.inset)
            .padding(.vertical, 44)
        }
    }

    private func shareURL(_ detail: VideoDetail) -> String {
        guard case let .video(_, page) = session.target, page > 1 else { return "https://www.bilibili.com/video/\(detail.bvid)/" }
        return "https://www.bilibili.com/video/\(detail.bvid)/?p=\(page)"
    }
}

/// Title, numbers, three lines of description on the left; the uploader on the right.
struct PlayerIntroHeader: View {
    let detail: VideoDetail
    var watching: String? = nil
    let actions: PlayerVideoActions
    var titleFont: Font = .headline

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 12) {
                Text(detail.title)
                    .font(titleFont)
                    .lineLimit(titleFont == .headline ? 1 : 2)
                PlayerStatLine(detail: detail, watching: watching)
                if !detail.description.isEmpty, detail.description != "-" {
                    Text(detail.description)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(3)
                        .lineSpacing(6)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayerUploaderButton(owner: detail.owner, actions: actions)
        }
    }
}

/// "128 万播放 · 8561 条弹幕 · 2026 年 11 月 21 日 · 1000+ 人在看".
struct PlayerStatLine: View {
    let detail: VideoDetail
    var watching: String? = nil

    var body: some View {
        Text(parts.joined(separator: " · "))
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.64))
            .lineLimit(1)
    }

    private var parts: [String] {
        var parts = ["\(BiliFormat.count(detail.stats.views)) 播放", "\(BiliFormat.count(detail.stats.danmaku)) 条弹幕"]
        if let date = detail.published {
            parts.append(date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        if let watching { parts.append("\(watching) 人在看") }
        if let honour = detail.honours.first { parts.append(honour.text) }
        return parts
    }
}

/// The uploader: avatar, name, followers and whether the account follows them. Select follows,
/// or asks before unfollowing.
struct PlayerUploaderButton: View {
    let owner: VideoOwner
    let actions: PlayerVideoActions
    @State private var confirmUnfollow = false

    var body: some View {
        Button {
            if actions.isFollowingUploader { actions.guarded { confirmUnfollow = true } } else { actions.toggleFollow() }
        } label: {
            HStack(spacing: 20) {
                AvatarImage(url: owner.face, size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(owner.name).font(.body.weight(.semibold)).lineLimit(1)
                    if owner.followers > 0 {
                        Text("\(BiliFormat.count(owner.followers)) 粉丝").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                Text(actions.isFollowingUploader ? "已关注" : "+ 关注")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(actions.isFollowingUploader ? .secondary : .primary)
                    .padding(.horizontal, 20)
                    .frame(height: 46)
                    .background(Color.white.opacity(0.12), in: .capsule)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .frame(width: 470, alignment: .leading)
        }
        .buttonStyle(PlayerPanelCardStyle(cornerRadius: 30))
        .accessibilityIdentifier("player.uploader")
        .confirmationDialog("不再关注 \(owner.name)？", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("取消关注", role: .destructive) { actions.toggleFollow() }
            Button("再想想", role: .cancel) {}
        }
    }
}

/// 点赞 · 投币 · 收藏 · 稍后再看 · 分享. Holding Select on 点赞 runs the ring around the first three
/// buttons; when it closes, all three light up at once (一键三连). The folder picker and the share
/// code open from here, so focus comes back to the button that opened them.
struct PlayerActionRow: View {
    let actions: PlayerVideoActions
    let aid: Int
    let shareTitle: String
    let shareURL: String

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

    /// The ring starts after this long (SPEC 3.5) and closes `PlayerTripleRing.duration` later.
    static let ringDelay = Duration.milliseconds(240)

    var body: some View {
        HStack(spacing: 22) {
            Button {
                if heldLong { heldLong = false } else { actions.toggleLike() }
            } label: {
                Label(actions.likes.map(BiliFormat.count) ?? "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .buttonStyle(PlayerPanelButtonStyle(isOn: actions.relation.like, ringStart: ringStart, onPress: pressChanged))
            .modifier(TripleBurst(burst: actions.tripleBurst, delay: 0))
            .accessibilityIdentifier("player.like")

            Button {
                actions.guarded {
                    if actions.coinsLeft > 0 { confirmCoins = true } else { ToastCenter.shared.show("这个视频已经投过 2 个硬币了", systemImage: "info.circle") }
                }
            } label: {
                Label(actions.relation.coin > 0 ? "已投 \(actions.relation.coin)" : "投币",
                      systemImage: actions.relation.coin > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle")
            }
            .buttonStyle(PlayerPanelButtonStyle(isOn: actions.relation.coin > 0, ringStart: ringStart))
            .modifier(TripleBurst(burst: actions.tripleBurst, delay: 0.09))
            .accessibilityIdentifier("player.coin")
            .confirmationDialog("投币", isPresented: $confirmCoins, titleVisibility: .visible) {
                Button("投 1 个硬币") { actions.coin(1) }
                if actions.coinsLeft >= 2 { Button("投 2 个硬币") { actions.coin(2) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("硬币会从你的账号里扣除，投出后不能撤回。")
            }

            Button {
                actions.guarded { sheet = .favourite }
            } label: {
                Label(actions.relation.favorite ? "已收藏" : "收藏", systemImage: actions.relation.favorite ? "star.fill" : "star")
            }
            .buttonStyle(PlayerPanelButtonStyle(isOn: actions.relation.favorite, ringStart: ringStart))
            .modifier(TripleBurst(burst: actions.tripleBurst, delay: 0.18))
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

/// The burst of sparks around a button of the triple when it lands, one button after another.
private struct TripleBurst: ViewModifier {
    let burst: Int
    let delay: Double
    @State private var burstStart: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if let burstStart, !reduceMotion { Sparks(start: burstStart.addingTimeInterval(delay)) }
            }
            .onChange(of: burst) {
                burstStart = Date()
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    burstStart = nil
                }
            }
    }
}

/// Ten dots flying out from the centre in the three colours of the prototype, over 0.75 s.
private struct Sparks: View {
    let start: Date
    private static let colors = [Theme.Palette.accent, Color(red: 1, green: 0.82, blue: 0.4), Color(red: 0.56, green: 0.89, blue: 1)]

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = min(1, max(0, timeline.date.timeIntervalSince(start) / 0.75))
            let eased = 1 - pow(1 - t, 3)
            ZStack {
                ForEach(0..<10, id: \.self) { k in
                    let angle = Double(k) / 10 * 2 * .pi
                    Circle()
                        .fill(Self.colors[k % 3])
                        .frame(width: 11, height: 11)
                        .scaleEffect(1 - eased)
                        .offset(x: cos(angle) * 96 * eased, y: sin(angle) * 96 * eased)
                        .opacity(t > 0 && t < 1 ? 1 : 0)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 简介 for an episode: the season, the episode, the numbers, the synopsis; 追番, 点赞, 投币, 分享.
private struct EpisodeIntro: View {
    let season: PGCSeason
    let episode: PGCEpisode
    let actions: PlayerVideoActions
    let session: PlaybackSession
    @State private var sharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 60) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(season.title).font(.headline).lineLimit(1)
                    Text(statLine)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(1)
                    Text(season.synopsis)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(3)
                        .lineSpacing(6)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RemoteImage(url: season.cover, maxPixel: 360)
                    .frame(width: 150, height: 200)
                    .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            }
            Spacer(minLength: 20)
            HStack(spacing: 22) {
                Button { session.toggleSeasonFollow() } label: {
                    Label(session.seasonFollowed ? "已追番" : "追番", systemImage: session.seasonFollowed ? "heart.fill" : "heart")
                }
                .buttonStyle(PlayerPanelButtonStyle(isOn: session.seasonFollowed))
                .accessibilityIdentifier("player.follow")
                Button { actions.toggleLike() } label: {
                    Label(actions.relation.like ? "已点赞" : "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .buttonStyle(PlayerPanelButtonStyle(isOn: actions.relation.like))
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

/// The shape of the intro while the detail loads.
private struct IntroPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RoundedRectangle(cornerRadius: 10).fill(Theme.Palette.placeholder).frame(width: 760, height: 40)
            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 420, height: 26)
            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 1080, height: 96)
            Spacer()
            HStack(spacing: 22) {
                ForEach(0..<5, id: \.self) { _ in Capsule().fill(Theme.Palette.placeholder).frame(width: 170, height: 76) }
            }
        }
        .accessibilityHidden(true)
    }
}
