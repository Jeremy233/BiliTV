import SwiftUI
import BiliKit

/// 热门 (SPEC 6.3): 综合热门, 每周必看, 入站必刷, 排行榜 and 全站音乐榜 under one picker. Each segment
/// keeps what it loaded and where focus was: coming back down from the picker lands where the user
/// left that segment.
///
/// Launch arguments: `-popularSegment <hot|weekly|mustWatch|ranking|music>`, `-rankingTab <route>`
/// (a `RankingTab` route such as `movie`), `-weeklyIssue <number>`.
struct PopularScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store: PopularStore?
    @State private var segment = Self.launchSegment
    /// The segment on screen. It follows `segment` with the animation, so new content can come in
    /// from the side the picker moved to.
    @State private var shown = Self.launchSegment
    @State private var direction: CGFloat = 1
    @State private var lastFocus: [PopularSegment: String] = [:]
    @State private var scrolled = false
    @FocusState private var focus: String?

    private static let launchSegment = LaunchOptions.value("-popularSegment").flatMap(PopularSegment.init) ?? .hot

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 44) {
                GlassSegmented(selection: $segment, choices: PopularSegment.allCases.map { Choice($0, $0.title) })
                    .fixedSize()
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .focusSection()
                ZStack(alignment: .topLeading) {
                    if let store {
                        content(shown, store)
                            .id(shown)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .offset(x: 46 * direction).combined(with: .opacity), removal: .opacity))
                    } else {
                        GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
                // Down from the picker: where the user left this segment, else its start.
                .defaultFocus($focus, lastFocus[shown] ?? store.flatMap { entryFocus(shown, $0) }, priority: .userInitiated)
            }
            .padding(.vertical, Theme.Metrics.safeV)
            .discoverTracksScroll($scrolled)
        }
        // Into the screen (launch, the sidebar): the content, not the picker.
        .defaultFocus($focus, lastFocus[shown] ?? store.flatMap { firstItem(shown, $0) }, priority: .userInitiated)
        .discoverTopEdgeShade(scrolled)
        .ambientBackground(intensity: 0.4)
        .screenID("popular")
        .onChange(of: segment) { old, new in
            let order = PopularSegment.allCases
            direction = (order.firstIndex(of: new) ?? 0) >= (order.firstIndex(of: old) ?? 0) ? 1 : -1
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.6)) { shown = new }
        }
        .onChange(of: focus) { _, id in
            if let id { lastFocus[shown] = id }
        }
        .task { if store == nil { store = PopularStore(services) } }
    }

    // MARK: - Segments

    @ViewBuilder private func content(_ segment: PopularSegment, _ store: PopularStore) -> some View {
        switch segment {
        case .hot: hot(store.hot)
        case .weekly: WeeklySection(model: store.weekly, focus: $focus, play: play)
        case .mustWatch: mustWatch(store.mustWatch)
        case .ranking: RankingSection(model: store.ranking, focus: $focus, play: play)
        case .music: music(store.music)
        }
    }

    private func hot(_ list: DiscoverPagedList<PopularVideo, Int>) -> some View {
        DiscoverListState(list: list, emptyTitle: "暂时没有热门视频") {
            DiscoverVideoGrid(items: list.items, card: \.card, focus: $focus, onNearEnd: { Task { await list.loadMore() } },
                      model: { video in
                          var model = LockupModel(video.card)
                          model.badge = video.reason
                          return model
                      }, play: play)
        }
        .discoverSettledTask { await list.loadIfNeeded() }
    }

    private func mustWatch(_ model: PopularMustWatchModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            if !model.summary.isEmpty {
                Text(model.summary)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
            DiscoverListState(list: model.videos, emptyTitle: "入站必刷暂时是空的") {
                DiscoverVideoGrid(items: model.videos.items, card: \.card, focus: $focus,
                          model: { LockupModel($0.card, meta: $0.reason) }, play: play)
            }
        }
        .discoverSettledTask { await model.videos.loadIfNeeded() }
    }

    private func music(_ model: PopularMusicChartModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            if let issue = model.issue {
                SectionHeader(title: "全站音乐榜", note: "第 \(issue.number) 期 · \(issue.published.formatted(.dateTime.month().day().locale(Self.chinese)).discoverSpacedNumbers) 发布")
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
            DiscoverListState(list: model.songs, emptyTitle: "这一期音乐榜还没有内容") {
                PopularRankedVideoGrid(items: model.songs.items, focus: $focus) { play($0.card, after: model.songs.items.map(\.card)) }
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
        .discoverSettledTask { await model.songs.loadIfNeeded() }
    }

    static let chinese = Locale(identifier: "zh_CN")

    // MARK: - Focus and playback

    /// The first lockup of a segment.
    private func firstItem(_ segment: PopularSegment, _ store: PopularStore) -> String? {
        switch segment {
        case .hot: store.hot.items.first?.id
        case .weekly: store.weekly.videos?.items.first?.id
        case .mustWatch: store.mustWatch.videos.items.first?.id
        case .ranking: store.ranking.entries.items.first?.id
        case .music: store.music.songs.items.first?.id
        }
    }

    /// Where focus lands the first time a segment is entered from the picker: its first lockup, or
    /// for 排行榜 the chosen tab of the row below the picker.
    private func entryFocus(_ segment: PopularSegment, _ store: PopularStore) -> String? {
        segment == .ranking ? RankingSection.tabFocusID(store.ranking.tab) : firstItem(segment, store)
    }

    /// Plays `card`; the videos after it in its list follow.
    private func play(_ card: VideoCard, after list: [VideoCard]) {
        let next = list.firstIndex(of: card).map { Array(list[(list.index(after: $0))...].prefix(20)) } ?? []
        player.play(.video(card, queue: next))
    }
}

// MARK: - 每周必看

/// The issue title with the issue menu beside it, then the issue's videos with the editors' notes.
private struct WeeklySection: View {
    let model: PopularWeeklyModel
    var focus: FocusState<String?>.Binding
    let play: (VideoCard, [VideoCard]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            if let issue = model.selected {
                // As wide as the screen, so Up from any column of the grid reaches the menu.
                header(issue)
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusSection()
            }
            if let videos = model.videos {
                DiscoverListState(list: videos, emptyTitle: "这一期还没有视频") {
                    DiscoverVideoGrid(items: videos.items, card: \.card, focus: focus,
                              model: { LockupModel($0.card, meta: $0.reason) }, play: play)
                }
                .id(model.selected?.number)
                .transition(.opacity)
            } else {
                DiscoverListState(list: model.issues, emptyTitle: "每周必看暂时是空的") { EmptyView() }
            }
        }
        .discoverSettledTask { await model.load() }
    }

    private func header(_ issue: WeeklyIssue) -> some View {
        HStack(alignment: .center, spacing: 36) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text("第 \(issue.number) 期").font(.title2.weight(.semibold))
                    if let dates = issue.dates { Text("· \(dates)").font(.title3).monospacedDigit().foregroundStyle(.secondary) }
                }
                if !issue.title.isEmpty {
                    Text(issue.title).font(.callout).foregroundStyle(.secondary)
                }
            }
            IssueMenu(issues: model.issues.items, selected: issue) { picked in
                withAnimation(.easeInOut(duration: 0.35)) { model.selected = picked }
                Task { await model.load() }
            }
        }
    }
}

