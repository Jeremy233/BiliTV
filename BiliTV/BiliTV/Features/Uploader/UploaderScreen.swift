import SwiftUI
import BiliKit

/// Where focus is on the uploader page: the header's buttons, or an item of the grid. The page learns
/// it from its `FocusTracker`, never by reading its focus state, so a move of focus does not rebuild it.
enum UploaderFocus: Hashable {
    case follow, live
    case item(String)
}

/// An uploader's page (SPEC 6.6). The header is the page's hero: avatar, name, 认证, signature and
/// counts over the light of their banner, with 关注 and, while they stream, 直播中. Under it the
/// control bar switches between 投稿 (with its sort menu) and 合集和系列.
///
/// Launch argument: with `-route uploader:<mid>`, `-collection <id>` (a 合集) or
/// `-collection series:<id>` (a 系列) also opens that collection on top.
struct UploaderScreen: View {
    let mid: Int
    let name: String

    enum Section: Hashable { case videos, collections }

    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AmbientLight.self) private var ambient
    @State private var model: UploaderModel
    @State private var section: Section = .videos
    @State private var isConfirmingUnfollow = false
    /// The collection page on top of this one.
    @State private var openCollection: UploaderCollection?
    /// Whether focus is in the header: the banner's light is at full strength, and Back leaves the
    /// page. Read only by `DetailTopEffects`, never by this body.
    @State private var top = DetailTopState()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: UploaderFocus?
    @State private var tracker = FocusTracker<UploaderFocus>()

    init(mid: Int, name: String) {
        self.mid = mid
        self.name = name
        _model = State(initialValue: UploaderModel(mid: mid))
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                if case .failed(let message) = model.phase {
                    ErrorStateView(message: message) { Task { await load() } }
                        .containerRelativeFrame(.vertical)
                } else {
                    // One header for loading and loaded, so 关注 keeps focus when the profile arrives.
                    header(model.profile)
                    if model.profile != nil, let videos = model.videos, let collections = model.collections {
                        controlBar
                        sectionContent(videos: videos, collections: collections)
                            .padding(.top, 44)
                    } else {
                        GridSkeleton()
                            .padding(.horizontal, Theme.Metrics.safeH)
                            .padding(.top, 150)
                    }
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        // Back from the grid goes to the header first (SPEC 4).
        .modifier(DetailTopEffects(top: top) { focus = .follow })
        .defaultFocus($focus, .follow)
        .onAppear { tracker.onMove = { old, new in focusMoved(from: old, to: new) } }
        .navigationDestination(item: $openCollection) { collection in
            CollectionScreen(mid: collection.ownerMID, id: collection.collectionID, title: collection.title,
                             isSeries: collection.kind == .series, known: collection.title.isEmpty ? nil : collection)
        }
        .screenID("uploader")
        .task {
            await load()
            openLaunchCollection()
        }
    }

    /// Loads the profile once. Coming back to the page (from a collection, a video's detail) keeps
    /// what is there, the follow state as the user left it, and the light of whatever has focus.
    private func load() async {
        guard model.profile == nil else { return }
        await model.loadIfNeeded(service: services.uploader)
        guard let profile = model.profile else { return }
        if account.isLoggedIn { follows.set(profile.mid, followed: profile.isFollowing) }
        if top.isAtTop { lightUpHeader() }
    }

    // MARK: - Header

    /// The profile, or still placeholders in its shape while it loads. 关注 works either way: it
    /// needs only the mid.
    private func header(_ profile: UploaderProfile?) -> some View {
        HStack(alignment: .top, spacing: 48) {
            Group {
                if let profile {
                    AvatarImage(url: searchImageURL(profile.face, width: 480, height: 480), size: 160)
                } else {
                    Circle().fill(Theme.Palette.placeholder)
                }
            }
            .frame(width: 160, height: 160)
            VStack(alignment: .leading, spacing: 0) {
                if let shown = displayName(profile) {
                    Text(shown)
                        .font(Theme.Typography.heroTitle)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(1)
                } else {
                    placeholder(width: 360, height: 58)
                }
                if let profile {
                    details(profile)
                } else {
                    placeholder(width: 560, height: 28).padding(.top, 20)
                    placeholder(width: 440, height: 28).padding(.top, 14)
                }
                actions(profile)
                    .padding(.top, 36)
            }
            .frame(maxWidth: 1300, alignment: .leading)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 50)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func displayName(_ profile: UploaderProfile?) -> String? {
        if let profile, !profile.name.isEmpty { return profile.name }
        return name.isEmpty ? nil : name
    }

    private func placeholder(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Palette.placeholder).frame(width: width, height: height)
    }

    /// 认证, the signature, and 粉丝 · 关注 · 获赞; a count the service did not give is left out.
    @ViewBuilder private func details(_ profile: UploaderProfile) -> some View {
        if let verification = profile.verification {
            Label(verification, systemImage: "checkmark.seal.fill")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineLimit(1)
                .padding(.top, 12)
        }
        if !profile.sign.isEmpty {
            Text(profile.sign)
                .font(.body)
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineLimit(1)
                .padding(.top, 12)
        }
        HStack(alignment: .firstTextBaseline, spacing: 40) {
            stat(max(0, profile.followers + model.followerChange), "粉丝")
            if profile.following > 0 { stat(profile.following, "关注") }
            if profile.likes > 0 { stat(profile.likes, "获赞") }
        }
        .padding(.top, 20)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(BiliFormat.count(value))
                .font(Theme.Typography.cardTitle)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.primaryText)
            Text(label)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.secondaryText)
        }
    }

    /// 关注 (已关注 once followed: the same button, so focus stays on it) and, while the uploader is
    /// streaming, 直播中, which opens the room.
    private func actions(_ profile: UploaderProfile?) -> some View {
        HStack(spacing: 24) {
            let isFollowed = follows.isFollowed(mid)
            Button {
                if isFollowed { isConfirmingUnfollow = true } else { setFollow(true) }
            } label: {
                Label(isFollowed ? "已关注" : "关注", systemImage: isFollowed ? "checkmark" : "plus")
                    .reportsFocus()
            }
            .focused($focus, equals: .follow)
            .tracksFocus(.follow, in: tracker)
            .accessibilityIdentifier("uploader.follow")
            .confirmationDialog("不再关注「\(displayName(profile) ?? "这位 UP 主")」？", isPresented: $isConfirmingUnfollow,
                                titleVisibility: .visible) {
                Button("取消关注", role: .destructive) { setFollow(false) }
                Button("再想想", role: .cancel) {}
            }

            if let room = profile?.liveRoom, room.isLive {
                Button {
                    player.play(.live(roomID: room.roomID, title: room.title, cover: searchImageURL(room.cover, width: 1344, height: 756)))
                } label: {
                    Label {
                        Text("直播中")
                    } icon: {
                        // The accent marks what is live (SPEC 3.1). Still: nothing on the page pulses.
                        Circle().fill(Theme.Palette.accent).frame(width: 14, height: 14)
                    }
                    .reportsFocus()
                }
                .focused($focus, equals: .live)
                .tracksFocus(.live, in: tracker)
                .accessibilityIdentifier("uploader.live")
            }
        }
        .focusSection()
    }

    private func setFollow(_ on: Bool) {
        guard account.isLoggedIn else { account.requireLogin(); return }
        Task {
            do {
                try await services.interact.setFollow(mid: mid, on)
                follows.set(mid, followed: on)
                model.followerChange += on ? 1 : -1
                ToastCenter.shared.show(on ? "已关注" : "已取消关注")
            } catch {
                if let bili = error as? BiliError, bili.isNotLoggedIn {
                    account.requireLogin()
                } else {
                    ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
                }
            }
        }
    }

    // MARK: - Focus and light

    private func focusMoved(from old: UploaderFocus?, to new: UploaderFocus?) {
        // Nil while the control bar, a menu or a dialog has focus: the header keeps its state.
        guard let new else { return }
        let inHeader = new == .follow || new == .live
        guard inHeader != top.isAtTop else { return }
        withAnimation(.easeInOut(duration: 0.6)) { top.isAtTop = inHeader }
        if inHeader { lightUpHeader() }
    }

    /// The header is lit by the banner, as covers light the rest of the page.
    private func lightUpHeader() {
        guard let profile = model.profile else { return }
        ambient.focus(imageURL: searchImageURL(profile.banner ?? profile.face, width: 640, height: 360), tint: nil)
    }

    // MARK: - 投稿, 合集和系列

    private var controlBar: some View {
        ControlBar {
            GlassSegmented(selection: $section, choices: [Choice(.videos, "投稿"), Choice(.collections, "合集和系列")])
                .frame(width: 520)
        } trailing: {
            if section == .videos {
                FilterMenuButton(title: "排序", selection: Binding(get: { model.order }, set: { model.sort(by: $0) }),
                                 choices: SpaceVideoOrder.allCases.map { Choice($0, $0.title) })
            }
        }
        // The sort menu fades with the grid it sorts.
        .animation(Theme.Motion.fade, value: section)
    }

    /// The chosen section; switching fades one into the other (SPEC 3.5).
    private func sectionContent(videos: SearchPagedList<VideoCard, SpaceVideoCursor>,
                                collections: SearchPagedList<UploaderCollection, Int>) -> some View {
        ZStack(alignment: .topLeading) {
            switch section {
            case .videos:
                list(videos, empty: "还没有投稿", other: ("看看合集和系列", .collections),
                     prefetch: { $0.coverURL(width: 672, height: 378) }) { card in
                    VideoLockup(model: Self.lockup(card)) { player.play(.video(card)) }
                        .onPlayPauseCommand { player.play(.video(card)) }
                        .videoContextMenu(Self.withoutOwner(card))
                        .focused($focus, equals: .item(card.bvid))
                        .tracksFocus(.item(card.bvid), in: tracker)
                }
                .transition(.opacity)
            case .collections:
                list(collections, empty: "还没有合集和系列", other: ("看看投稿", .videos),
                     prefetch: { Self.coverURL($0) }) { collection in
                    VideoLockup(model: Self.lockup(collection)) { openCollection = collection }
                        .focused($focus, equals: .item(collection.id))
                        .tracksFocus(.item(collection.id), in: tracker)
                }
                .transition(.opacity)
            }
        }
        .animation(Theme.Motion.fade, value: section)
    }

    private func list<Item: Identifiable & Sendable, Cursor: Sendable, Cell: View>(
        _ list: SearchPagedList<Item, Cursor>, empty: String, other: (title: String, section: Section),
        prefetch: @escaping (Item) -> URL?, @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        Group {
            switch list.phase {
            case .idle, .loading:
                GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await list.reload() } }
            case .loaded where list.items.isEmpty:
                ContentUnavailableView {
                    Label(empty, systemImage: "film.stack")
                } actions: {
                    Button(other.title) { section = other.section }
                }
                .frame(maxWidth: .infinity, minHeight: 420)
            case .loaded:
                LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } }, prefetch: prefetch, content: cell)
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
        .animation(Theme.Motion.fade, value: list.phase)
        // A new sort order replaces the list, which then loads itself.
        .task(id: ObjectIdentifier(list)) { await list.loadIfNeeded() }
    }

    /// On the uploader's own page their name under every video says nothing; the date does.
    private static func lockup(_ card: VideoCard) -> LockupModel {
        var model = LockupModel(card)
        model.ownerName = nil
        model.ownerFace = nil
        model.meta = [card.viewsText.map { "\($0) 播放" }, uploaderPublishedText(card.published)].compactMap { $0 }.joined(separator: " · ")
        return model
    }

    /// The long-press menu offers "UP 主页" for a card with an owner; on the owner's own page that
    /// would lead back here.
    private static func withoutOwner(_ card: VideoCard) -> VideoCard {
        VideoCard(bvid: card.bvid, title: card.title, cover: card.cover, ownerName: "", ownerMID: 0, durationText: card.durationText,
                  durationSeconds: card.durationSeconds, viewsText: card.viewsText, published: card.published)
    }

    private static func coverURL(_ collection: UploaderCollection) -> URL? {
        searchImageURL(collection.cover, width: 672, height: 378)
    }

    /// A 合集 or 系列: its cover and title, and how many videos it holds.
    private static func lockup(_ collection: UploaderCollection) -> LockupModel {
        LockupModel(id: collection.id, title: collection.title, coverURL: coverURL(collection),
                    meta: "\(collection.kind == .season ? "合集" : "系列") · 共 \(collection.count) 个",
                    identifier: "collection.\(collection.id)")
    }

    private func openLaunchCollection() {
        guard let target = UploaderLaunchCollection.take() else { return }
        openCollection = UploaderCollection(kind: target.isSeries ? .series : .season, collectionID: target.id, ownerMID: mid,
                                            title: "", cover: nil, count: 0, intro: "")
    }
}

/// `-collection <id>` or `-collection series:<id>`: opened once, by the first uploader page.
@MainActor private enum UploaderLaunchCollection {
    private static var pending: (id: Int, isSeries: Bool)? = {
        guard let spec = LaunchOptions.value("-collection") else { return nil }
        let isSeries = spec.hasPrefix("series:")
        return Int(isSeries ? String(spec.dropFirst(7)) : spec).map { ($0, isSeries) }
    }()

    static func take() -> (id: Int, isSeries: Bool)? {
        defer { pending = nil }
        return pending
    }
}

/// "刚刚", "12 分钟前", "3 小时前", "5 天前", then the date.
func uploaderPublishedText(_ date: Date?, now: Date = .now) -> String? {
    guard let date else { return nil }
    let seconds = now.timeIntervalSince(date)
    switch seconds {
    case ..<60: return "刚刚"
    case ..<3600: return "\(Int(seconds / 60)) 分钟前"
    case ..<86_400: return "\(Int(seconds / 3600)) 小时前"
    case ..<(86_400 * 7): return "\(Int(seconds / 86_400)) 天前"
    default:
        let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year(sameYear ? .omitted : .defaultDigits).month(.defaultDigits).day())
    }
}
