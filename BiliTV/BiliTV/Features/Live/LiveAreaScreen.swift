import SwiftUI
import BiliKit

/// The rooms of one live area (SPEC 6.13): its sub-areas in a row and a 4-column grid.
///
/// Bilibili's risk control refuses area lists to logged-out viewers (code -352). The page then says
/// so, with the code, instead of showing an empty grid; nothing here tries to get around it.
struct LiveAreaScreen: View {
    let parentID: Int
    let areaID: Int
    let name: String

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @State private var area: LiveArea?
    @State private var selected: Int?
    @State private var feed: LiveRoomFeed?
    @FocusState private var focusedChip: Int?

    private var current: Int { selected ?? areaID }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 44) {
                Text(area?.name ?? (name.isEmpty ? "直播分区" : name))
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, Theme.Metrics.safeH)
                subAreaRow
                content
                    .padding(.horizontal, Theme.Metrics.safeH)
                    // So Down from the chips reaches a state's button, wherever it sits.
                    .focusSection()
            }
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.35)
        .screenID("liveArea")
        .onPlayPauseCommand { Task { await feed?.reload() } }
        .task {
            if area == nil { area = try? await services.live.areas().first { $0.id == parentID } }
            if feed == nil { select(current) }
            await feed?.loadIfNeeded()
        }
    }

    // MARK: - Sub-areas

    private var subAreaRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 22) {
                chip(id: 0, title: "全部", icon: nil)
                ForEach(area?.subAreas ?? []) { sub in chip(id: sub.id, title: sub.name, icon: sub.icon) }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, 24)
        }
        .scrollClipDisabled()
        .padding(.vertical, -24)
        .focusSection()
        // Focus comes into the row on the chosen sub-area: on entry, and on the way up from the grid,
        // where only that chip takes focus until focus is in the row.
        .defaultFocus($focusedChip, current)
    }

    private func chip(id: Int, title: String, icon: URL?) -> some View {
        Button { select(id) } label: {
            HStack(spacing: 14) {
                if let icon {
                    RemoteImage(url: icon, maxPixel: 96)
                        .frame(width: 36, height: 36)
                        .clipShape(.rect(cornerRadius: 9, style: .continuous))
                }
                Text(title)
            }
        }
        .buttonStyle(LiveChipStyle(isSelected: id == current))
        .focused($focusedChip, equals: id)
        .disabled(focusedChip == nil && id != current)
        .accessibilityIdentifier("liveArea.sub.\(id)")
        .accessibilityAddTraits(id == current ? .isSelected : [])
    }

    private func select(_ id: Int) {
        guard feed == nil || id != current else { return }
        selected = id
        let live = services.live
        let parent = parentID
        let next = LiveRoomFeed { page in try await live.rooms(parentAreaID: parent, areaID: id, page: page) }
        feed = next
        Task { await next.loadIfNeeded() }
    }

    // MARK: - Rooms

    @ViewBuilder private var content: some View {
        if let feed {
            switch feed.phase {
            case let .refused(code):
                LiveStateView(title: "分区列表暂时无法获取", message: refusalText(code), systemImage: "hand.raised",
                              actionTitle: "重试") { Task { await feed.reload() } }
            case let .failed(message):
                ErrorStateView(message: message) { Task { await feed.reload() } }
            case .loaded where feed.rooms.isEmpty:
                LiveStateView(title: "这个分区现在没有直播", message: "换一个分区看看，或者过一会儿再来。", actionTitle: "刷新") {
                    Task { await feed.reload() }
                }
            case .loaded:
                LockupGrid(items: feed.rooms, onNearEnd: { Task { await feed.loadMore() } }) { card in
                    LiveRoomLockup(card: card, section: "area") {
                        player.play(LiveDirectory.playRequest(for: card, in: feed.rooms, sourceID: "area.\(card.roomID)"))
                    }
                }
                if feed.isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding(40) }
            case .idle, .loading:
                GridSkeleton()
            }
        } else {
            GridSkeleton()
        }
    }

    private func refusalText(_ code: Int) -> String {
        let reason = "B 站的风控拒绝了分区直播列表的请求（错误码 \(code)）。"
        return account.isLoggedIn ? reason + "可以稍后再试。" : reason + "未登录时常会这样，可以稍后再试，或者先回直播首页看看推荐。"
    }
}