/// The menu of past issues: the latest eight, then one submenu per year.
private struct IssueMenu: View {
    let issues: [WeeklyIssue]
    let selected: WeeklyIssue
    let pick: (WeeklyIssue) -> Void

    var body: some View {
        Menu {
            Section("最近") { ForEach(issues.prefix(8)) { item($0) } }
            Section("往期") {
                ForEach(years, id: \.self) { year in
                    Menu("\(year) 年") { ForEach(issues.dropFirst(8).filter { $0.year == year }) { item($0) } }
                }
            }
        } label: {
            Label("往期", systemImage: "calendar")
        }
        .accessibilityIdentifier("popular.issues")
    }

    private var years: [Int] {
        var seen = Set<Int>()
        return issues.dropFirst(8).compactMap(\.year).filter { seen.insert($0).inserted }
    }

    private func item(_ issue: WeeklyIssue) -> some View {
        Button { pick(issue) } label: {
            let text = ["第 \(issue.number) 期", issue.dates].compactMap { $0 }.joined(separator: " · ")
            if issue == selected { Label(text, systemImage: "checkmark") } else { Text(text) }
        }
    }
}

fileprivate extension WeeklyIssue {
    /// "11.20 – 11.26", from a period such as "2026第401期 11.20 - 11.26".
    var dates: String? {
        guard let range = period.range(of: "期") else { return nil }
        let text = period[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text.replacingOccurrences(of: " - ", with: " – ")
    }

    /// The year the issue's period starts in.
    var year: Int? { Int(period.prefix(4)) }
}

// MARK: - 排行榜

/// The row of ranking tabs, then the chosen tab's ranking.
private struct RankingSection: View {
    let model: PopularRankingModel
    var focus: FocusState<String?>.Binding
    let play: (VideoCard, [VideoCard]) -> Void

    @Environment(Navigator.self) private var navigator: Navigator?

    static func tabFocusID(_ tab: RankingTab) -> String { "rankingTab.\(tab.route)" }

    /// The anime and film tabs rank seasons, shown as posters.
    private var skeleton: DiscoverLoadingGrid.Shape {
        if case .seasons = model.tab.kind { return .posters }
        return .videos
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            RankingTabRow(selected: model.tab, focus: focus) { tab in
                withAnimation(.easeInOut(duration: 0.35)) { model.tab = tab }
            }
            DiscoverListState(list: model.entries, emptyTitle: "这个榜单暂时是空的", skeleton: skeleton) {
                ranking(model.entries.items).padding(.horizontal, Theme.Metrics.safeH)
            }
            .id(model.tab.route)
            .transition(.opacity)
        }
        .discoverSettledTask(id: model.tab.route) { await model.entries.loadIfNeeded() }
    }

    @ViewBuilder private func ranking(_ entries: [PopularRankEntry]) -> some View {
        let videos = entries.compactMap { if case let .video(v) = $0 { v } else { nil } }
        let seasons = entries.compactMap { if case let .season(s) = $0 { s } else { nil } }
        if !seasons.isEmpty {
            LockupGrid(items: seasons, columns: 6) { season in
                let id = "season.\(season.seasonID)"
                PopularRankedPosterLockup(season: season, width: Theme.Metrics.columnWidth(6), isLifted: focus.wrappedValue == id) {
                    navigator?.push(.season(.season(season.seasonID)))
                }
                .focused(focus, equals: id)
            }
        } else {
            PopularRankedVideoGrid(items: videos, focus: focus) { play($0.card, videos.map(\.card)) }
        }
    }
}

/// 全部, the six season rankings and the fourteen zones, in the site's order. Select picks one.
private struct RankingTabRow: View {
    let selected: RankingTab
    var focus: FocusState<String?>.Binding
    let pick: (RankingTab) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(RankingTab.all) { tab in
                    let isSelected = tab == selected
                    Button { pick(tab) } label: {
                        Text(tab.name)
                            .font(.callout.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(isSelected ? Color.white : nil)
                    .focused(focus, equals: RankingSection.tabFocusID(tab))
                    .accessibilityIdentifier(RankingSection.tabFocusID(tab))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
        .padding(.vertical, -20)
        .focusSection()
        // Coming into the row lands on the chosen tab, not on whichever is nearest.
        .defaultFocus(focus, RankingSection.tabFocusID(selected), priority: .userInitiated)
    }
}
