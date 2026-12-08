import SwiftUI
import BiliKit

/// What has focus on 收藏夹 and on a folder page.
enum LibraryFolderFocus: Hashable {
    case folder(Int)
    case playAll
    case sort
    case video(String)
}

// MARK: - The folder page

/// One folder on its own page, four videos to a row, under a ControlBar with the folder's name as the
/// page title on the left (a pushed page has no sidebar pill, SPEC 3.6) and 排序 and 播放全部 on the
/// right. Opened with `Route.favFolder(id:title:)`, or with `-folder <id>` at launch.
struct FolderScreen: View {
    let id: Int
    let title: String

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @State private var folder: FavFolderCard?
    @State private var isOwn = false
    @State private var model: LibraryFolderModel?
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: LibraryFolderFocus?
    @State private var tracker = FocusTracker<LibraryFolderFocus>()

    var body: some View {
        ScreenScroll {
            Group {
                if let folder, let model {
                    LibraryFolderContent(folder: folder, model: model, layout: .page, isOwn: isOwn, focus: $focus, tracker: tracker) {
                        self.folder = LibraryFolderLists.recounted(folder, max(0, folder.folder.mediaCount - 1))
                    }
                } else {
                    FolderPageSkeleton(layout: .page)
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.35)
        // The first video; 播放全部 while the videos load, so focus is somewhere the page can tell
        // and moves on to the first video once it is there.
        .defaultFocus($focus, model?.videos.first.map { .video($0.id) } ?? .playAll)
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

// MARK: - Model

/// The loaded videos of one folder, in one order, with paging.
@MainActor @Observable
final class LibraryFolderModel {
    let folder: FavFolderCard
    /// The order picked in the menu.
    private(set) var order: FavOrder = .recentlyAdded
    /// The order `videos` are in. It follows `order` once that order's first page is in.
    private(set) var listOrder: FavOrder = .recentlyAdded
    private(set) var videos: [LibraryVideo] = []
    private(set) var phase: LibraryPhase = .loading
    private(set) var isLoadingMore = false
    private var nextPage: Int?
    private var hasLoaded = false
    /// Counts loads, so only the latest one lands when the order changes quickly.
    private var loads = 0

    init(folder: FavFolderCard) { self.folder = folder }

    func loadIfNeeded(_ service: any LibraryService) async {
        if !hasLoaded { await load(service) }
    }

    /// The first page. The skeleton shows only while nothing is on screen; a new order replaces the
    /// videos once it has arrived.
    func load(_ service: any LibraryService) async {
        if phase != .loaded { phase = .loading }
        loads += 1
        let load = loads
        do {
            let page = try await service.videos(in: folder, order: order, page: 1)
            guard load == loads else { return }
            withAnimation(Theme.Motion.fade) {
                videos = page.videos
                nextPage = page.nextPage
                listOrder = order
                phase = .loaded
            }
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            guard load == loads else { return }
            videos = []
            phase = LibraryPhase(error)
        }
    }

    func setOrder(_ order: FavOrder, _ service: any LibraryService) async {
        guard order != self.order else { return }
        self.order = order
        await load(service)
    }

    /// The next page. Its skeleton row and the cards replacing it cross-fade.
    func loadMore(_ service: any LibraryService) async {
        guard let page = nextPage, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        let result = try? await service.videos(in: folder, order: order, page: page)
        let known = Set(videos.map(\.id))
        withAnimation(Theme.Motion.fade) {
            if let result { videos += result.videos.filter { !known.contains($0.id) } }
            isLoadingMore = false
        }
        if let result { nextPage = result.nextPage }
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

// MARK: - Content

/// A folder's videos under a ControlBar: the folder's name and count on the left, 排序 and
/// 播放全部 on the right. It reaches the trailing edge of the screen.
struct LibraryFolderContent: View {
    /// Where the folder is shown.
    enum Layout {
        /// On a page of its own, which has no sidebar pill: the name is the page title (SPEC 3.6),
        /// four videos to a row.
        case page
        /// Beside the folder list of 收藏夹: the name is a section title, three videos to a row.
        case pane

        var columns: Int { self == .page ? 4 : 3 }
        /// The margin on the leading side: the screen's, or none beside the list.
        var leading: CGFloat { self == .page ? Theme.Metrics.safeH : 0 }
    }

    let folder: FavFolderCard
    let model: LibraryFolderModel
    let layout: Layout
    /// The user's own folder: its videos can be taken out.
    let isOwn: Bool
    /// Moves focus; never read (see `FocusTracker`).
    var focus: FocusState<LibraryFolderFocus?>.Binding
    /// Says where focus is, for the page that shows this.
    let tracker: FocusTracker<LibraryFolderFocus>
    /// A video was taken out of the folder.
    let onRemoved: () -> Void
    /// The height of the ControlBar, for content beside this one to line up with.
    var onControlsHeight: (CGFloat) -> Void = { _ in }

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @State private var keys = LibraryGridKeys()
    @State private var landings = LibraryLandings()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
            content
                .padding(.top, Theme.Metrics.headerSpacing)
                .padding(.leading, layout.leading)
                .padding(.trailing, Theme.Metrics.safeH)
        }
        // Whatever model is shown loads itself. Debounced, so running down the folder list, which
        // replaces this view at every step, does not load every folder on the way.
        .task(id: ObjectIdentifier(model)) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await model.loadIfNeeded(services.library)
            // A page starts on its first video. While the videos loaded, its controls were the only
            // thing to focus.
            if layout == .page, [.sort, .playAll].contains(tracker.current), let first = model.videos.first {
                focus.wrappedValue = .video(first.id)
            }
        }
    }

    private var controls: some View {
        ControlBar {
            switch layout {
            case .page: LibraryPageTitle(title: folder.folder.title, note: meta)
            case .pane: SectionHeader(title: folder.folder.title, note: meta)
            }
        } trailing: {
            // A 合集 keeps its own order, and an empty folder has nothing to sort.
            if folder.collection == nil, folder.folder.mediaCount > 0 {
                FilterMenuButton(title: "排序", selection: Binding(get: { model.order }, set: { order in
                    Task { await model.setOrder(order, services.library) }
                }), choices: [Choice(.recentlyAdded, "最近收藏"), Choice(.mostPlayed, "最多播放"), Choice(.newest, "最新投稿")],
                                 systemImage: "arrow.up.arrow.down")
                .focused(focus, equals: .sort)
                // Reports once `FilterMenuButton`'s label carries `.reportsFocus()`.
                .tracksFocus(.sort, in: tracker)
                .accessibilityIdentifier("favorites.sort")
            }
            Button(action: playAll) { LibraryPlayAllLabel(cover: model.videos.first?.card.coverURL(width: 672, height: 378)) }
                .libraryPrimaryAction(isEnabled: folder.folder.mediaCount > 0 || !model.videos.isEmpty)
                .focused(focus, equals: .playAll)
                .tracksFocus(.playAll, in: tracker)
                .accessibilityIdentifier("favorites.playAll")
        }
        // Up from any video lands on the page's primary button.
        .defaultFocus(focus, .playAll, priority: .userInitiated)
        // The ControlBar brings the screen's side margin; this content has its own.
        .padding(.leading, layout.leading - Theme.Metrics.safeH)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onControlsHeight($0) }
    }

    /// "30 个视频", "4 个视频 · 私密", "合集 · 北纬六十九度 · 9 个视频".
    private var meta: String {
        var parts: [String] = []
        if !isOwn { parts += [folder.collection == nil ? "收藏夹" : "合集", folder.ownerName].filter { !$0.isEmpty } }
        // Someone else's folder opened by id alone comes without a count.
        if isOwn || folder.folder.mediaCount > 0 { parts.append("\(folder.folder.mediaCount) 个视频") }
        if isOwn, folder.isPrivate { parts.append("私密") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            FolderGridSkeleton(columns: layout.columns)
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
            // A new order cross-fades in over the old one, in place.
            ZStack(alignment: .topLeading) {
                grid
                    .id(model.listOrder)
                    .transition(.opacity.animation(Theme.Motion.fade))
            }
        }
    }

    private var grid: some View {
        let cells = model.videos.map { keys.cell($0) }
        let cover: (LibraryGridCell<LibraryVideo>) -> URL? = { $0.item.card.coverURL(width: 672, height: 378) }
        return VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            switch layout {
            case .page: LockupGrid(items: cells, onNearEnd: loadMore, prefetch: cover) { lockup($0.item) }
            case .pane: FolderPaneGrid(items: cells, columns: layout.columns, onNearEnd: loadMore, prefetch: cover) { lockup($0.item) }
            }
            LoadingMoreRow(isLoading: { model.isLoadingMore }) { FolderGridSkeleton(columns: layout.columns, rows: 1) }
        }
    }

    private func loadMore() {
        Task { await model.loadMore(services.library) }
    }

    @ViewBuilder private func lockup(_ video: LibraryVideo) -> some View {
        let lockup = VideoLockup(model: LockupModel(video.card, isFollowed: follows.isFollowed(video.card.ownerMID))) {
            player.open(.video(video.card))
        }
        .focused(focus, equals: .video(video.id))
        .tracksFocus(.video(video.id), in: tracker)
        .onFocusReport { if $0 { landings.record(video.id) } }
        if isOwn {
            lockup
                .videoContextMenu(video.card, extra: [
                    MenuAction(id: "unfavorite", title: "取消收藏", systemImage: "star.slash", isDestructive: true) { remove(video) },
                ])
                .transition(LibraryMotion.card)
        } else {
            lockup.videoContextMenu(video.card)
        }
    }

    private func playAll() {
        Task {
            await model.loadIfNeeded(services.library)
            guard let first = model.videos.first else { return }
            player.play(.video(first.card, queue: model.videos.dropFirst().map(\.card)))
        }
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
            // Said at once; the card itself leaves once the menu has handed focus back to it.
            ToastCenter.shared.show("已取消收藏")
            let cardHasFocus = await LibraryMotion.menuHasClosed(on: video.id, since: started, landings: landings)
            let ids = model.videos.map(\.id)
            let next = LibraryMotion.successor(of: video.id, in: ids)
            withAnimation(LibraryMotion.fill) {
                keys.reflow(from: ids, to: ids.filter { $0 != video.id }, columns: layout.columns, keeping: cardHasFocus ? next : nil)
                model.remove(video)
                if cardHasFocus, let next { focus.wrappedValue = .video(next) }
            }
            onRemoved()
        }
    }
}

