import SwiftUI
import BiliKit

/// 稍后再看 (SPEC 6.8): the videos the user saved for later. The ControlBar holds the count and
/// running time on the left; the filter, 清除已看完 and 播放全部, the one primary button, on the
/// right. 播放全部 has focus first and plays the list in order.
///
/// Also pushed from the home page's 稍后再看 shelf, where no sidebar pill names the page: there the
/// ControlBar starts with the page title, and the count follows it (SPEC 3.6).
struct WatchLaterScreen: View {
    enum Focus: Hashable { case playAll, filter, clearWatched, video(String) }
    enum Filter: Hashable { case all, unwatched }

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    /// Optional: SwiftUI resolves navigation destinations in a pass where the tab's navigator is missing.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var videos: [LibraryVideo] = []
    @State private var phase: LibraryPhase = .loading
    @State private var filter: Filter = .all
    @State private var isConfirmingClear = false
    @State private var hasAppeared = false
    @State private var keys = LibraryGridKeys()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: Focus?
    @State private var tracker = FocusTracker<Focus>()
    @State private var landings = LibraryLandings()

    /// What the filter lets through, in list order.
    private var shown: [LibraryVideo] { visible(videos) }

    private func visible(_ list: [LibraryVideo]) -> [LibraryVideo] {
        filter == .all ? list : list.filter { !$0.card.isWatched }
    }

    /// Opened from another tab's page rather than from the sidebar.
    private var isPushed: Bool { navigator.map { $0.tab != .watchLater } ?? false }

