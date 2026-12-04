import SwiftUI
import Observation
import BiliKit

/// The full page of one video (SPEC 6.15), reached from "查看详情" in a long-press menu: the
/// player's 简介 over the blurred cover with the 播放 button first, then the parts or the 合集,
/// related videos and the comments.
struct VideoDetailScreen: View {
    let bvid: String

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows
    @Environment(PlayerCoordinator.self) private var player
    @Environment(\.playerSourceNamespace) private var namespace
    @State private var model = VideoDetailModel()
    @State private var actions: PlayerVideoActions?
    @State private var comments = PlayerCommentsModel()
    @State private var openedComment: CommentEntry?
    @State private var atTop = true
    @FocusState private var playFocused: Bool

    private static let topID = "detail.top"

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScroll {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    // A one-point marker: while it is visible, the page is at its top.
                    Color.clear.frame(height: 1).id(Self.topID)
                        .onScrollVisibilityChange(threshold: 0.5) { atTop = $0 }
                    switch model.phase {
                    case .loading: DetailSkeleton()
                    case let .failed(message):
                        ErrorStateView(message: message) { Task { await model.load(bvid: bvid, services: services) } }
                            .containerRelativeFrame(.vertical)
                    case .loaded: if let detail = model.detail, let actions { loaded(detail, actions: actions) }
                    }
                }
                .padding(.bottom, Theme.Metrics.safeV)
            }
            // Back: scrolled down → back to the top (and 播放); at the top → leave the page.
            .onExitCommand(perform: atTop ? nil : {
                playFocused = true
                withAnimation(Theme.Motion.soft) { proxy.scrollTo(Self.topID, anchor: .top) }
            })
        }
        .background { DetailBackdrop(cover: model.detail?.cover) }
        .toolbar(.hidden, for: .tabBar)
        // ⏯ plays (or resumes) at once.
        .onPlayPauseCommand { play() }
        .fullScreenCover(item: $openedComment) { entry in
            if let aid = model.detail?.aid { PlayerCommentDetail(entry: entry, aid: aid, seek: nil) }
        }
        .task {
            if actions == nil {
                actions = PlayerVideoActions(bvid: bvid, services: services, account: account, follows: follows) { [account] in account.requireLogin() }
            }
            await model.load(bvid: bvid, services: services)
            if let detail = model.detail {
                await actions?.load(bvid: bvid, aid: detail.aid, likes: detail.stats.likes, uploader: detail.owner)
                await model.loadResume(services: services, loggedIn: account.isLoggedIn)
            }
        }
        .screenID("videoDetail")
    }

    @ViewBuilder private func loaded(_ detail: VideoDetail, actions: PlayerVideoActions) -> some View {
        VStack(alignment: .leading, spacing: 44) {
            HStack(alignment: .top, spacing: 64) {
                VStack(alignment: .leading, spacing: 16) {
                    if let kicker { Text(kicker).font(.callout).foregroundStyle(.white.opacity(0.64)).lineLimit(1) }
                    Text(detail.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                    PlayerStatLine(detail: detail)
                    if !detail.description.isEmpty, detail.description != "-" {
                        Text(detail.description)
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(3)
                            .lineSpacing(6)
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RemoteImage(url: detail.cover.flatMap { URL(string: "\($0.absoluteString)@1280w_720h_1c.webp") } ?? detail.cover, maxPixel: 1280)
                    .frame(width: 640, height: 360)
                    .clipShape(.rect(cornerRadius: 30, style: .continuous))
                    .transitionSource(id: "detail.\(bvid)", in: namespace)
                    .shadow(color: .black.opacity(0.5), radius: 40, y: 24)
            }
            HStack(spacing: 22) {
                Button { play() } label: {
                    Label(model.resumeText.map { "继续播放 \($0)" } ?? "播放", systemImage: "play.fill")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 12)
                }
                .primaryAction()
                .focused($playFocused)
                .accessibilityIdentifier("videoDetail.play")
                if model.resumeSeconds != nil {
                    Button { play(from: 0) } label: { Label("从头播放", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(PlayerPanelButtonStyle())
                        .accessibilityIdentifier("videoDetail.restart")
                }
                PlayerActionRow(actions: actions, aid: detail.aid, shareTitle: detail.title,
                               shareURL: "https://www.bilibili.com/video/\(detail.bvid)/")
            }
            .focusSection()
            PlayerUploaderButton(owner: detail.owner, actions: actions)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 86)
        .defaultFocus($playFocused, true)

        if let list = episodeList(detail) {
            PlayerEpisodeRow(title: list.title, note: list.note, items: list.items, cardWidth: Theme.Metrics.columnWidth(4), isPlaying: false) { item in
                if case let .video(bvid, page) = item.target { play(bvid: bvid, page: page) }
            }
        }
        if !detail.related.isEmpty {
            Shelf("相关推荐", name: "related", items: Array(detail.related.prefix(20))) { card in
                VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.play(.video(card)) }
                    .videoContextMenu(card)
            }
        }
        PlayerCommentsSection(model: comments, columns: 2, requireLogin: { account.requireLogin() }) { openedComment = $0 }
        .padding(.horizontal, Theme.Metrics.safeH)
        .task(id: detail.aid) { await comments.load(aid: detail.aid, services: services) }
    }

    /// "去地球的尽头 · 第 1 集", the honour, or the uploader.
    private var kicker: String? {
        guard let detail = model.detail else { return nil }
        if let collection = detail.collection, let i = collection.episodes.firstIndex(where: { $0.bvid == bvid }) {
            return "\(collection.title) · 第 \(i + 1) 集"
        }
        return detail.honours.first?.text
    }

    /// The parts, or the 合集 with this video marked as the current one.
    private func episodeList(_ detail: VideoDetail) -> (title: String, note: String, items: [PlayerEpisodeItem])? {
        if let collection = detail.collection, collection.episodes.count > 1 {
            let items = collection.episodes.enumerated().map { i, e in
                PlayerEpisodeItem(id: e.bvid, target: .video(bvid: e.bvid, page: 1), number: "\(i + 1)", title: e.title, cover: e.cover,
                            duration: e.durationText, badge: nil, isCurrent: e.bvid == bvid)
            }
            return (collection.title, "共 \(collection.episodeCount) 集", items)
        }
        guard detail.parts.count > 1 else { return nil }
        let items = detail.parts.map { p in
            PlayerEpisodeItem(id: "\(detail.bvid)#\(p.page)", target: .video(bvid: detail.bvid, page: p.page), number: "P\(p.page)",
                        title: p.title, cover: detail.cover, duration: p.durationText, badge: nil)
        }
        return ("分集", "共 \(detail.parts.count) P", items)
    }

    private func play(from start: Double? = nil) {
        guard let detail = model.detail else { return }
        let page = model.resumePage ?? 1
        player.play(PlayRequest(kind: .video(bvid: bvid, page: page), title: detail.title, cover: detail.cover,
                                startPosition: start ?? model.resumeSeconds, sourceID: "detail.\(bvid)"))
    }

    private func play(bvid: String, page: Int) {
        player.play(PlayRequest(kind: .video(bvid: bvid, page: page), title: model.detail?.title ?? "", cover: model.detail?.cover))
    }
}

/// The detail of one video and where the account stopped in it.
@MainActor @Observable
private final class VideoDetailModel {
    enum Phase { case loading, loaded, failed(String) }

    private(set) var phase = Phase.loading
    private(set) var detail: VideoDetail?
    private(set) var resumeSeconds: Double?
    private(set) var resumePage: Int?

    var resumeText: String? { resumeSeconds.map { BiliFormat.duration(Int($0)) } }

    func load(bvid: String, services: AppServices) async {
        phase = .loading
        do {
            detail = try await services.browse.videoDetail(bvid: bvid)
            phase = .loaded
        } catch {
            phase = .failed(actionErrorText(error))
        }
    }

    /// The account's last position (login only), between 5 s and 95 % of the part.
    func loadResume(services: AppServices, loggedIn: Bool) async {
        guard loggedIn, let detail, let info = try? await services.browse.playerInfo(aid: detail.aid, cid: detail.cid),
              let seconds = info.resumeSeconds else { return }
        let part = detail.parts.first { $0.cid == info.resumeCID } ?? detail.parts.first
        guard let part, Double(seconds) > 5, Double(seconds) < Double(part.durationSeconds) * 0.95 else { return }
        resumeSeconds = Double(seconds)
        resumePage = part.page
    }
}

/// The cover, blurred over the whole screen and darkened toward the bottom.
private struct DetailBackdrop: View {
    let cover: URL?

    var body: some View {
        ZStack {
            Color.black
            RemoteImage(url: cover, maxPixel: 160)
                .scaleEffect(1.2)
                .blur(radius: 70, opaque: true)
                .saturation(1.4)
                .opacity(0.6)
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0),
                                   .init(color: .black.opacity(0.6), location: 0.45),
                                   .init(color: .black.opacity(0.95), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(Theme.Motion.ambient, value: cover)
    }
}

/// The hero's shape while the detail loads.
private struct DetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            HStack(alignment: .top, spacing: 64) {
                VStack(alignment: .leading, spacing: 18) {
                    RoundedRectangle(cornerRadius: 12).fill(Theme.Palette.placeholder).frame(width: 900, height: 64)
                    RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 520, height: 28)
                    RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 980, height: 110)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RoundedRectangle(cornerRadius: 30).fill(Theme.Palette.placeholder).frame(width: 640, height: 360)
            }
            HStack(spacing: 22) {
                ForEach(0..<6, id: \.self) { _ in Capsule().fill(Theme.Palette.placeholder).frame(width: 180, height: 76) }
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 86)
        .accessibilityHidden(true)
    }
}
