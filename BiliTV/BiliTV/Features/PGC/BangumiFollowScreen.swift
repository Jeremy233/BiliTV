import SwiftUI
import BiliKit

/// 追番追剧: the seasons the user follows. 追番 or 追剧 at the top, the status (全部, 想看, 在看,
/// 看过) on the right, then six posters a row with how far the user is, how far the season is, and a
/// dot when there is a new episode the user has not seen. Holding Select moves a season between
/// lists or unfollows it.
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
    @State private var nextPage: Int?
    @State private var isLoadingMore = false
    @FocusState private var focused: Int?

    var body: some View {
        ScreenScroll {
            if account.isLoggedIn {
                VStack(alignment: .leading, spacing: 44) {
                    HStack {
                        GlassSegmented(selection: $kind, choices: PGCFollowKind.allCases.map { Choice($0, $0.title) })
                            .frame(width: 440)
                            .accessibilityIdentifier("bangumi.kind")
                        Spacer()
                        FilterMenuButton(title: "状态", selection: $status,
                                         choices: [Choice(nil, "全部")] + PGCFollowStatus.allCases.map { Choice(Optional($0), $0.title) })
                            .accessibilityIdentifier("bangumi.status")
                    }
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .focusSection()
                    content
                }
                .padding(.vertical, Theme.Metrics.safeV)
            } else {
                LoginRequiredView(message: "登录后，这里会显示你追的番剧和剧集，以及它们更新到了哪一集。")
                    .containerRelativeFrame(.vertical)
            }
        }
        .ambientBackground(intensity: 0.34)
        .defaultFocus($focused, items.first?.id, priority: .userInitiated)
        .screenID("bangumi")
        .pgcDestinations()
        .task(id: Query(kind: kind, status: status, mid: account.profile?.mid)) { await reload() }
    }

    private struct Query: Hashable {
        let kind: PGCFollowKind
        let status: PGCFollowStatus?
        let mid: Int?
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            GridSkeleton(columns: 6, rows: 2, aspect: 1.5).padding(.horizontal, Theme.Metrics.safeH)
        case let .failed(message):
            ErrorStateView(message: message) { Task { await reload() } }
        case .loaded where items.isEmpty:
            VStack(spacing: 10) {
                EmptyStateView(title: status.map { "「\($0.title)」里还没有内容" } ?? "还没有\(kind.title)",
                               message: "在剧集页按「\(kind.title)」，它就会出现在这里。", systemImage: "heart")
                Button("去找找看") { navigator?.push(PGCIndexRoute(channel: kind == .anime ? .anime : .tv)) }
                    .accessibilityIdentifier("bangumi.browse")
            }
            .frame(maxWidth: .infinity)
            // Down from anywhere in the header reaches the button.
            .focusSection()
        case .loaded:
            LockupGrid(items: items, columns: 6, onNearEnd: { Task { await loadMore() } }) { item in
                PGCFollowPosterLockup(item: item) { navigator?.push(.season(.season(item.id))) }
                    .focused($focused, equals: item.id)
                    .contextMenu { menu(item) }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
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

    private func reload() async {
        guard let mid = account.profile?.mid else { return }
        phase = .loading
        do {
            let page = try await services.pgc.followList(mid: mid, kind: kind, status: status, page: 1)
            guard !Task.isCancelled else { return }
            items = page.items
            nextPage = page.nextPage
            phase = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            if let bili = error as? BiliError, bili.isNotLoggedIn { return account.requireLogin() }
            phase = .failed(actionErrorText(error))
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

    /// The poster folds away, the ones after it move up, and focus lands on the one that took its place.
    /// The menu hands focus back to the poster first, then focus moves on before the poster goes:
    /// moving it while the menu was still closing left nothing focused once the poster had gone.
    private func remove(_ item: PGCFollowItem) async {
        await waitForFocus(on: item.id, timeout: .seconds(2))
        guard let index = items.firstIndex(of: item) else { return }
        let next = items.indices.contains(index + 1) ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
        if let next {
            focused = next
            await waitForFocus(on: next, timeout: .seconds(1))
        }
        withAnimation(Theme.Motion.spring) { items.removeAll { $0.id == item.id } }
    }

    /// Returns once focus is on the poster with this id, or after `timeout`.
    private func waitForFocus(on id: Int, timeout: Duration) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while focused != id, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
