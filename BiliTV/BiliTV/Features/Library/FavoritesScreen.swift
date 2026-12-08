import SwiftUI
import BiliKit

/// 收藏夹 (SPEC 6.9): the folders on the left in two groups, the selected folder's videos on the
/// right. Moving up and down the folders switches the right side at once; Right (or Select) enters
/// the videos; Left or Back returns to the same folder.
///
/// The two sides scroll on their own, so a long folder list never takes the videos off screen. The
/// right side is a folder page (`LibraryFolderContent`): its ControlBar, with the folder's name,
/// 排序 and 播放全部, scrolls away with the videos as on every other page.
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
    /// Height of the folder's ControlBar, so the first group's title lines up with the folder's name.
    @State private var controlsHeight: CGFloat = 136
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: LibraryFolderFocus?
    @State private var tracker = FocusTracker<LibraryFolderFocus>()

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
                .libraryTestID("favorites.loading")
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
                    folderList(selected: folder)
                    // The outgoing and incoming folders cross-fade in place.
                    ZStack(alignment: .topLeading) {
                        folderPane(folder)
                            .id(folder.id)
                            .transition(.opacity)
                    }
                }
                .containerRelativeFrame(.vertical, alignment: .top)
                .defaultFocus($focus, .folder(folder.id))
            }
        }
    }

    // MARK: - Folders

    private func folderList(selected: FavFolderCard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                group("我创建的", lists.created, selected: selected, isFirst: true)
                if !lists.subscribed.isEmpty {
                    group("我订阅的合集", lists.subscribed, selected: selected, isFirst: false)
                }
            }
            .padding(.leading, Theme.Metrics.safeH)
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .frame(width: Theme.Metrics.safeH + Theme.Metrics.columnWidth(4))
        .focusSection()
        // Left from the videos lands on the folder they belong to, not on whichever row is level with them.
        .defaultFocus($focus, .folder(selected.id), priority: .userInitiated)
    }

    private func group(_ title: String, _ folders: [FavFolderCard], selected: FavFolderCard, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.tertiaryText)
                .padding(.leading, FolderRow.inset)
                // The first title sits level with the folder's name in the ControlBar beside the list,
                // in a band tall enough to stay clear of the focus platter of the row below it; the
                // second keeps the same clearance.
                .frame(height: isFirst ? max(0, controlsHeight - Theme.Metrics.controlBarTop) : nil)
                .padding(.top, isFirst ? Theme.Metrics.controlBarTop : 56)
                .padding(.bottom, isFirst ? 0 : 16)
            ForEach(folders) { folder in
                folderButton(folder, isSelected: folder.id == selected.id)
            }
        }
    }

    /// A row of the list. The system draws focus (a white platter, as in its own lists); inset from
    /// the column's edges, so the platter stays clear of the videos beside it. While focus is in the
    /// videos, the selected row keeps a quiet fill.
    private func folderButton(_ folder: FavFolderCard, isSelected: Bool) -> some View {
        Button { enterContent(of: folder) } label: {
            FolderRow(folder: folder) {
                guard folder.id != selectedID else { return }
                withAnimation(Theme.Motion.fade) { selectedID = folder.id }
            }
        }
        .buttonStyle(.plain)
        .focused($focus, equals: .folder(folder.id))
        .tracksFocus(.folder(folder.id), in: tracker)
        .accessibilityIdentifier("favorites.folder.\(folder.id)")
        .padding(.horizontal, FolderRow.inset)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? Theme.Palette.surface : .clear)
                .animation(Theme.Motion.snap, value: isSelected)
        }
    }

    // MARK: - Videos

    private func folderPane(_ folder: FavFolderCard) -> some View {
        let model = contents.model(for: folder)
        return ScrollViewReader { pane in
            ScrollView {
                LibraryFolderContent(folder: folder, model: model, layout: .pane, isOwn: lists.created.contains { $0.id == folder.id },
                                     focus: $focus, tracker: tracker, onRemoved: { removed(from: folder, model: model) },
                                     onControlsHeight: { controlsHeight = $0 })
                    .padding(.bottom, Theme.Metrics.safeV)
                    .id(Self.paneTop)
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .frame(width: Theme.Metrics.columnWidth(4) * 3 + Theme.Metrics.gutter * 2 + Theme.Metrics.safeH)
            .focusSection()
            // Right from any folder lands on the first video.
            .defaultFocus($focus, model.videos.first.map { .video($0.id) }, priority: .userInitiated)
            // Back goes up one level: from the videos to their folder, then (the system) to the sidebar.
            // The videos glide back to their top on the way, so the folder shows as it started.
            .onExitCommand {
                focus = .folder(folder.id)
                withAnimation(Theme.Motion.glide) { pane.scrollTo(Self.paneTop, anchor: .top) }
            }
        }
    }

    /// The top of a folder's videos, to scroll back to.
    private static let paneTop = "top"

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
            withAnimation(Theme.Motion.fade) {
                lists = fresh
                if selectedID == nil || !folders.contains(where: { $0.id == selectedID }) { selectedID = folders.first?.id }
                phase = .loaded
            }
        } catch is CancellationError {
        } catch {
            phase = LibraryPhase(error)
        }
    }

    /// Back from another tab: counts and the open folder may have changed elsewhere.
    private func refresh() async {
        guard phase == .loaded, let fresh = try? await services.library.favFolders() else { return }
        lists = fresh
        if tracker.current == nil, let folder = selected { await contents.model(for: folder).load(services.library) }
    }
}

// MARK: - Folder rows

/// A folder in the list: its name, a lock when it is private, and how many videos it holds. It is
/// the label of the row's button, so it knows the row's focus, and reports it to the page's tracker.
private struct FolderRow: View {
    /// Space between the column's edge and a row's text.
    static let inset: CGFloat = 24

    let folder: FavFolderCard
    /// Called when the row takes focus: the screen shows this folder.
    let onFocus: () -> Void

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?

    var body: some View {
        HStack(spacing: 12) {
            Text(folder.folder.title).lineLimit(1)
            if folder.isPrivate { Image(systemName: "lock.fill").imageScale(.small).foregroundStyle(.secondary) }
            Spacer(minLength: 16)
            Text("\(folder.folder.mediaCount)").monospacedDigit().foregroundStyle(.secondary)
        }
        .font(Theme.Typography.cardTitle)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: isFocused) { _, focused in
            guard focused else { return }
            onFocus()
            // The room takes the colour of the folder's cover, as it would of a lockup.
            // Twelve colours are read from it: a small copy will do.
            if let cover = folder.cover { ambient?.focus(imageURL: discoverSizedImage(cover, 320, 180), tint: nil) }
        }
        .reportsFocus()
    }
}

// MARK: - Loading

/// The folder list and the first rows of videos, the shape of what is coming.
private struct FavoritesSkeleton: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 110, height: 30)
                    .padding(.leading, FolderRow.inset)
                    .frame(height: 66)
                    .padding(.top, Theme.Metrics.controlBarTop)
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.Palette.placeholder).frame(height: 64)
                }
            }
            .padding(.leading, Theme.Metrics.safeH)
            .frame(width: Theme.Metrics.safeH + Theme.Metrics.columnWidth(4), alignment: .leading)
            FolderPageSkeleton(layout: .pane)
        }
    }
}
