import SwiftUI
import BiliKit

/// What has focus on a folder page.
enum LibraryFolderFocus: Hashable {
    case folder(Int)
    case playAll
    case sort
    case video(String)
}

/// 收藏夹 (SPEC 6.9): the folders on the left in two groups, the selected folder's videos on the
/// right. Moving up and down the folders switches the right side at once; Right (or Select) enters
/// the videos; Left comes back to the same folder.
struct FavoritesScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    /// Optional: SwiftUI resolves navigation destinations in a pass where the tab's navigator is missing.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var lists = LibraryFolderLists(created: [], subscribed: [])
    @State private var phase: LibraryPhase = .loading
    @State private var selectedID: Int?
    @State private var contents = LibraryFolderStore()
    @State private var hasAppeared = false
    @State private var openedLaunchFolder = false
    @FocusState private var focus: LibraryFolderFocus?
    @Namespace private var lens

    private var folders: [FavFolderCard] { lists.created + lists.subscribed }
    private var selected: FavFolderCard? { folders.first { $0.id == selectedID } ?? folders.first }

    var body: some View {
        ScreenScroll {
            content
        }
        .ambientBackground(intensity: 0.35)
        .screenID("favorites")
        .task(id: account.isLoggedIn) { await load() }
        .onAppear {
            if hasAppeared { Task { await refresh() } }
            hasAppeared = true
        }
        .onChange(of: focus) { _, focus in
            if case .folder(let id) = focus, id != selectedID { selectedID = id }
        }
        .task {
            // `-folder <id>` opens that folder's own page once, so it can be screenshotted and tested.
            guard !openedLaunchFolder else { return }
            openedLaunchFolder = true
            if let id = LaunchOptions.value("-folder").flatMap(Int.init) { navigator?.push(Route.favFolder(id: id, title: "")) }
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            FavoritesSkeleton()
                .padding(.vertical, Theme.Metrics.safeV)
        case .needsLogin:
            LoginRequiredView(message: "登录后，这里会显示你创建和订阅的收藏夹。")
                .libraryTestID("favorites.loginRequired")
                .libraryCenteredOnScreen()
        case .failed(let message):
            ErrorStateView(message: message) { Task { await load() } }
                .libraryTestID("favorites.error")
                .libraryCenteredOnScreen()
        case .loaded where folders.isEmpty:
            LibraryEmptyState(title: "还没有收藏夹", message: "在播放器的信息面板里点「收藏」，视频就会收进收藏夹。",
                              systemImage: "star", actionTitle: "刷新") { Task { await load() } }
                .libraryTestID("favorites.empty")
                .libraryCenteredOnScreen()
        case .loaded:
            if let folder = selected {
                HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                    folderColumn
                    // The outgoing and incoming folders cross-fade in place.
                    ZStack(alignment: .topLeading) { contentPane(folder) }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                .containerRelativeFrame(.vertical)
                .defaultFocus($focus, .folder(folder.id))
            }
        }
    }

    // MARK: - Folders

    private var folderColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                group("我创建的", lists.created)
                if !lists.subscribed.isEmpty {
                    group("我订阅的合集", lists.subscribed)
                        .padding(.top, 30)
                }
            }
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .frame(width: Theme.Metrics.columnWidth(4))
        .focusSection()
        // Left from the videos lands on the folder they belong to, not on whichever row is level with them.
        .defaultFocus($focus, selected.map { .folder($0.id) }, priority: .userInitiated)
        .animation(Theme.Motion.spring, value: focus)
    }

    private func group(_ title: String, _ folders: [FavFolderCard]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            ForEach(folders) { folder in
                Button { enterContent(of: folder) } label: { FolderRowLabel(folder: folder) }
                    .buttonStyle(FolderRowStyle(isSelected: folder.id == selected?.id, lens: lens))
                    .focused($focus, equals: .folder(folder.id))
                    .accessibilityIdentifier("favorites.folder.\(folder.id)")
            }
        }
    }

    // MARK: - Videos

    private func contentPane(_ folder: FavFolderCard) -> some View {
        let model = contents.model(for: folder)
        return ScrollView {
            LibraryFolderContent(folder: folder, model: model, columns: 3, isOwn: lists.created.contains { $0.id == folder.id },
                          focus: $focus, onRemoved: { removed(from: folder, model: model) })
                .padding(.vertical, Theme.Metrics.safeV)
        }
        // A new folder starts at its top.
        .id(folder.id)
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .frame(width: Theme.Metrics.columnWidth(4) * 3 + Theme.Metrics.gutter * 2)
        .focusSection()
        // Right from any folder lands on the first video.
        .defaultFocus($focus, model.videos.first.map { .video($0.id) }, priority: .userInitiated)
        // Menu goes back one level: from the videos to their folder, then (the system) to the sidebar.
        .onExitCommand { focus = .folder(folder.id) }
        .transition(.opacity.animation(.easeOut(duration: 0.18)))
    }

    /// Select on a folder does what Right does.
    private func enterContent(of folder: FavFolderCard) {
        if let first = contents.model(for: folder).videos.first { focus = .video(first.id) }
    }

    /// Keeps the count in the folder list in step with a removal; back to the folder once it is empty.
    private func removed(from folder: FavFolderCard, model: LibraryFolderModel) {
        lists.created = lists.created.map { $0.id == folder.id ? LibraryFolderLists.recounted($0, max(0, $0.folder.mediaCount - 1)) : $0 }
        if model.videos.isEmpty { focus = .folder(folder.id) }
    }

    // MARK: - Loading

    private func load() async {
        if phase != .loaded || folders.isEmpty { phase = .loading }
        do {
            let fresh = try await services.library.favFolders()
            contents = LibraryFolderStore()
            lists = fresh
            if selectedID == nil || !folders.contains(where: { $0.id == selectedID }) { selectedID = folders.first?.id }
            phase = .loaded
        } catch is CancellationError {
        } catch {
            phase = LibraryPhase(error)
        }
    }

    /// Back from another tab: counts and the open folder may have changed elsewhere.
    private func refresh() async {
        guard phase == .loaded, let fresh = try? await services.library.favFolders() else { return }
        lists = fresh
        if focus == nil, let folder = selected { await contents.model(for: folder).load(services.library) }
    }
}