    var body: some View {
        let shown = shown
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                if showsControls { controls(shown) }
                content(shown)
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.35)
        .defaultFocus($focus, .playAll)
        .screenID("watchLater")
        .task(id: account.isLoggedIn) {
            await load()
            // While the list loaded, the filter was the one thing to focus. The page starts on 播放全部.
            if tracker.current == .filter, !self.shown.isEmpty { focus = .playAll }
        }
        .onAppear {
            if hasAppeared { Task { await refresh() } }
            hasAppeared = true
        }
        .onChange(of: player.current == nil) { _, closed in
            guard closed else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await refresh()
            }
        }
        .confirmationDialog("清除看完的视频？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { clearWatched() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已经看完的视频会从稍后再看里移除。")
        }
    }

    /// Without an account, after a failure, or with nothing saved, the controls have nothing to act on.
    private var showsControls: Bool {
        switch phase {
        case .loading: true
        case .loaded: !videos.isEmpty
        case .needsLogin, .failed: false
        }
    }

    // MARK: - Controls

    private func controls(_ shown: [LibraryVideo]) -> some View {
        ControlBar {
            if phase == .loading {
                LibraryTitleSkeleton(width: isPushed ? 480 : 300, height: isPushed ? 56 : 30)
            } else if isPushed {
                LibraryPageTitle(title: "稍后再看", note: summary(shown))
            } else {
                Text(summary(shown))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.fade, value: shown.count)
            }
        } trailing: {
            FilterMenuButton(title: "筛选", selection: Binding(get: { filter }, set: { value in
                withAnimation(Theme.Motion.fade) { filter = value }
            }), choices: [Choice(.all, "全部"), Choice(.unwatched, "未看完")])
            .focused($focus, equals: .filter)
            // Reports once `FilterMenuButton`'s label carries `.reportsFocus()`.
            .tracksFocus(.filter, in: tracker)
            .accessibilityIdentifier("watchLater.filter")
            Button { isConfirmingClear = true } label: { Label("清除已看完", systemImage: "checkmark.circle").reportsFocus() }
                .disabled(!videos.contains { $0.card.isWatched })
                .focused($focus, equals: .clearWatched)
                .tracksFocus(.clearWatched, in: tracker)
                .accessibilityIdentifier("watchLater.clearWatched")
            Button(action: playAll) { LibraryPlayAllLabel(cover: shown.first?.card.coverURL(width: 672, height: 378)) }
                .libraryPrimaryAction(isEnabled: !shown.isEmpty)
                .focused($focus, equals: .playAll)
                .tracksFocus(.playAll, in: tracker)
                .accessibilityIdentifier("watchLater.playAll")
        }
        // Up from any card lands on the page's primary button.
        .defaultFocus($focus, .playAll, priority: .userInitiated)
    }

    /// "14 个视频 · 共 5 小时 12 分".
    private func summary(_ shown: [LibraryVideo]) -> String {
        let seconds = shown.reduce(0) { $0 + ($1.card.durationSeconds ?? 0) }
        return ["\(shown.count) 个视频", totalDurationText(seconds).map { "共 \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Content

    @ViewBuilder private func content(_ shown: [LibraryVideo]) -> some View {
        switch phase {
        case .loading:
            GridSkeleton(columns: 4, rows: 2)
                .padding(.top, Theme.Metrics.headerSpacing)
                .padding(.horizontal, Theme.Metrics.safeH)
                .libraryTestID("watchLater.loading")
        case .needsLogin:
            LoginRequiredView(message: "登录后，你在手机和电脑上加入稍后再看的视频会出现在这里，可以一口气连着看完。")
                .libraryTestID("watchLater.loginRequired")
                .libraryCenteredOnScreen()
        case .failed(let message):
            ErrorStateView(message: message) { Task { await load() } }
                .libraryTestID("watchLater.error")
                .libraryCenteredOnScreen()
        case .loaded where videos.isEmpty:
            LibraryEmptyState(title: "稍后再看是空的", message: "在任何视频上长按，选择「稍后再看」，它就会出现在这里。",
                              systemImage: "text.badge.plus", actionTitle: "刷新") { Task { await load() } }
                .libraryTestID("watchLater.empty")
                .libraryCenteredOnScreen()
        case .loaded:
            // The other filter cross-fades in over the old grid, in place.
            ZStack(alignment: .topLeading) {
                Group {
                    if shown.isEmpty {
                        LibraryEmptyState(title: "都看完了", message: "稍后再看里的视频都已经看完。", systemImage: "checkmark.circle",
                                          actionTitle: "查看全部") { withAnimation(Theme.Motion.fade) { filter = .all } }
                            .libraryTestID("watchLater.empty")
                            .frame(minHeight: 600)
                    } else {
                        grid(shown)
                    }
                }
                .id(filter)
                .transition(.opacity)
            }
        }
    }

    private func grid(_ shown: [LibraryVideo]) -> some View {
        LockupGrid(items: shown.map { keys.cell($0) }, prefetch: { $0.item.card.coverURL(width: 672, height: 378) }) { cell in
            let video = cell.item
            VideoLockup(model: LockupModel(video.card, meta: Self.meta(video.card), isFollowed: follows.isFollowed(video.card.ownerMID))) {
                player.play(.video(video.card))
            }
            .focused($focus, equals: .video(video.id))
            .tracksFocus(.video(video.id), in: tracker)
            .onFocusReport { if $0 { landings.record(video.id) } }
            .videoContextMenu(video.card, extra: [
                MenuAction(id: "removeWatchLater", title: "移除", systemImage: "trash", isDestructive: true) { remove(video) },
            ])
            .transition(LibraryMotion.card)
        }
        .padding(.top, Theme.Metrics.headerSpacing)
        .padding(.horizontal, Theme.Metrics.safeH)
    }

    /// The position for a video started, else the play count.
    private static func meta(_ card: VideoCard) -> String? {
        if card.isWatched { return "已看完" }
        if let progress = card.progress, progress > 0 { return "看到 \(BiliFormat.duration(progress))" }
        return card.viewsText.map { "\($0) 播放" }
    }

    // MARK: - Loading

    private func load() async {
        if phase != .loaded { phase = .loading }
        do {
            let fresh = try await services.library.watchLater()
            withAnimation(Theme.Motion.fade) {
                videos = fresh
                phase = .loaded
            }
        } catch is CancellationError {
        } catch {
            videos = []
            phase = LibraryPhase(error)
        }
    }

    /// Reloads quietly. While a video has focus only the progress of the videos on screen changes,
    /// so nothing moves under it.
    private func refresh() async {
        guard phase == .loaded, let fresh = try? await services.library.watchLater() else { return }
        if case .video = tracker.current {
            let cards = Dictionary(fresh.map { ($0.aid, $0) }, uniquingKeysWith: { first, _ in first })
            videos = videos.map { cards[$0.aid] ?? $0 }
        } else {
            withAnimation(LibraryMotion.fill) { videos = fresh }
        }
    }

    // MARK: - Actions

    private func playAll() {
        guard let first = shown.first else { return }
        player.play(.video(first.card, queue: shown.dropFirst().map(\.card)))
    }

    private func remove(_ video: LibraryVideo) {
        Task {
            let started = ContinuousClock.now
            do {
                try await services.library.removeFromWatchLater(video)
            } catch {
                report(error)
                return
            }
            // Said at once; the card itself leaves once the menu has handed focus back to it.
            ToastCenter.shared.show("已从稍后再看移除")
            let cardHasFocus = await LibraryMotion.menuHasClosed(on: video.id, since: started, landings: landings)
            let ids = shown.map(\.id)
            let next = LibraryMotion.successor(of: video.id, in: ids)
            withAnimation(LibraryMotion.fill) {
                keys.reflow(from: ids, to: ids.filter { $0 != video.id }, columns: 4, keeping: cardHasFocus ? next : nil)
                videos.removeAll { $0.aid == video.aid }
                if cardHasFocus { focus = next.map { .video($0) } ?? .playAll }
            }
        }
    }

    private func clearWatched() {
        Task {
            do {
                try await services.library.clearWatchedFromWatchLater()
                let fresh = try await services.library.watchLater()
                let removed = videos.count - fresh.count
                withAnimation(LibraryMotion.fill) {
                    keys.reflow(from: shown.map(\.id), to: visible(fresh).map(\.id), columns: 4)
                    videos = fresh
                    // 清除已看完 has nothing left to clear and turns off: focus moves on to 播放全部.
                    if tracker.current == .clearWatched, !fresh.isEmpty { focus = .playAll }
                }
                ToastCenter.shared.show(removed > 0 ? "已清除 \(removed) 个看完的视频" : "没有看完的视频")
            } catch {
                report(error)
            }
        }
    }

    private func report(_ error: Error) {
        if let bili = error as? BiliError, bili.isNotLoggedIn {
            account.requireLogin()
        } else {
            ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
        }
    }
}

private extension VideoCard {
    /// Watched to the end, or close enough that playing would start over (the player resumes below 95 %).
    var isWatched: Bool {
        guard let progress else { return false }
        if progress < 0 { return true }
        guard let duration = durationSeconds, duration > 0 else { return false }
        return Double(progress) >= Double(duration) * 0.95
    }
}

/// "1 小时 12 分", "8 分钟": the length of a list of videos.
private func totalDurationText(_ seconds: Int) -> String? {
    guard seconds >= 60 else { return nil }
    let hours = seconds / 3600, minutes = seconds % 3600 / 60
    if hours == 0 { return "\(minutes) 分钟" }
    return minutes == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes) 分"
}
