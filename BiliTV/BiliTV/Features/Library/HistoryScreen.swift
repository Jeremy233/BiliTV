import SwiftUI
import BiliKit

/// 历史记录 (SPEC 6.7): what the user watched on any device, grouped into 今天, 昨天 and 更早. Each
/// card says on which device and how far; Select resumes there.
///
/// The page's ControlBar carries the first group's title on the left and the type menu and 清空 on
/// the right; the later groups have their own titles.
struct HistoryScreen: View {
    enum Focus: Hashable { case entry(String), type, clear }

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @State private var model = LibraryHistoryModel()
    @State private var isConfirmingClear = false
    @State private var hasAppeared = false
    @State private var keys = LibraryGridKeys()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: Focus?
    @State private var tracker = FocusTracker<Focus>()
    @State private var landings = LibraryLandings()

    var body: some View {
        let groups = model.groups
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                if showsControls { controls(title: groups.first?.title) }
                content(groups)
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.35)
        .defaultFocus($focus, groups.first?.entries.first.map { .entry($0.id) })
        .screenID("history")
        .task(id: account.isLoggedIn) {
            await model.load(services.library)
            // While the page loaded, the type menu was the one thing to focus. The page starts on the
            // most recent video.
            if tracker.current == .type, let first = model.groups.first?.entries.first { focus = .entry(first.id) }
        }
        .onAppear {
            // Back from another tab: bring the list up to date (see `refresh`).
            if hasAppeared { Task { await model.refresh(services.library, reorder: tracker.current == nil) } }
            hasAppeared = true
        }
        .onChange(of: player.current == nil) { _, closed in
            // The player reports its last position as it closes; read it back once it has landed.
            guard closed else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await model.refresh(services.library, reorder: tracker.current == nil)
            }
        }
        .confirmationDialog("清空所有历史记录？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("手机、电脑和电视上的观看历史都会被清空，无法恢复。")
        }
    }

    /// The type menu and 清空 have nothing to act on without an account, after a failure, or when
    /// there is no history of any type.
    private var showsControls: Bool {
        switch model.phase {
        case .loading: true
        case .loaded: !model.entries.isEmpty || model.filter != .all
        case .needsLogin, .failed: false
        }
    }

    // MARK: - Controls

    private func controls(title: String?) -> some View {
        ControlBar {
            if model.phase == .loading {
                LibraryTitleSkeleton(width: 110)
            } else if let title {
                SectionHeader(title: title)
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.fade, value: title)
            }
        } trailing: {
            FilterMenuButton(title: "类型", selection: Binding(get: { model.filter }, set: { filter in
                Task { await model.load(services.library, filter: filter) }
            }), choices: HistoryFilter.menuOrder.map { Choice($0, $0.title) })
            .focused($focus, equals: .type)
            // Reports once `FilterMenuButton`'s label carries `.reportsFocus()`.
            .tracksFocus(.type, in: tracker)
            .accessibilityIdentifier("history.type")
            Button { isConfirmingClear = true } label: { Label("清空", systemImage: "trash").reportsFocus() }
                .disabled(model.entries.isEmpty)
                .focused($focus, equals: .clear)
                .tracksFocus(.clear, in: tracker)
                .accessibilityIdentifier("history.clear")
        }
        // Up from any card lands on the first control, never by chance on 清空.
        .defaultFocus($focus, .type, priority: .userInitiated)
    }

    // MARK: - Content

    @ViewBuilder private func content(_ groups: [LibraryHistoryModel.Group]) -> some View {
        switch model.phase {
        case .loading:
            GridSkeleton(columns: 4, rows: 2)
                .padding(.top, Theme.Metrics.headerSpacing)
                .padding(.horizontal, Theme.Metrics.safeH)
                .libraryTestID("history.loading")
        case .needsLogin:
            LoginRequiredView(message: "登录后，这里会显示你在手机、电脑和电视上看过的视频，按一下就能接着看。")
                .libraryTestID("history.loginRequired")
                .libraryCenteredOnScreen()
        case .failed(let message):
            ErrorStateView(message: message) { Task { await model.load(services.library) } }
                .libraryTestID("history.error")
                .libraryCenteredOnScreen()
        case .loaded where model.entries.isEmpty:
            emptyState
        case .loaded:
            // A new type cross-fades in over the old list, in place.
            ZStack(alignment: .topLeading) {
                list(groups)
                    .id(model.listFilter)
                    .transition(.opacity.animation(Theme.Motion.fade))
            }
        }
    }

    private func list(_ groups: [LibraryHistoryModel.Group]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                let isFirst = group.id == groups.first?.id
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    // The first group's title is in the ControlBar.
                    if !isFirst { SectionHeader(title: group.title) }
                    LockupGrid(items: group.entries.map { keys.cell($0) },
                               onNearEnd: group.id == groups.last?.id ? loadMore : nil,
                               prefetch: { $0.item.lockup.coverURL }) { cell in
                        lockup(cell.item).transition(LibraryMotion.card)
                    }
                }
                .padding(.top, isFirst ? Theme.Metrics.headerSpacing : Theme.Metrics.rowSpacing)
                .transition(.opacity)
            }
            if model.isLoadingMore {
                GridSkeleton(columns: 4, rows: 1).padding(.top, Theme.Metrics.rowSpacing)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }

    @ViewBuilder private func lockup(_ entry: HistoryEntry) -> some View {
        let lockup = VideoLockup(model: entry.lockup) { play(entry) }
            .focused($focus, equals: .entry(entry.id))
            .tracksFocus(.entry(entry.id), in: tracker)
            .onFocusReport { if $0 { landings.record(entry.id) } }
        let remove = MenuAction(id: "removeHistory", title: "从历史中移除", systemImage: "trash", isDestructive: true) {
            remove(entry)
        }
        if let card = entry.card {
            lockup.videoContextMenu(card, extra: [remove])
        } else {
            // Episodes and live rooms have no video card, so the video items do not apply to them.
            lockup.contextMenu {
                Button(remove.title, systemImage: remove.systemImage, role: .destructive, action: remove.perform)
                    .accessibilityIdentifier("menu.\(remove.id)")
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if model.filter == .all {
            LibraryEmptyState(title: "还没有观看记录", message: "在手机、电脑或电视上看过的视频，都会出现在这里。",
                              systemImage: "clock", actionTitle: "刷新") {
                Task { await model.load(services.library) }
            }
            .libraryTestID("history.empty")
            .libraryCenteredOnScreen()
        } else {
            // Under the ControlBar, whose type menu leads back.
            LibraryEmptyState(title: "没有\(model.filter.title)的观看记录", message: "换个类型看看。",
                              systemImage: "clock", actionTitle: "查看全部") {
                Task { await model.load(services.library, filter: .all) }
            }
            .libraryTestID("history.empty")
            .frame(minHeight: 600)
        }
    }

    // MARK: - Actions

    private func loadMore() {
        Task { await model.loadMore(services.library) }
    }

    private func play(_ entry: HistoryEntry) {
        switch entry.target {
        case .video:
            if let card = entry.card { player.play(.video(card)) }
        case .episode(let epid):
            var request = PlayRequest.episode(epID: epid, title: entry.title, cover: entry.cover)
            request.startPosition = entry.resumePosition
            request.thumbnail = entry.lockup.coverURL
            player.play(request)
        case .liveRoom(let room):
            var request = PlayRequest.live(roomID: room, title: entry.title, cover: entry.cover)
            request.thumbnail = entry.lockup.coverURL
            player.play(request)
        case .other:
            break
        }
    }

    private func remove(_ entry: HistoryEntry) {
        Task {
            let started = ContinuousClock.now
            do {
                try await services.library.removeFromHistory(entry)
            } catch {
                report(error)
                return
            }
            // Said at once; the card itself leaves once the menu has handed focus back to it.
            ToastCenter.shared.show("已从历史中移除")
            let cardHasFocus = await LibraryMotion.menuHasClosed(on: entry.id, since: started, landings: landings)
            let next = model.successor(of: entry)
            let ids = model.groups.first { $0.entries.contains { $0.id == entry.id } }?.entries.map(\.id) ?? []
            withAnimation(LibraryMotion.fill) {
                keys.reflow(from: ids, to: ids.filter { $0 != entry.id }, columns: 4, keeping: cardHasFocus ? next?.id : nil)
                model.remove(entry)
                if cardHasFocus, let next { focus = .entry(next.id) }
            }
        }
    }

    private func clear() {
        Task {
            do {
                try await services.library.clearHistory()
            } catch {
                report(error)
                return
            }
            withAnimation(Theme.Motion.fade) { model.removeAll() }
            ToastCenter.shared.show("已清空历史记录")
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

// MARK: - Model

/// The loaded history, its type and paging.
@MainActor @Observable
final class LibraryHistoryModel {
    struct Group: Identifiable {
        let id: String
        let title: String
        let entries: [HistoryEntry]
    }

    private(set) var entries: [HistoryEntry] = []
    private(set) var phase: LibraryPhase = .loading
    /// The type picked in the menu.
    private(set) var filter: HistoryFilter = .all
    /// The type `entries` belong to. It follows `filter` once that type's first page is in.
    private(set) var listFilter: HistoryFilter = .all
    private(set) var isLoadingMore = false
    private var next: HistoryEntryCursor?
    /// Counts loads, so only the latest one lands when the type changes quickly.
    private var loads = 0

    /// 今天, 昨天, 更早, leaving out the empty ones.
    var groups: [Group] {
        let calendar = Calendar.current
        var today: [HistoryEntry] = [], yesterday: [HistoryEntry] = [], earlier: [HistoryEntry] = []
        for entry in entries {
            if calendar.isDateInToday(entry.viewedAt) { today.append(entry) }
            else if calendar.isDateInYesterday(entry.viewedAt) { yesterday.append(entry) }
            else { earlier.append(entry) }
        }
        return [Group(id: "today", title: "今天", entries: today), Group(id: "yesterday", title: "昨天", entries: yesterday),
                Group(id: "earlier", title: "更早", entries: earlier)].filter { !$0.entries.isEmpty }
    }

    /// The first page, of `filter` if given. The skeleton shows only when nothing is on screen; a new
    /// type replaces the list once it has arrived.
    func load(_ service: any LibraryService, filter: HistoryFilter? = nil) async {
        if let filter { self.filter = filter }
        if phase != .loaded { phase = .loading }
        loads += 1
        let load = loads
        do {
            let page = try await service.history(self.filter, after: nil)
            guard load == loads else { return }
            withAnimation(Theme.Motion.fade) {
                entries = page.entries
                next = page.next
                listFilter = self.filter
                phase = .loaded
            }
            await fillScreen(service)
        } catch is CancellationError {
        } catch {
            guard load == loads else { return }
            entries = []
            phase = LibraryPhase(error)
        }
    }

    /// Reloads quietly. With `reorder` (focus is not on the list) the fresh list replaces the old
    /// one; otherwise only the positions of the entries already shown change, so nothing moves under
    /// the focused card.
    func refresh(_ service: any LibraryService, reorder: Bool) async {
        guard phase == .loaded, let page = try? await service.history(filter, after: nil) else { return }
        if reorder {
            withAnimation(LibraryMotion.fill) {
                entries = page.entries
                next = page.next
            }
        } else {
            let fresh = Dictionary(page.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            entries = entries.map { old in fresh[old.id].map { old.updatingPosition(from: $0) } ?? old }
        }
    }

    /// The next page. Its skeleton row and the cards replacing it cross-fade.
    func loadMore(_ service: any LibraryService) async {
        guard let cursor = next, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        let page = try? await service.history(filter, after: cursor)
        let known = Set(entries.map(\.id))
        withAnimation(Theme.Motion.fade) {
            if let page { entries += page.entries.filter { !known.contains($0.id) } }
            isLoadingMore = false
        }
        if let page { next = page.next }
    }

    /// A first page that holds only a few entries (the rest were articles) is topped up, so the
    /// screen is not half empty while more history exists.
    private func fillScreen(_ service: any LibraryService) async {
        for _ in 0..<3 where entries.count < 8 && next != nil {
            await loadMore(service)
        }
    }

    /// The entry that takes focus once `entry` is gone: the next one in its group, the one before
    /// it, or the nearest in the groups around it.
    func successor(of entry: HistoryEntry) -> HistoryEntry? {
        let groups = self.groups
        guard let group = groups.firstIndex(where: { $0.entries.contains { $0.id == entry.id } }) else { return nil }
        if let id = LibraryMotion.successor(of: entry.id, in: groups[group].entries.map(\.id)) {
            return entries.first { $0.id == id }
        }
        if group + 1 < groups.count { return groups[group + 1].entries.first }
        return group > 0 ? groups[group - 1].entries.last : nil
    }

    func remove(_ entry: HistoryEntry) { entries.removeAll { $0.id == entry.id } }

    func removeAll() {
        entries = []
        next = nil
    }
}

// MARK: - Cards

private extension HistoryFilter {
    /// SPEC 6.7 lists the types in this order.
    static let menuOrder: [HistoryFilter] = [.all, .video, .bangumi, .live]
}

private extension HistoryEntry {
    /// Seconds to resume from: past the first five and short of the end, as the player does for videos.
    var resumePosition: Double? {
        guard let progress, progress > 5 else { return nil }
        if let duration = durationSeconds, Double(progress) >= Double(duration) * 0.95 { return nil }
        return Double(progress)
    }

    /// The same entry with the position and card of a fresher copy, keeping when it was watched so
    /// it stays where it is in the list.
    func updatingPosition(from fresh: HistoryEntry) -> HistoryEntry {
        HistoryEntry(id: id, target: target, title: title, subtitle: subtitle, cover: cover, ownerName: ownerName, ownerMID: ownerMID,
                     ownerFace: ownerFace, badge: badge, device: fresh.device, viewedAt: viewedAt, progress: fresh.progress,
                     durationSeconds: fresh.durationSeconds, card: fresh.card)
    }

    /// "电脑 · P2 · 看到 2:00", "手机 · 已看完", "平板 · 深夜单机馆".
    var infoLine: String {
        var parts = [device.title]
        switch target {
        case .liveRoom:
            if !ownerName.isEmpty { parts.append(ownerName) }
        default:
            if let page = card?.page, page > 1 { parts.append("P\(page)") }
            if let progress {
                parts.append(progress < 0 ? "已看完" : progress == 0 ? "刚开始看" : "看到 \(BiliFormat.duration(progress))")
            }
        }
        return parts.joined(separator: " · ")
    }

    var lockup: LockupModel {
        var fraction: Double?
        if let progress, let duration = durationSeconds, duration > 0 {
            fraction = progress < 0 ? 1 : min(1, Double(progress) / Double(duration))
        }
        // The info line is what a history card is for: where and how far, in place of the uploader.
        var model = LockupModel(id: card?.bvid ?? id, title: subtitle.map { "\(title)\n\($0)" } ?? title,
                                coverURL: cover.flatMap { URL(string: "\($0.absoluteString)@672w_378h_1c.webp") },
                                durationText: durationSeconds.flatMap { $0 > 0 ? BiliFormat.duration($0) : nil },
                                progress: fraction, meta: infoLine)
        switch target {
        case .video:
            break
        case .episode(let epid):
            model.badge = badge
            model.identifier = "episode.\(epid)"
        case .liveRoom(let room):
            let isLive = badge == "直播中"
            model.badge = isLive ? "直播中" : "直播"
            model.badgeIsLive = isLive
            model.identifier = "live.\(room)"
            model.title = title
        case .other:
            model.badge = badge
        }
        return model
    }
}