// MARK: - Folder rows

/// A folder in the list: its cover, title and count.
private struct FolderRowLabel: View {
    let folder: FavFolderCard

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @State private var tint: Color?

    var body: some View {
        HStack(spacing: 18) {
            RemoteImage(url: folder.cover.flatMap { URL(string: "\($0.absoluteString)@192w_108h_1c.webp") }, maxPixel: 240) { loaded in
                tint = loaded.tint
            }
            .overlay { if folder.cover == nil { Image(systemName: "star").font(.callout).foregroundStyle(.tertiary) } }
            .frame(width: 96, height: 54)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.folder.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if folder.isPrivate { Image(systemName: "lock.fill").imageScale(.small) }
                    Text(folder.countText)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            }
        }
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: folder.cover, tint: tint) }
        }
    }
}

/// The folder list looks like the sidebar: focus is a white lens that slides from row to row, and
/// the selected folder keeps a faint fill while focus is in the videos.
private struct FolderRowStyle: ButtonStyle {
    /// Text on the white focus lens (SPEC 3.1 焦点高亮块).
    static let lensInk = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)

    let isSelected: Bool
    let lens: Namespace.ID

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, isSelected: isSelected, lens: lens)
    }

    private struct Row: View {
        let configuration: Configuration
        let isSelected: Bool
        let lens: Namespace.ID

        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? FolderRowStyle.lensInk : Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.white.opacity(0.93))
                            .shadow(color: .black.opacity(0.35), radius: 16, y: 10)
                            .matchedGeometryEffect(id: "lens", in: lens)
                    } else if isSelected {
                        RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.11))
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.98 : isFocused ? 1.03 : 1)
                .animation(Theme.Motion.spring, value: isFocused)
                .animation(Theme.Motion.quick, value: configuration.isPressed)
        }
    }
}

private extension FavFolderCard {
    /// "12 个视频", "合集 · 9 个视频".
    var countText: String {
        let count = "\(folder.mediaCount) 个视频"
        return collection == nil ? count : "合集 · \(count)"
    }
}

// MARK: - Folder content

/// The loaded videos of one folder, in one order, with paging.
@MainActor @Observable
final class LibraryFolderModel {
    let folder: FavFolderCard
    private(set) var order: FavOrder = .recentlyAdded
    private(set) var videos: [LibraryVideo] = []
    private(set) var phase: LibraryPhase = .loading
    private(set) var isLoadingMore = false
    private var nextPage: Int?
    private var hasLoaded = false

    init(folder: FavFolderCard) { self.folder = folder }

    func loadIfNeeded(_ service: any LibraryService) async {
        if !hasLoaded { await load(service) }
    }

