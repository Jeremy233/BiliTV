import SwiftUI
import BiliKit

/// 追番追剧 (SPEC 6.10): the seasons the user follows. 追番 or 追剧 on the left of the control bar, the
/// status (全部, 想看, 在看, 看过) on the right, then six posters a row with how far the user is, how far
/// the season is, and a dot when there is a new episode the user has not seen. Holding Select moves a
/// season between lists or unfollows it.
struct BangumiFollowScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?

    private enum Phase: Equatable { case loading, loaded, failed(String) }

    @State private var kind = PGCLaunch.bangumiKind ?? .anime
    @State private var status = PGCLaunch.bangumiStatus
    @State private var phase = Phase.loading
    @State private var items: [PGCFollowItem] = []
    /// The list the posters on screen belong to; changes once the new list is in.
    @State private var shownQuery: Query?
    @State private var nextPage: Int?
    @State private var isLoadingMore = false
    /// Moves focus; never read (see `FocusTracker`): `tracker` says which poster has it.
    @FocusState private var focused: Int?
    @State private var tracker = FocusTracker<Int>()
    /// Whether focus is below the first row, for Back; set only when that changes.
    @State private var place = PGCFollowPlace()

    private static let columns = 6

    private var query: Query { Query(kind: kind, status: status, mid: account.profile?.mid) }

    var body: some View {
        ScreenScroll {
            if account.isLoggedIn {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    ControlBar {
                        GlassSegmented(selection: $kind, choices: PGCFollowKind.allCases.map { Choice($0, $0.title) })
                            .fixedSize()
                            .accessibilityIdentifier("bangumi.kind")
                    } trailing: {
                        FilterMenuButton(title: "状态", selection: $status,
                                         choices: [Choice(nil, "全部")] + PGCFollowStatus.allCases.map { Choice(Optional($0), $0.title) })
                            .accessibilityIdentifier("bangumi.status")
                    }
                    ZStack(alignment: .topLeading) { content }
                        .animation(Theme.Motion.fade, value: shownQuery)
                        .animation(Theme.Motion.fade, value: phase)
                        // Back from below the first row (SPEC 4): to the top of the page and its
                        // first poster. From the first row it opens the sidebar, as the system does.
                        .modifier(PGCBackToTop(place: place) { backToTop() })
                }
                .padding(.bottom, Theme.Metrics.safeV)
            } else {
                LoginRequiredView(message: "登录后，这里会显示你追的番剧和剧集，以及它们更新到了哪一集。")
                    .containerRelativeFrame(.vertical)
            }
        }
        .ambientBackground(intensity: 0.36)
        .defaultFocus($focused, items.first?.id, priority: .userInitiated)
        .screenID("bangumi")
        .onAppear { tracker.onMove = { _, new in focusMoved(to: new) } }
        // A poster removed before the one with focus can move it up a row without a move of focus.
        .onChange(of: items) { focusMoved(to: tracker.current) }
        .pgcDestinations()
        .task(id: query) { await reload() }
    }

    private struct Query: Hashable {
        let kind: PGCFollowKind
        let status: PGCFollowStatus?
        let mid: Int?
    }

    @ViewBuilder private var content: some View {
        if shownQuery != nil {
            if items.isEmpty {
                ContentUnavailableView {
                    Label(status.map { "「\($0.title)」里还没有内容" } ?? "还没有\(kind.title)", systemImage: "heart")
                } description: {
                    Text("在剧集页按「\(kind.title)」，它就会出现在这里。")
                } actions: {
                    Button("去找找看") { navigator?.push(PGCIndexRoute(channel: kind == .anime ? .anime : .tv)) }
                        .accessibilityIdentifier("bangumi.browse")
                }
                .frame(maxWidth: .infinity)
                .frame(height: PGCMetrics.stateHeight)
                // Down from anywhere in the control bar reaches the button.
                .focusSection()
                .id(shownQuery)
                .transition(.pgcSwap)
            } else {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    LockupGrid(items: items, columns: Self.columns, onNearEnd: { Task { await loadMore() } },
                               prefetch: { PGCText.image($0.card.cover, width: 390, height: 585) }, prefetchPixels: 780) { item in
                        PGCFollowPosterLockup(item: item) { navigator?.push(.season(.season(item.id))) }
                            .focused($focused, equals: item.id)
                            .tracksFocus(item.id, in: tracker)
                            .contextMenu { menu(item) }
                    }
                    if isLoadingMore {
                        HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                            ForEach(0..<Self.columns, id: \.self) { _ in SkeletonLockup(width: PGCMetrics.posterWidth, aspect: 1.5) }
                        }
                    }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                // The old list stays, quieter, until the new one replaces it.
                .opacity(phase == .loading ? 0.4 : 1)
                .id(shownQuery)
                .transition(.pgcSwap)
            }
        } else {
            switch phase {
            case let .failed(message):
                ErrorStateView(message: message) { Task { await reload() } }
                    .frame(height: PGCMetrics.stateHeight)
            case .loading, .loaded:
                GridSkeleton(columns: Self.columns, rows: 2, aspect: 1.5)
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .transition(.pgcSwap)
            }
        }
    }

    @ViewBuilder private func menu(_ item: PGCFollowItem) -> some View {
        ForEach(PGCFollowStatus.allCases) { choice in
            Button { Task { await move(item, to: choice) } } label: {
                if choice == item.status { Label(choice.title, systemImage: "checkmark") } else { Text("移到「\(choice.title)」") }
            }
            .accessibilityIdentifier("menu.status\(choice.rawValue)")
        }
        Button("取消\(kind.title)", systemImage: "heart.slash", role: .destructive) { Task { await unfollow(item) } }
            .accessibilityIdentifier("menu.unfollow")
    }

    /// Below the first row, Back goes to the top first; on the controls or in the first row it opens
    /// the sidebar.
    private func focusMoved(to new: Int?) {
        let index = new.flatMap { id in items.firstIndex { $0.id == id } }
        let below = (index ?? 0) >= Self.columns
        if below != place.belowFirstRow { place.belowFirstRow = below }
    }

    /// The focus engine scrolls the page up to the first poster, in one movement.
    private func backToTop() {
        focused = items.first?.id
    }

    private func reload() async {
        guard let mid = account.profile?.mid else { return }
        let query = query
        phase = .loading
        do {
            let page = try await services.pgc.followList(mid: mid, kind: kind, status: status, page: 1)
            guard !Task.isCancelled else { return }
            items = page.items
            nextPage = page.nextPage
            shownQuery = query
            phase = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            if let bili = error as? BiliError, bili.isNotLoggedIn { return account.requireLogin() }
            if shownQuery == nil {
                phase = .failed(actionErrorText(error))
            } else {
                phase = .loaded
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }

    private func loadMore() async {
        guard let mid = account.profile?.mid, let next = nextPage, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await services.pgc.followList(mid: mid, kind: kind, status: status, page: next) else { return }
        let seen = Set(items.map(\.id))
        items += page.items.filter { !seen.contains($0.id) }
        nextPage = page.nextPage
    }

    private func move(_ item: PGCFollowItem, to choice: PGCFollowStatus) async {
        guard choice != item.status else { return }
        do {
            try await services.pgc.setFollowStatus(seasonID: item.id, choice)
            ToastCenter.shared.show("已移到「\(choice.title)」")
            if status != nil, status != choice {
                await remove(item)
            } else if let index = items.firstIndex(of: item) {
                items[index] = PGCFollowItem(card: item.card, status: choice, watchProgress: item.watchProgress)
            }
        } catch {
            PGCAction.report(error, account: account)
        }
    }

    private func unfollow(_ item: PGCFollowItem) async {
        do {
            try await services.pgc.setFollow(seasonID: item.id, false)
            ToastCenter.shared.show("已取消\(kind.title)", systemImage: "heart.slash")
            await remove(item)
        } catch {
            PGCAction.report(error, account: account)
        }
    }

    /// The poster fades away, the ones after it glide up, and focus lands on the one that took its
    /// place. The menu hands focus back to the poster first, then focus moves on before the poster
    /// goes: moving it while the menu was still closing left nothing focused once the poster had gone.
    private func remove(_ item: PGCFollowItem) async {
        await waitForFocus(on: item.id, timeout: .seconds(2))
        guard let index = items.firstIndex(of: item) else { return }
        let next = items.indices.contains(index + 1) ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
        if let next {
            focused = next
            await waitForFocus(on: next, timeout: .seconds(1))
        }
        withAnimation(Theme.Motion.glide) { items.removeAll { $0.id == item.id } }
    }

    /// Returns once focus is on the poster with this id, or after `timeout`.
    private func waitForFocus(on id: Int, timeout: Duration) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while tracker.current != id, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

/// Whether focus is below the first row of 追番追剧, set only when that changes.
@MainActor @Observable
final class PGCFollowPlace {
    var belowFirstRow = false
}

/// Back from below the first row goes to the top first (SPEC 4); from the first row it is the system's
/// (the sidebar). A modifier of its own, so that only it follows where focus is.
private struct PGCBackToTop: ViewModifier {
    let place: PGCFollowPlace
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onExitCommand(perform: place.belowFirstRow ? action : nil)
    }
}