/// `LockupGrid` at the width of the 4-column grid with fewer columns, for the videos beside the
/// folder list of 收藏夹. `LockupGrid` sizes its columns to fill the screen, which leaves no room for
/// the list; this one is the same in every other way.
private struct FolderPaneGrid<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let columns: Int
    let onNearEnd: () -> Void
    let prefetch: (Item) -> URL?
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        let tail = Set(items.suffix(columns * 2).map(\.id))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Theme.Metrics.columnWidth(4)), spacing: Theme.Metrics.gutter,
                                                     alignment: .top), count: columns),
                  alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                content(item)
                    .onAppear {
                        if tail.contains(item.id) { onNearEnd() }
                        let ahead = items[min(index + 1, items.count)..<min(index + 1 + columns * 2, items.count)].compactMap(prefetch)
                        ImagePipeline.shared.prefetch(ahead, maxPixel: 840)
                    }
            }
        }
        .focusSection()
    }
}

// MARK: - Loading

/// Rows of skeleton lockups at the 4-column width.
struct FolderGridSkeleton: View {
    let columns: Int
    var rows = 2

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                    ForEach(0..<columns, id: \.self) { _ in SkeletonLockup() }
                }
            }
        }
    }
}

/// The ControlBar and the first rows of a folder, the shape of what is coming.
struct FolderPageSkeleton: View {
    let layout: LibraryFolderContent.Layout

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ControlBar {
                LibraryTitleSkeleton(width: 360, height: layout == .page ? 56 : 44)
            } trailing: {
                Capsule().fill(Theme.Palette.placeholder).frame(width: 220, height: 66)
            }
            .padding(.leading, layout.leading - Theme.Metrics.safeH)
            FolderGridSkeleton(columns: layout.columns)
                .padding(.top, Theme.Metrics.headerSpacing)
                .padding(.leading, layout.leading)
        }
        .accessibilityHidden(true)
    }
}