    func load(_ service: any LibraryService) async {
        if videos.isEmpty { phase = .loading }
        do {
            let page = try await service.videos(in: folder, order: order, page: 1)
            withAnimation(Theme.Motion.quick) {
                videos = page.videos
                nextPage = page.nextPage
                phase = .loaded
            }
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            videos = []
            phase = LibraryPhase(error)
        }
    }

    func setOrder(_ order: FavOrder, _ service: any LibraryService) async {
        guard order != self.order else { return }
        self.order = order
        await load(service)
    }

    func loadMore(after video: LibraryVideo, _ service: any LibraryService) async {
        guard let page = nextPage, !isLoadingMore, phase == .loaded,
              let index = videos.firstIndex(of: video), index >= videos.count - 6 else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let result = try? await service.videos(in: folder, order: order, page: page) else { return }
        let known = Set(videos.map(\.id))
        videos += result.videos.filter { !known.contains($0.id) }
        nextPage = result.nextPage
    }

    func remove(_ video: LibraryVideo) { videos.removeAll { $0.id == video.id } }
}

/// One model per folder, kept while the screen lives so going back to a folder is instant.
@MainActor @Observable
final class LibraryFolderStore {
    @ObservationIgnored private var models: [Int: LibraryFolderModel] = [:]

    func model(for folder: FavFolderCard) -> LibraryFolderModel {
        if let model = models[folder.id] { return model }
        let model = LibraryFolderModel(folder: folder)
        models[folder.id] = model
        return model
    }
}

/// A folder's title, count, 播放全部 and sort menu, then its videos.
struct LibraryFolderContent: View {
    let folder: FavFolderCard
    let model: LibraryFolderModel
    let columns: Int
    /// The user's own folder: its videos can be taken out.
    let isOwn: Bool
    var focus: FocusState<LibraryFolderFocus?>.Binding
    let onRemoved: () -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            header
            content
        }
        // Whatever model is shown loads itself. Debounced, so running down the folder list, which
        // replaces this view at every step, does not load every folder on the way.
        .task(id: ObjectIdentifier(model)) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await model.loadIfNeeded(services.library)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            FolderGridSkeleton(columns: columns)
        case .needsLogin:
            LoginRequiredView()
        case .failed(let message):
            ErrorStateView(message: message) { Task { await model.load(services.library) } }
                .libraryTestID("favorites.folderError")
        case .loaded where model.videos.isEmpty:
            ContentUnavailableView {
                Label("这个收藏夹还是空的", systemImage: "star")
            } description: {
                Text("在播放器的信息面板里点「收藏」，选这个收藏夹，视频就会出现在这里。")
            }
            .frame(maxWidth: .infinity, minHeight: 420)
            .libraryTestID("favorites.folderEmpty")
        case .loaded:
            grid
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    Text(folder.folder.title).font(.title3.weight(.semibold)).lineLimit(1)
                    if folder.isPrivate { Image(systemName: "lock.fill").font(.callout).foregroundStyle(.secondary) }
                }
                Text(meta).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 24)
            if model.phase == .loaded, !model.videos.isEmpty {
                Button(action: playAll) { Label("播放全部", systemImage: "play.fill") }
                    .primaryAction()
                    .focused(focus, equals: .playAll)
                    .accessibilityIdentifier("favorites.playAll")
                if folder.collection == nil {
                    FilterMenuButton(title: "排序", selection: Binding(get: { model.order }, set: { order in
                        Task { await model.setOrder(order, services.library) }
                    }), choices: [Choice(.recentlyAdded, "最近收藏"), Choice(.mostPlayed, "最多播放"), Choice(.newest, "最新投稿")],
                                     systemImage: "arrow.up.arrow.down")
                    .focused(focus, equals: .sort)
                    .accessibilityIdentifier("favorites.sort")
                }
            }
        }
        .frame(minHeight: 66)
        .focusSection()
    }

    /// "30 个视频 · 私密", "合集 · 北纬六十九度 · 9 个视频".
    private var meta: String {
        var parts: [String] = []
        if !isOwn { parts += [folder.collection == nil ? "收藏夹" : "合集", folder.ownerName].filter { !$0.isEmpty } }
        // Someone else's folder opened by id alone comes without a count.
        if isOwn || folder.folder.mediaCount > 0 { parts.append("\(folder.folder.mediaCount) 个视频") }
        if isOwn { parts.append(folder.isPrivate ? "私密" : "公开") }
        return parts.joined(separator: " · ")
    }

    private var grid: some View {
        VStack(spacing: 30) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Theme.Metrics.columnWidth(4)), spacing: Theme.Metrics.gutter,
                                                         alignment: .top), count: columns),
                      alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                ForEach(model.videos) { video in
                    lockup(video)
                        .transition(LibraryMotion.removal)
                        .onAppear { Task { await model.loadMore(after: video, services.library) } }
                }
            }
            .focusSection()
            if model.isLoadingMore { ProgressView() }
        }
    }

    @ViewBuilder private func lockup(_ video: LibraryVideo) -> some View {
        let lockup = VideoLockup(model: LockupModel(video.card, isFollowed: follows.isFollowed(video.card.ownerMID))) {
            player.play(.video(video.card))
        }
        .focused(focus, equals: .video(video.id))
        if isOwn {
            lockup.videoContextMenu(video.card, extra: [
                MenuAction(id: "unfavorite", title: "取消收藏", systemImage: "star.slash", isDestructive: true) { remove(video) },
            ])
        } else {
            lockup.videoContextMenu(video.card)
        }
    }

    private func playAll() {
        guard let first = model.videos.first else { return }
        player.play(.video(first.card, queue: model.videos.dropFirst().map(\.card)))
    }

    private func remove(_ video: LibraryVideo) {
        Task {
            let started = ContinuousClock.now
            do {
                try await services.library.remove(video, from: folder)
            } catch {
                if let bili = error as? BiliError, bili.isNotLoggedIn { account.requireLogin() }
                else { ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle") }
                return
            }
            let cardHasFocus = await LibraryMotion.menuHasClosed(since: started) { focus.wrappedValue == .video(video.id) }
            let next = LibraryMotion.successor(of: video.id, in: model.videos.map(\.id))
            withAnimation(LibraryMotion.fill) {
                model.remove(video)
                if cardHasFocus, let next { focus.wrappedValue = .video(next) }
            }
            onRemoved()
            ToastCenter.shared.show("已取消收藏")
        }
    }
}

