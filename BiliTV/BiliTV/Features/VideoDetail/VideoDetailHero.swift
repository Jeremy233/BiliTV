import SwiftUI
import BiliKit

/// The top of the detail page, in the look of the player's poster while a video loads: the cover
/// over the whole screen, darkened toward the bottom and the left, and over its lower left what the
/// player's 简介 shows (the title, the numbers, the description, the uploader), then 播放 and the
/// other actions. 播放 opens the player over the same picture, at once when the page has loaded the
/// video meanwhile.
struct VideoDetailHero: View {
    let detail: VideoDetail
    let kicker: String?
    let actions: PlayerVideoActions
    let playTitle: String
    let canRestart: Bool
    let focus: FocusState<VideoDetailFocus?>.Binding
    let tracker: FocusTracker<VideoDetailFocus>
    let play: () -> Void
    let restart: () -> Void

    /// The hero's height on the page, below the top safe area: the screen, less what shows of the
    /// next row, so it is clear that the page goes on.
    static let height: CGFloat = 860
    /// The page starts this far below the top of the screen; the picture reaches up past it.
    static let topInset: CGFloat = Theme.Metrics.safeV
    /// Text stays over the darkened left of the picture.
    private static let textWidth: CGFloat = 940

    @State private var isChoosingCoins = false
    @State private var isPickingFolders = false
    @State private var isReadingDescription = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let kicker {
                Text(kicker)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(1)
                    .padding(.bottom, 12)
            }
            Text(detail.title)
                .font(Theme.Typography.heroTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(2)
                .frame(maxWidth: Self.textWidth, alignment: .leading)
            Text(statLine)
                .font(Theme.Typography.meta)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineLimit(1)
                .padding(.top, 14)
            if let description {
                // Three lines; Select shows all of it (SPEC 6.15: as the player's 简介 unfolds it).
                Button { isReadingDescription = true } label: {
                    Text(description)
                        .font(.body)
                        .lineLimit(3)
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: Self.textWidth, alignment: .leading)
                        .reportsFocus()
                }
                .buttonStyle(QuietTextButtonStyle())
                .focused(focus, equals: .description)
                .tracksFocus(.description, in: tracker)
                .accessibilityIdentifier("videoDetail.description")
                .padding(.top, 22)
                .fullScreenCover(isPresented: $isReadingDescription) {
                    VideoDescriptionSheet(title: detail.title, text: description)
                }
            }
            VideoDetailUploaderRow(owner: detail.owner, actions: actions, focus: focus, tracker: tracker)
                .padding(.top, 34)
            buttons
                .padding(.top, 34)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .bottomLeading)
        .background(alignment: .top) {
            VideoDetailPoster(url: VideoDetailArt.hero(detail.cover))
                // The whole screen: up over the top safe area, and down under the edge of the next row.
                .frame(width: Theme.Metrics.screenWidth, height: VideoDetailPoster.height)
                .offset(y: -Self.topInset)
        }
    }

    /// "128万 播放 · 8561 弹幕 · 2026年11月21日".
    private var statLine: String {
        var parts = ["\(BiliFormat.count(detail.stats.views)) 播放", "\(BiliFormat.count(detail.stats.danmaku)) 弹幕"]
        if let date = detail.published {
            parts.append(date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        return parts.joined(separator: " · ")
    }

    private var description: String? {
        let text = detail.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text == "-" ? nil : text
    }

    // MARK: - Actions

    /// 播放 (the page's one primary button), 从头播放 when there is a place to resume from, then 点赞,
    /// 投币, 收藏 and 稍后再看 as on the player's 简介. Holding Select on 点赞 offers 一键三连.
    private var buttons: some View {
        HStack(spacing: 24) {
            Button(action: play) { Label(playTitle, systemImage: "play.fill").reportsFocus() }
                .primaryAction()
                .focused(focus, equals: .play)
                .tracksFocus(.play, in: tracker)
                .accessibilityIdentifier("videoDetail.play")
            if canRestart {
                Button(action: restart) { Label("从头播放", systemImage: "arrow.counterclockwise").reportsFocus() }
                    .focused(focus, equals: .restart)
                    .tracksFocus(.restart, in: tracker)
                    .accessibilityIdentifier("videoDetail.restart")
            }
            Button { actions.toggleLike() } label: {
                Label(actions.likes.map(BiliFormat.count) ?? "点赞", systemImage: actions.relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .monospacedDigit()
                    .reportsFocus()
            }
            .contextMenu {
                Button("一键三连", systemImage: "sparkles") { actions.triple() }
                    .accessibilityIdentifier("videoDetail.triple")
            }
            .focused(focus, equals: .like)
            .tracksFocus(.like, in: tracker)
            .accessibilityIdentifier("videoDetail.like")
            Button {
                actions.guarded {
                    if actions.coinsLeft > 0 {
                        isChoosingCoins = true
                    } else {
                        ToastCenter.shared.show("这个视频已经投过 2 个硬币了", systemImage: "info.circle")
                    }
                }
            } label: {
                Label(actions.relation.coin > 0 ? "已投 \(actions.relation.coin)" : "投币",
                      systemImage: actions.relation.coin > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle")
                    .reportsFocus()
            }
            .focused(focus, equals: .coin)
            .tracksFocus(.coin, in: tracker)
            .accessibilityIdentifier("videoDetail.coin")
            .confirmationDialog("投币", isPresented: $isChoosingCoins, titleVisibility: .visible) {
                Button("投 1 个硬币") { actions.coin(1) }
                if actions.coinsLeft >= 2 { Button("投 2 个硬币") { actions.coin(2) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("硬币会从你的账号里扣除，投出后不能撤回。")
            }
            Button { actions.guarded { isPickingFolders = true } } label: {
                Label(actions.relation.favorite ? "已收藏" : "收藏", systemImage: actions.relation.favorite ? "star.fill" : "star")
                    .reportsFocus()
            }
            .focused(focus, equals: .favorite)
            .tracksFocus(.favorite, in: tracker)
            .accessibilityIdentifier("videoDetail.favorite")
            .fullScreenCover(isPresented: $isPickingFolders) {
                FavFolderSheet(aid: detail.aid) { actions.favouriteChanged($0) }
            }
            Button { actions.addToWatchLater() } label: { Label("稍后再看", systemImage: "text.badge.plus").reportsFocus() }
                .focused(focus, equals: .watchLater)
                .tracksFocus(.watchLater, in: tracker)
                .accessibilityIdentifier("videoDetail.watchLater")
        }
        // As wide as the page: the buttons sit on the left, and Up from a video far to the right in
        // the row below found nothing above it and stayed put.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        // Coming into the row from above or below, focus lands on 播放.
        .defaultFocus(focus, .play, priority: .userInitiated)
    }
}

/// The cover over the whole screen, as the player's poster shows it while a video loads
/// (`PlaybackPoster`): the same picture at the same size, so the player opens over it without a
/// change, under the same darkening, and darker still to the left, under the text. Toward the
/// bottom it darkens and fades out into the page's light, where the rows below begin: ending in
/// black, it stood as a dark band with a hard edge over the light.
struct VideoDetailPoster: View {
    let url: URL?

    static let height: CGFloat = 1080

    var body: some View {
        RemoteImage(url: url, maxPixel: 1920, showsPlaceholder: false)
            .overlay { Color.black.opacity(0.25) }
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.6)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.75), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .white, location: 0.62), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            // Drawn once into a picture of its own: the page scrolls it without masking it again.
            .drawingGroup()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The uploader: the avatar and name, which open their page, and 关注 beside them.
private struct VideoDetailUploaderRow: View {
    let owner: VideoOwner
    let actions: PlayerVideoActions
    let focus: FocusState<VideoDetailFocus?>.Binding
    let tracker: FocusTracker<VideoDetailFocus>

    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var isConfirmingUnfollow = false

    var body: some View {
        HStack(spacing: 32) {
            Button { navigator?.push(.uploader(mid: owner.mid, name: owner.name)) } label: {
                VideoDetailUploaderLabel(owner: owner)
            }
            .buttonStyle(.borderless)
            .buttonBorderShape(.circle)
            .focused(focus, equals: .uploader)
            .tracksFocus(.uploader, in: tracker)
            .accessibilityIdentifier("videoDetail.uploader")
            Button {
                if actions.isFollowingUploader { actions.guarded { isConfirmingUnfollow = true } } else { actions.toggleFollow() }
            } label: {
                Label(actions.isFollowingUploader ? "已关注" : "关注", systemImage: actions.isFollowingUploader ? "checkmark" : "plus")
                    .reportsFocus()
            }
            .focused(focus, equals: .follow)
            .tracksFocus(.follow, in: tracker)
            .accessibilityIdentifier("videoDetail.follow")
            .confirmationDialog("不再关注「\(owner.name)」？", isPresented: $isConfirmingUnfollow, titleVisibility: .visible) {
                Button("取消关注", role: .destructive) { actions.toggleFollow() }
                Button("再想想", role: .cancel) {}
            }
        }
        // As wide as the page, so Up from the actions far to the right still reaches it.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}

/// Avatar, name and followers. Focus lifts the avatar, as on every avatar lockup.
private struct VideoDetailUploaderLabel: View {
    let owner: VideoOwner
    @Environment(\.isFocused) private var isFocused

    private static let size: CGFloat = 72

    var body: some View {
        HStack(spacing: 30) {
            AvatarImage(url: searchImageURL(owner.face, width: 216, height: 216), size: Self.size)
                .hoverEffect(.highlight)
            VStack(alignment: .leading, spacing: 4) {
                Text(owner.name)
                    .font(Theme.Typography.cardTitle)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                    .lineLimit(1)
                if owner.followers > 0 {
                    Text("\(BiliFormat.count(owner.followers)) 粉丝")
                        .font(Theme.Typography.meta)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            // Steps aside while the avatar is lifted, as captions step down under lifted covers.
            .offset(x: isFocused ? Theme.Metrics.liftOffset(Self.size * 3) : 0)
            .animation(Theme.Motion.focus, value: isFocused)
        }
        .reportsFocus()
    }
}

/// The hero's shape while the detail loads: still, so the page does not flicker before it arrives.
struct VideoDetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                bar(width: 300, height: 26)
                bar(width: 820, height: 58).padding(.top, 18)
                bar(width: 540, height: 58).padding(.top, 14)
                bar(width: 420, height: 26).padding(.top, 22)
                VStack(alignment: .leading, spacing: 12) {
                    bar(width: 860, height: 26)
                    bar(width: 860, height: 26)
                    bar(width: 560, height: 26)
                }
                .padding(.top, 26)
                HStack(spacing: 22) {
                    Circle().fill(Theme.Palette.placeholder).frame(width: 72, height: 72)
                    bar(width: 220, height: 30)
                }
                .padding(.top, 34)
                HStack(spacing: 24) {
                    ForEach(Array([210, 190, 150, 150, 200].enumerated()), id: \.offset) { _, width in
                        Capsule().fill(Theme.Palette.placeholder).frame(width: CGFloat(width), height: 80)
                    }
                }
                .padding(.top, 34)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(maxWidth: .infinity, minHeight: VideoDetailHero.height, alignment: .bottomLeading)
            ShelfSkeleton(title: "相关推荐")
        }
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Palette.placeholder).frame(width: width, height: height)
    }
}

/// A video's whole description, full screen in the page's light. Back closes it.
private struct VideoDescriptionSheet: View {
    let title: String
    let text: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Theme.Typography.heroTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(2)
            Text(text)
                .font(.body)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineSpacing(10)
                .lineLimit(18)
                .padding(.top, 44)
        }
        .frame(width: 1200, alignment: .leading)
        // Something has to hold focus, or the remote has nothing to act on.
        .focusable()
        .focusEffectDisabled()
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ambientBackground(intensity: 0.62)
        .onExitCommand { dismiss() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videoDetail.descriptionSheet")
    }
}
