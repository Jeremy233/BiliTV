import SwiftUI
import BiliKit

/// The index of a channel (SPEC 6.12): every season, narrowed by the channel's filters (类型, 地区,
/// 状态, 年份, 季度, 风格, 付费) and sorted by its orders, six posters a row, loading more as the
/// user moves down. Changing a filter keeps focus on that filter; the results fade to the new ones.
struct PGCIndexScreen: View {
    let route: PGCIndexRoute

    @Environment(\.services) private var services
    /// Optional: a pushed screen may not find the tab's navigator (see `pgcSeasonDestination`).
    @Environment(Navigator.self) private var navigator: Navigator?

    private enum Phase: Equatable { case loading, loaded, failed(String) }

    @State private var phase = Phase.loading
    @State private var conditions: PGCIndexFilters?
    @State private var chosen: [String: String]
    @State private var order: String?
    @State private var cards: [PGCSeasonCard] = []
    @State private var total = 0
    @State private var nextPage: Int?
    @State private var isLoadingMore = false
    /// The query the cards on screen answer; changes once the new results are in.
    @State private var shownQuery: Query?
    @State private var opened: SeasonRef?
    @FocusState private var focused: Int?
    /// After 清除筛选 the button is gone; focus goes to the first result.
    @State private var focusFirstResult = false

    init(route: PGCIndexRoute) {
        self.route = route
        _chosen = State(initialValue: route.filters)
        _order = State(initialValue: route.order)
    }