// MARK: - The folder page

/// One folder on its own page, four videos to a row. Opened with `Route.favFolder(id:title:)`, or
/// `-folder <id>` at launch.
struct FolderScreen: View {
    let id: Int
    let title: String

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @State private var folder: FavFolderCard?
    @State private var isOwn = false
    @State private var model: LibraryFolderModel?
    @FocusState private var focus: LibraryFolderFocus?

    var body: some View {
        ScreenScroll {
            if let folder, let model {
                LibraryFolderContent(folder: folder, model: model, columns: 4, isOwn: isOwn, focus: $focus, onRemoved: {})
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .padding(.vertical, Theme.Metrics.safeV)
                    .defaultFocus($focus, model.videos.first.map { .video($0.id) })
            } else {
                FavoritesSkeleton(showsFolders: false)
                    .padding(.vertical, Theme.Metrics.safeV)
            }
        }
        .ambientBackground(intensity: 0.35)
        .toolbar(.hidden, for: .tabBar)
        .screenID("favFolder")
        .task(id: account.isLoggedIn) { await resolve() }
    }

    /// Finds the folder among the user's own and subscribed ones; anyone else's public folder opens
    /// read-only under the title it was pushed with.
    private func resolve() async {
        let lists = try? await services.library.favFolders()
        let own = lists?.created.first { $0.id == id }
        let resolved = own ?? lists?.subscribed.first { $0.id == id }
            ?? FavFolderCard(folder: FavFolder(id: id, title: title.isEmpty ? "收藏夹" : title, mediaCount: 0), cover: nil,
                             ownerName: "", ownerMID: 0)
        isOwn = own != nil
        folder = resolved
        model = LibraryFolderModel(folder: resolved)
    }
}

// MARK: - Loading

/// Rows of skeleton lockups, `columns` of the standard width.
private struct FolderGridSkeleton: View {
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                    ForEach(0..<columns, id: \.self) { _ in SkeletonLockup() }
                }
            }
        }
    }
}

/// The folder list and the first rows of videos, the shape of what is coming.
private struct FavoritesSkeleton: View {
    var showsFolders = true

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
            if showsFolders {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.Palette.placeholder).frame(height: 78)
                    }
                }
                .frame(width: Theme.Metrics.columnWidth(4))
            }
            VStack(alignment: .leading, spacing: 44) {
                RoundedRectangle(cornerRadius: 12).fill(Theme.Palette.placeholder).frame(width: 360, height: 66)
                FolderGridSkeleton(columns: showsFolders ? 3 : 4)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .libraryTestID("favorites.loading")
    }
}
