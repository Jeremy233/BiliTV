import SwiftUI
import BiliKit

/// An uploader's page: the header over their blurred banner (avatar, name, 认证, signature, counts,
/// 关注 and, while they stream, 直播中), then 投稿 with its sort menu and 合集和系列.
///
/// Launch argument: with `-route uploader:<mid>`, `-collection <id>` (a 合集) or
/// `-collection series:<id>` (a 系列) also opens that collection on top.
struct UploaderScreen: View {
    let mid: Int
    let name: String

    enum Section: Hashable { case videos, collections }
    private enum Control: Hashable { case follow }

    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AmbientLight.self) private var ambient
    @State private var model: UploaderModel?
    @State private var section: Section = .videos
    @State private var bannerTint: Color?
    @State private var isConfirmingUnfollow = false
    /// The collection page on top of this one, pushed with a destination of this screen's own: a pushed
    /// screen gets no `Navigator` from its environment, not even by the time the user selects something.
    @State private var openCollection: UploaderCollection?
    @FocusState private var focusedControl: Control?

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                if let model {
                    if case .failed(let message) = model.phase {
                        ErrorStateView(message: message) { Task { await model.loadIfNeeded() } }
                            .containerRelativeFrame(.vertical)
                    } else {
                        // One header for loading and loaded, so the follow button keeps focus when the profile arrives.
                        header(model.profile, model: model)
                        if model.profile != nil {
                            sectionBar(model)
                            sectionContent(model)
                        } else {
                            GridSkeleton().padding(.horizontal, Theme.Metrics.safeH).padding(.top, 150)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.34)
        .defaultFocus($focusedControl, .follow)
        .navigationDestination(item: $openCollection) { collection in
            CollectionScreen(mid: collection.ownerMID, id: collection.collectionID, title: collection.title,
                             isSeries: collection.kind == .series)
        }
        .screenID("uploader")
        // The header is lit by the banner, as covers light the rest of the page.
        .onChange(of: focusedControl) { _, control in
            if control != nil, let profile = model?.profile {
                ambient.focus(imageURL: profile.banner ?? profile.face, tint: bannerTint)
            }
        }
        .task {
            if model == nil { model = UploaderModel(mid: mid, service: services.uploader) }
            await model?.loadIfNeeded()
            if let profile = model?.profile, account.isLoggedIn { follows.set(profile.mid, followed: profile.isFollowing) }
            openLaunchCollection()
        }
    }

    // MARK: - Header

    /// The profile, or placeholders in its shape while it loads. The follow button works either way:
    /// it needs only the mid.
    private func header(_ profile: UploaderProfile?, model: UploaderModel) -> some View {
        HStack(alignment: .top, spacing: 48) {
            AvatarImage(url: searchImageURL(profile?.face, width: 480, height: 480), size: 160)
                .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 2) }
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    if let shown = displayName(profile) {
                        Text(shown).font(.title2.weight(.semibold)).lineLimit(1)
                    } else {
                        placeholder(width: 360, height: 52)
                    }
                    if let level = profile?.level, level > 0 { TagLabel(text: "LV\(level)") }
                }
                if let profile {
                    details(profile, model: model)
                } else {
                    placeholder(width: 620, height: 30)
                    placeholder(width: 460, height: 30)
                }
                actions(profile).padding(.top, 22)
            }
            .frame(maxWidth: 1300, alignment: .leading)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 50)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            if let profile { UploaderBannerBackdrop(url: profile.banner ?? profile.face) { bannerTint = $0 } }
        }
    }

    private func displayName(_ profile: UploaderProfile?) -> String? {
        if let profile, !profile.name.isEmpty { return profile.name }
        return name.isEmpty ? nil : name
    }

    private func placeholder(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: width, height: height)
    }

    /// 认证, the signature, and 粉丝, 关注 and 获赞; a count the service did not give is left out.
    @ViewBuilder private func details(_ profile: UploaderProfile, model: UploaderModel) -> some View {
        if let verification = profile.verification {
            Label(verification, systemImage: "checkmark.seal.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        if !profile.sign.isEmpty {
            Text(profile.sign)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        HStack(spacing: 44) {
            stat(max(0, profile.followers + model.followerChange), "粉丝")
            if profile.following > 0 { stat(profile.following, "关注") }
            if profile.likes > 0 { stat(profile.likes, "获赞") }
        }
        .padding(.top, 6)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(BiliFormat.count(value)).font(.headline.monospacedDigit())
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func actions(_ profile: UploaderProfile?) -> some View {
        HStack(spacing: 24) {
            let isFollowed = follows.isFollowed(mid)
            // One button for both states, so focus stays on it when it flips; followed, it gives up the accent.
            Button {
                if isFollowed { isConfirmingUnfollow = true } else { setFollow(true) }
            } label: {
                Label(isFollowed ? "已关注" : "关注", systemImage: isFollowed ? "checkmark" : "plus")
            }
            // A tint inside `primaryAction()` wins over its accent, so both states name theirs.
            .tint(isFollowed ? Color(white: 0.3) : Theme.Palette.accent)
            .primaryAction()
            .focused($focusedControl, equals: .follow)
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
                    Label { Text("直播中") } icon: { UploaderLiveDot() }
                }
                .buttonStyle(.glass)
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
                model?.followerChange += on ? 1 : -1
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

    // MARK: - 投稿, 合集和系列

    private func sectionBar(_ model: UploaderModel) -> some View {
        HStack(spacing: 24) {
            GlassSegmented(selection: $section, choices: [Choice(.videos, "投稿"), Choice(.collections, "合集和系列")])
                .frame(width: 520)
            Spacer(minLength: 0)
            if section == .videos {
                FilterMenuButton(title: "排序", selection: Binding(get: { model.order }, set: { model.sort(by: $0) }),
                                 choices: SpaceVideoOrder.allCases.map { Choice($0, $0.title) })
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 64)
        .padding(.bottom, 44)
        .focusSection()
    }

    @ViewBuilder private func sectionContent(_ model: UploaderModel) -> some View {
        switch section {
        case .videos:
            list(model.videos, empty: "还没有投稿", other: ("看看合集和系列", .collections)) { card in
                VideoLockup(model: Self.lockup(card)) { player.play(.video(card)) }
                    .onPlayPauseCommand { player.play(.video(card)) }
                    .videoContextMenu(Self.withoutOwner(card))
            }
        case .collections:
            list(model.collections, empty: "还没有合集和系列", other: ("看看投稿", .videos)) { collection in
                VideoLockup(model: Self.lockup(collection)) { openCollection = collection }
            }
        }
    }

    private func list<Item: Identifiable & Sendable, Cursor: Sendable, Cell: View>(
        _ list: SearchPagedList<Item, Cursor>, empty: String, other: (title: String, section: Section),
        @ViewBuilder cell: @escaping (Item) -> Cell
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
                LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } }, content: cell)
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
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

    private static func lockup(_ collection: UploaderCollection) -> LockupModel {
        LockupModel(id: collection.id, title: collection.title, coverURL: searchImageURL(collection.cover, width: 672, height: 378),
                    durationText: "共 \(collection.count) 个", meta: collection.kind == .season ? "合集" : "系列",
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