    private var channel: PGCChannel { route.channel }
    private var query: Query { Query(filters: chosen, order: order) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                PGCPageTop(title: "全部\(channel.title)", note: shownQuery == nil ? nil : "共 \(total) 部") {
                    if let conditions {
                        filters(conditions)
                        if !conditions.orders.isEmpty {
                            FilterMenuButton(title: "排序", selection: orderBinding(conditions),
                                             choices: conditions.orders.map { Choice($0.field, $0.name) }, systemImage: "arrow.up.arrow.down")
                                // Its whole label; the filters give way and scroll instead.
                                .fixedSize()
                                .accessibilityIdentifier("index.sort")
                        }
                    } else if phase == .loading {
                        ForEach(0..<3, id: \.self) { _ in PGCControlSkeleton(width: 250) }
                        PGCControlSkeleton(width: 300)
                    }
                }
                ZStack(alignment: .topLeading) { content }
                    .animation(Theme.Motion.fade, value: shownQuery)
                    .animation(Theme.Motion.fade, value: phase)
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.36)
        // The first poster; the filters are one press up.
        .defaultFocus($focused, cards.first?.seasonID, priority: .userInitiated)
        .screenID("pgcIndex")
        .pgcSeasonDestination($opened)
        .task(id: query) { await reload() }
    }

    private struct Query: Hashable {
        let filters: [String: String]
        let order: String?
    }

    // MARK: Filters

    /// The filters SPEC names, in its order; 年份 is `year` or, for some channels, `release_date`.
    private static let fieldOrder = ["season_version", "area", "is_finish", "year", "release_date", "season_month", "style_id",
                                     "season_status"]

    /// The filter menus, right of the title and before the sort menu. When they do not all fit, the
    /// row scrolls as focus moves along it, its ends fading out.
    private func filters(_ conditions: PGCIndexFilters) -> some View {
        let filters = conditions.filters
            .filter { !$0.options.isEmpty && Self.fieldOrder.contains($0.field) }
            .sorted { Self.fieldOrder.firstIndex(of: $0.field)! < Self.fieldOrder.firstIndex(of: $1.field)! }
        let row = HStack(spacing: 20) {
            ForEach(filters) { filter in
                FilterMenuButton(title: filter.name, selection: binding(filter),
                                 choices: filter.options.map { Choice($0.value, $0.name) }, systemImage: icon(filter.field))
                    .fixedSize()
                    .accessibilityIdentifier("index.filter.\(filter.field)")
            }
        }
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) {
                row
                    .padding(.horizontal, Self.fade)
                    // Room for the lift of a focused button inside the clipped row.
                    .padding(.vertical, 24)
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                }
            }
            .padding(.vertical, -24)
            // The fade reaches into the gap after the title, so the first menu starts where it would.
            .padding(.leading, -Self.fade)
        }
        // All the bar's width up to the sort menu, before the bar's spacer takes any.
        .layoutPriority(1)
    }

    /// Width of the fade at each end of a scrolling filter row.
    private static let fade: CGFloat = 36

    private func binding(_ filter: PGCIndexFilter) -> Binding<String> {
        let all = filter.options.first?.value ?? "-1"
        return Binding(get: { chosen[filter.field] ?? all },
                       set: { chosen[filter.field] = $0 == all ? nil : $0 })
    }

    private func orderBinding(_ conditions: PGCIndexFilters) -> Binding<String> {
        Binding(get: { order ?? conditions.orders.first?.field ?? "" }, set: { order = $0 })
    }

    private func icon(_ field: String) -> String {
        switch field {
        case "season_version": "square.stack"
        case "area": "globe.asia.australia"
        case "is_finish": "checkmark.circle"
        case "year", "release_date": "calendar"
        case "season_month": "leaf"
        case "style_id": "theatermasks"
        case "season_status": "yensign.circle"
        default: "line.3.horizontal.decrease"
        }
    }

    // MARK: Results

    @ViewBuilder private var content: some View {
        if let shownQuery {
            if cards.isEmpty {
                ContentUnavailableView {
                    Label("没有符合条件的内容", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("换几个筛选条件试试。")
                } actions: {
                    if !chosen.isEmpty {
                        Button("清除筛选") {
                            focusFirstResult = true
                            chosen = [:]
                        }
                        .accessibilityIdentifier("index.clear")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: PGCMetrics.stateHeight)
                .focusSection()
                .id(shownQuery)
                .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    LockupGrid(items: cards, columns: 6, onNearEnd: { Task { await loadMore() } },
                               prefetch: { PGCText.image($0.cover, width: 390, height: 585) }, prefetchPixels: 780) { card in
                        PosterLockup(model: PosterModel.pgc(card, subtitle: (card.statText ?? card.progressText).map(PGCText.spaced))) {
                            if let navigator { navigator.push(.season(.season(card.seasonID))) } else { opened = .season(card.seasonID) }
                        }
                        .focused($focused, equals: card.seasonID)
                    }
                    // The next page on its way: a still row where it will go.
                    if isLoadingMore {
                        HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                            ForEach(0..<6, id: \.self) { _ in SkeletonLockup(width: PGCMetrics.posterWidth, aspect: 1.5) }
                        }
                    }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                // The old results stay, quieter, until the new ones replace them.
                .opacity(phase == .loading ? 0.4 : 1)
                .id(shownQuery)
                .transition(.opacity)
            }
        } else {
            switch phase {
            case let .failed(message):
                ErrorStateView(message: message) { Task { await reload() } }
                    .frame(height: PGCMetrics.stateHeight)
            case .loading, .loaded:
                GridSkeleton(columns: 6, rows: 2, aspect: 1.5)
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .transition(.opacity)
            }
        }
    }

    private func reload() async {
        let query = query
        phase = .loading
        do {
            let conditions: PGCIndexFilters
            if let known = self.conditions { conditions = known } else { conditions = try await services.pgc.indexFilters(channel) }
            self.conditions = conditions
            let order = order ?? conditions.orders.first?.field ?? "0"
            let page = try await services.pgc.index(channel, order: order, filters: chosen, page: 1)
            guard !Task.isCancelled else { return }
            cards = page.cards
            total = page.total
            nextPage = page.nextPage
            shownQuery = query
            phase = .loaded
            if focusFirstResult {
                focusFirstResult = false
                try? await Task.sleep(for: .milliseconds(100))
                focused = cards.first?.seasonID
            }
        } catch {
            guard !Task.isCancelled else { return }
            // A failed change of filter keeps the results on screen and says so; a failed first
            // load is the page's error state.
            if shownQuery == nil {
                phase = .failed(actionErrorText(error))
            } else {
                phase = .loaded
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }

    private func loadMore() async {
        guard let next = nextPage, !isLoadingMore, phase == .loaded, let conditions else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let order = order ?? conditions.orders.first?.field ?? "0"
        guard let page = try? await services.pgc.index(channel, order: order, filters: chosen, page: next) else { return }
        let seen = Set(cards.map(\.seasonID))
        cards += page.cards.filter { !seen.contains($0.seasonID) }
        nextPage = page.nextPage
    }
}
