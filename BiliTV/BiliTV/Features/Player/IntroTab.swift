import SwiftUI
import BiliKit

/// 简介: the title, numbers, description, uploader and the actions, for a video or an episode.
struct IntroTab: View {
    let session: PlaybackSession

    var body: some View {
        PanelCard {
            Group {
                if let season = session.season, let episode = session.currentEpisode {
                    EpisodeIntro(season: season, episode: episode, actions: session.actions, session: session)
                } else if let detail = session.detail {
                    VStack(alignment: .leading, spacing: 0) {
                        VideoIntroHeader(detail: detail, watching: session.watching, actions: session.actions)
                        Spacer(minLength: 20)
                        VideoActionRow(actions: session.actions, aid: detail.aid,
                                       onFavourite: { session.sheet = .favourite(aid: $0) },
                                       onShare: { session.sheet = .share(title: detail.title, url: shareURL(detail)) })
                    }
                } else {
                    IntroPlaceholder()
                }
            }
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.vertical, 44)
        }
    }

    private func shareURL(_ detail: VideoDetail) -> String {
        guard case let .video(_, page) = session.target, page > 1 else { return "https://www.bilibili.com/video/\(detail.bvid)/" }
        return "https://www.bilibili.com/video/\(detail.bvid)/?p=\(page)"
    }
}

/// Title, numbers, three lines of description on the left; the uploader on the right.
struct VideoIntroHeader: View {
    let detail: VideoDetail
    var watching: String? = nil
    let actions: VideoActions
    var titleFont: Font = .headline

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 12) {
                Text(detail.title)
                    .font(titleFont)
                    .lineLimit(titleFont == .headline ? 1 : 2)
                VideoStatLine(detail: detail, watching: watching)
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
            UploaderButton(owner: detail.owner, actions: actions)
        }
    }
}

/// "128 万播放 · 8561 条弹幕 · 2026 年 11 月 21 日 · 1000+ 人在看".
struct VideoStatLine: View {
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
struct UploaderButton: View {
    let owner: VideoOwner
    let actions: VideoActions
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
        .buttonStyle(PanelCardStyle(cornerRadius: 30))
        .accessibilityIdentifier("player.uploader")
        .confirmationDialog("不再关注 \(owner.name)？", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("取消关注", role: .destructive) { actions.toggleFollow() }
            Button("再想想", role: .cancel) {}
        }
    }
}

/// 点赞 · 投币 · 收藏 · 稍后再看 · 分享. Holding Select on 点赞 runs the ring around the first three
/// buttons; when it closes, all three light up at once (一键三连).
struct VideoActionRow: View {
    let actions: VideoActions
    let aid: Int
    let onFavourite: (Int) -> Void
    let onShare: () -> Void

    @State private var ring: Double = 0
    @State private var holdTask: Task<Void, Never>?
    /// The press reached the ring: its release must not also toggle the like.
    @State private var heldLong = false
    @State private var confirmCoins = false

    /// The ring starts after this long, and closes this long after starting (SPEC 3.5).
    static let ringDelay = Duration.milliseconds(240)
    static let ringDuration = 1.2

    var body: some View {
        HStack(spacing: 22) {
            Button {
                if heldLong { heldLong = false } else { actions.toggleLike() }
            } label: {
                Label(actions.likes.map(BiliFormat.count) ?? "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .buttonStyle(PanelButtonStyle(isOn: actions.relation.like, onPress: pressChanged))
            .modifier(TripleRing(progress: ring, burst: actions.tripleBurst, delay: 0))
            .accessibilityIdentifier("player.like")

            Button {
                actions.guarded {
                    if actions.coinsLeft > 0 { confirmCoins = true } else { ToastCenter.shared.show("这个视频已经投过 2 个硬币了", systemImage: "info.circle") }
                }
            } label: {
                Label(actions.relation.coin > 0 ? "已投 \(actions.relation.coin)" : "投币",
                      systemImage: actions.relation.coin > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle")
            }
            .buttonStyle(PanelButtonStyle(isOn: actions.relation.coin > 0))
            .modifier(TripleRing(progress: ring, burst: actions.tripleBurst, delay: 0.09))
            .accessibilityIdentifier("player.coin")
            .confirmationDialog("投币", isPresented: $confirmCoins, titleVisibility: .visible) {
                Button("投 1 个硬币") { actions.coin(1) }
                if actions.coinsLeft >= 2 { Button("投 2 个硬币") { actions.coin(2) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("硬币会从你的账号里扣除，投出后不能撤回。")
            }

            Button {
                actions.guarded { onFavourite(aid) }
            } label: {
                Label(actions.relation.favorite ? "已收藏" : "收藏", systemImage: actions.relation.favorite ? "star.fill" : "star")
            }
            .buttonStyle(PanelButtonStyle(isOn: actions.relation.favorite))
            .modifier(TripleRing(progress: ring, burst: actions.tripleBurst, delay: 0.18))
            .accessibilityIdentifier("player.favorite")

            Button { actions.addToWatchLater() } label: { Label("稍后再看", systemImage: "text.badge.plus") }
                .buttonStyle(PanelButtonStyle())
                .accessibilityIdentifier("player.watchLater")

            Button(action: onShare) { Label("分享", systemImage: "qrcode") }
                .buttonStyle(PanelButtonStyle())
                .accessibilityIdentifier("player.share")
        }
        .focusSection()
    }

    private func pressChanged(_ pressed: Bool) {
        if pressed {
            heldLong = false
            holdTask?.cancel()
            holdTask = Task {
                try? await Task.sleep(for: Self.ringDelay)
                guard !Task.isCancelled else { return }
                heldLong = true
                withAnimation(.linear(duration: Self.ringDuration)) { ring = 1 }
                try? await Task.sleep(for: .seconds(Self.ringDuration + 0.02))
                guard !Task.isCancelled else { return }
                actions.triple()
                withAnimation(.easeOut(duration: 0.3)) { ring = 0 }
            }
        } else {
            holdTask?.cancel()
            if ring > 0 { withAnimation(.easeOut(duration: 0.22)) { ring = 0 } }
        }
    }
}

/// The ring around a button of the triple, filling clockwise from the top, and the burst of sparks
/// when the triple lands.
private struct TripleRing: ViewModifier {
    let progress: Double
    let burst: Int
    let delay: Double
    @State private var burstStart: Date?

    func body(content: Content) -> some View {
        content
            .overlay {
                Capsule()
                    .inset(by: -8)
                    .stroke(AngularGradient(stops: [.init(color: Theme.Palette.accent, location: 0),
                                                    .init(color: Theme.Palette.accent, location: progress),
                                                    .init(color: .clear, location: progress)],
                                            center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                            lineWidth: 4)
                    .opacity(progress > 0 ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay {
                if let burstStart { Sparks(start: burstStart.addingTimeInterval(delay)) }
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
    let actions: VideoActions
    let session: PlaybackSession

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
                .buttonStyle(PanelButtonStyle(isOn: session.seasonFollowed))
                .accessibilityIdentifier("player.follow")
                Button { actions.toggleLike() } label: {
                    Label(actions.relation.like ? "已点赞" : "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .buttonStyle(PanelButtonStyle(isOn: actions.relation.like))
                .accessibilityIdentifier("player.like")
                Button {
                    session.sheet = .share(title: "\(season.title) \(episode.displayTitle)",
                                           url: "https://www.bilibili.com/bangumi/play/ep\(episode.id)")
                } label: { Label("分享", systemImage: "qrcode") }
                    .buttonStyle(PanelButtonStyle())
                    .accessibilityIdentifier("player.share")
            }
            .focusSection()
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
