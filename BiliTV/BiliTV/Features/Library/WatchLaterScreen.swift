import SwiftUI
import BiliKit

/// 稍后再看 (SPEC 6.8): the videos the user saved for later. 播放全部 plays the list in order.
struct WatchLaterScreen: View {
    enum Focus: Hashable { case playAll, filter, clearWatched, video(String) }
    enum Filter: Hashable { case all, unwatched }

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @Environment(AmbientLight.self) private var ambient
    @State private var videos: [LibraryVideo] = []
    @State private var phase: LibraryPhase = .loading
    @State private var filter: Filter = .all
    @State private var isConfirmingClear = false
    @State private var hasAppeared = false
    @FocusState private var focus: Focus?

    /// What the filter lets through, in list order.
    private var shown: [LibraryVideo] { filter == .all ? videos : videos.filter { !$0.card.isWatched } }

    var body: some View {
        ScreenScroll {
            content
        }
        .ambientBackground(intensity: 0.35)
        .screenID("watchLater")
        .task(id: account.isLoggedIn) { await load() }
        .onAppear {
            if hasAppeared { Task { await refresh() } }
            hasAppeared = true
        }
        .onChange(of: focus) { _, focus in
            // 播放全部 lights the room with the video it starts with.
            guard focus == .playAll, let url = shown.first?.card.coverURL(width: 672, height: 378) else { return }
            Task {
                // The lockup has decoded this cover already, so its colour comes from the cache.
                let tint = await ImagePipeline.shared.image(for: url, maxPixel: 840)?.tint
                ambient.focus(imageURL: url, tint: tint)
            }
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

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            WatchLaterSkeleton()
                .padding(.vertical, Theme.Metrics.safeV)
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
            VStack(alignment: .leading, spacing: 44) {
                header
                if shown.isEmpty {
                    LibraryEmptyState(title: "都看完了", message: "稍后再看里的视频都已经看完。", systemImage: "checkmark.circle",
                                      actionTitle: "查看全部") { filter = .all }
                        .libraryTestID("watchLater.empty")
                } else {
                    grid
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, Theme.Metrics.safeV)
            .defaultFocus($focus, .playAll)
        }
    }

    /// 播放全部, the filter and 清除已看完 on the left; the count and the running time on the right.
    private var header: some View {
        HStack(spacing: 24) {
            Button(action: playAll) { Label("播放全部", systemImage: "play.fill") }
                .primaryAction()
                .focused($focus, equals: .playAll)
                .accessibilityIdentifier("watchLater.playAll")
            FilterMenuButton(title: "筛选", selection: Binding(get: { filter }, set: { value in
                withAnimation(LibraryMotion.fill) { filter = value }
            }), choices: [Choice(.all, "全部"), Choice(.unwatched, "未看完")])
            .focused($focus, equals: .filter)
            .accessibilityIdentifier("watchLater.filter")
            Button { isConfirmingClear = true } label: { Label("清除已看完", systemImage: "checkmark.circle") }
                .focused($focus, equals: .clearWatched)
                .accessibilityIdentifier("watchLater.clearWatched")
            Spacer(minLength: 24)
            Text(summary)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(Theme.Motion.quick, value: summary)
        }
        .focusSection()
    }

    /// "14 个视频 · 共 5 小时 12 分".
    private var summary: String {
        let seconds = shown.reduce(0) { $0 + ($1.card.durationSeconds ?? 0) }
        return ["\(shown.count) 个视频", totalDurationText(seconds).map { "共 \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var grid: some View {
        LockupGrid(items: shown) { video in
            VideoLockup(model: LockupModel(video.card, meta: Self.meta(video.card), isFollowed: follows.isFollowed(video.card.ownerMID))) {
                player.play(.video(video.card))
            }
            .focused($focus, equals: .video(video.id))
            .videoContextMenu(video.card, extra: [
                MenuAction(id: "removeWatchLater", title: "移除", systemImage: "trash", isDestructive: true) { remove(video) },
            ])
            .transition(LibraryMotion.removal)
        }
    }

    /// The position for a video started, else the play count.
    private static func meta(_ card: VideoCard) -> String? {
        if card.isWatched { return "已看完" }
        if let progress = card.progress, progress > 0 { return "看到 \(BiliFormat.duration(progress))" }
        return card.viewsText.map { "\($0) 播放" }
    }

    // MARK: - Loading

    private func load() async {
        if videos.isEmpty || phase != .loaded { phase = .loading }
        do {
            let fresh = try await services.library.watchLater()
            withAnimation(Theme.Motion.quick) {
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
        if case .video = focus {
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
            let cardHasFocus = await LibraryMotion.menuHasClosed(since: started) { focus == .video(video.id) }
            let next = LibraryMotion.successor(of: video.id, in: shown.map(\.id))
            withAnimation(LibraryMotion.fill) {
                videos.removeAll { $0.aid == video.aid }
                if cardHasFocus { focus = next.map { .video($0) } ?? .playAll }
            }
            ToastCenter.shared.show("已从稍后再看移除")
        }
    }

    private func clearWatched() {
        Task {
            do {
                try await services.library.clearWatchedFromWatchLater()
                let fresh = try await services.library.watchLater()
                let removed = videos.count - fresh.count
                withAnimation(LibraryMotion.fill) { videos = fresh }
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

/// The header buttons and two rows of the grid.
private struct WatchLaterSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            HStack(spacing: 24) {
                ForEach([240, 220, 250], id: \.self) { width in
                    Capsule().fill(Theme.Palette.placeholder).frame(width: CGFloat(width), height: 66)
                }
            }
            GridSkeleton(columns: 4, rows: 2)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .libraryTestID("watchLater.loading")
    }
}
