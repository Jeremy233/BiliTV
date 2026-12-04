import SwiftUI
import BiliKit

/// The index of a channel: every season, narrowed by the channel's own filters (类型, 地区, 状态,
/// 年份, 季度, 风格, 付费 …) and sorted by its own orders, six posters a row, loading more as the
/// user moves down. Changing a filter keeps focus on that filter.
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

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 36) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    Text("全部\(channel.title)").font(.title2.weight(.semibold))
                    if phase == .loaded { Text("共 \(total) 部").font(.callout).foregroundStyle(.tertiary).monospacedDigit() }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                if let conditions { filterBar(conditions) }
                content
            }
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.34)
        // The first poster; the filters are one press up.
        .defaultFocus($focused, cards.first?.seasonID, priority: .userInitiated)
        .screenID("pgcIndex")
        .pgcSeasonDestination($opened)
        .task(id: Query(filters: chosen, order: order)) { await reload() }
    }

    private struct Query: Hashable {
        let filters: [String: String]
        let order: String?
    }

    // MARK: Filters

    /// SPEC order first (类型, 地区, 状态, 年份, 季度, 风格, 付费), then whatever else the channel offers.
    private static let fieldOrder = ["season_version", "area", "is_finish", "year", "release_date", "season_month", "style_id",
                                     "season_status", "spoken_language_type", "copyright", "producer_id"]

    private func filterBar(_ conditions: PGCIndexFilters) -> some View {
        let filters = conditions.filters.filter { !$0.options.isEmpty }.sorted {
            (Self.fieldOrder.firstIndex(of: $0.field) ?? 99) < (Self.fieldOrder.firstIndex(of: $1.field) ?? 99)
        }
        return HStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    ForEach(filters) { filter in
                        FilterMenuButton(title: filter.name, selection: binding(filter),
                                         choices: filter.options.map { Choice($0.value, $0.name) }, systemImage: icon(filter.field))
                            .accessibilityIdentifier("index.filter.\(filter.field)")
                    }
                }
                .padding(.leading, Theme.Metrics.safeH)
                .padding(.trailing, 40)
                .padding(.vertical, 24)
            }
            // Clipped at its own edge, so filters scroll out of sight before the sort menu instead
            // of under it; the vertical padding inside leaves room for the focus lift.
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.95),
                                       .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
            if !conditions.orders.isEmpty {
                FilterMenuButton(title: "排序", selection: orderBinding(conditions),
                                 choices: conditions.orders.map { Choice($0.field, $0.name) }, systemImage: "arrow.up.arrow.down")
                    .accessibilityIdentifier("index.sort")
                    .padding(.trailing, Theme.Metrics.safeH)
            }
        }
        .padding(.vertical, -24)
        .focusSection()
    }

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
        case "spoken_language_type": "waveform"
        case "copyright": "c.circle"
        default: "line.3.horizontal.decrease"
        }
    }

    // MARK: Results

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            GridSkeleton(columns: 6, rows: 2, aspect: 1.5).padding(.horizontal, Theme.Metrics.safeH)
        case let .failed(message):
            ErrorStateView(message: message) { Task { await reload() } }
        case .loaded where cards.isEmpty:
            VStack(spacing: 10) {
                EmptyStateView(title: "没有符合条件的内容", message: "换几个筛选条件试试。", systemImage: "line.3.horizontal.decrease.circle")
                if !chosen.isEmpty {
                    Button("清除筛选") {
                        focusFirstResult = true
                        chosen = [:]
                    }
                    .accessibilityIdentifier("index.clear")
                }
            }
            .frame(maxWidth: .infinity)
            .focusSection()
        case .loaded:
            LockupGrid(items: cards, columns: 6, onNearEnd: { Task { await loadMore() } }) { card in
                PosterLockup(model: PosterModel.pgc(card, subtitle: (card.statText ?? card.progressText).map(PGCText.spaced))) {
                    if let navigator { navigator.push(.season(.season(card.seasonID))) } else { opened = .season(card.seasonID) }
                }
                .focused($focused, equals: card.seasonID)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            if isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
        }
    }

    private func reload() async {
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
            phase = .loaded
            if focusFirstResult {
                focusFirstResult = false
                focused = cards.first?.seasonID
            }
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(actionErrorText(error))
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
