import SwiftUI
import BiliKit

/// Every shared component in its states, for checking against the prototype.
/// Open with `-useMocks -route gallery`; `-gallerySection <n>` scrolls to a section (1…6).
struct GalleryScreen: View {
    enum Sort: Hashable { case newest, mostPlayed, mostSaved }
    enum Section: Int, Hashable, CaseIterable { case video = 1, poster, avatar, controls, states, shelf }

    @Environment(PlayerCoordinator.self) private var player
    @State private var segment = 0
    @State private var sort: Sort = .newest

    private let videos = MockCatalog.videos

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScroll {
                VStack(alignment: .leading, spacing: 80) {
                    Text("组件").font(.title2).bold().padding(.horizontal, Theme.Metrics.safeH)
                    videoLockups.id(Section.video)
                    posterLockups.id(Section.poster)
                    avatarLockups.id(Section.avatar)
                    controls.id(Section.controls)
                    states.id(Section.states)
                    Shelf("Shelf（带「全部」）", name: "sample", note: "8 个新视频", items: Array(videos.prefix(8)), onShowAll: {
                        ToastCenter.shared.show("全部")
                    }) { card in
                        VideoLockup(model: LockupModel(card)) { player.play(.video(card)) }
                            .videoContextMenu(card)
                    }
                    .id(Section.shelf)
                }
                .padding(.vertical, Theme.Metrics.safeV)
            }
            .task {
                if let n = LaunchOptions.value("-gallerySection").flatMap(Int.init), let target = Section(rawValue: n) {
                    try? await Task.sleep(for: .milliseconds(600))
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .ambientBackground()
        .screenID("gallery")
    }

    private func block<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            content()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        // One focus section per row, so Down goes to the next row even when nothing is straight below.
        .focusSection()
    }

    private var videoLockups: some View {
        block("VideoLockup：普通、带进度、已关注、角标") {
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                VideoLockup(model: LockupModel(videos[5])) {}
                VideoLockup(model: LockupModel(videos[0], meta: "看到 12:48")) {}
                VideoLockup(model: LockupModel(videos[7], meta: "2 小时前", isFollowed: true)) {}
                VideoLockup(model: {
                    var model = LockupModel(videos[13])
                    model.badge = "第 1 名"
                    return model
                }()) {}
            }
        }
    }

    private var posterLockups: some View {
        block("PosterLockup") {
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(MockCatalog.seasons.prefix(6)) { season in PosterLockup(model: season) {} }
            }
        }
    }

    private var avatarLockups: some View {
        block("AvatarLockup：直播中与普通") {
            HStack(alignment: .top, spacing: 54) {
                ForEach(MockCatalog.liveRooms.prefix(4)) { room in AvatarLockup(model: room) {} }
                ForEach(MockCatalog.uploaders.prefix(3), id: \.mid) { up in
                    AvatarLockup(model: AvatarModel(id: "\(up.mid)", name: up.name, avatarURL: up.face,
                                                    subtitle: "\(BiliFormat.count(up.fans)) 粉丝")) {}
                }
            }
        }
    }

    private var controls: some View {
        block("控件：分段、筛选、按钮、提示") {
            GlassSegmented(selection: $segment, choices: [Choice(0, "综合热门"), Choice(1, "每周必看"), Choice(2, "入站必刷"), Choice(3, "排行榜")])
                .frame(width: 1100)
            HStack(spacing: 24) {
                FilterMenuButton(title: "排序", selection: $sort,
                                 choices: [Choice(.newest, "最新发布"), Choice(.mostPlayed, "最多播放"), Choice(.mostSaved, "最多收藏")])
                Button("普通按钮") {}
                Button("玻璃按钮") {}.buttonStyle(.glass)
                Button("主要按钮") {}.primaryAction()
                Button("弹出提示") { ToastCenter.shared.show("已加入稍后再看") }
            }
        }
    }

    private var states: some View {
        block("状态：加载、空、错误、需要登录") {
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                SkeletonLockup()
                EmptyStateView(title: "这里还没有内容").frame(width: 410)
                ErrorStateView(message: "网络连接超时") {}.frame(width: 410)
                LoginRequiredView().frame(width: 410)
            }
        }
    }
}
