import SwiftUI
import BiliKit

/// 热门 (SPEC 6.3) on the page skeleton (SPEC 3.6): the control bar holds the five segments on the
/// left and the segment's own menu on the right (期数 for 每周必看 and 音乐榜, 分类 for 排行榜);
/// below it, the segment's grid. Changing segment, issue or ranking cross-fades what is below the
/// bar. Focus starts on the first video; each list keeps where focus was, so Down from the bar comes
/// back to it.
///
/// Launch arguments: `-popularSegment <hot|weekly|mustWatch|ranking|music>`, `-rankingTab <route>`
/// (a `RankingTab` route such as `movie`), `-weeklyIssue <number>`.
struct PopularScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var store: PopularStore?
    @State private var segment = Self.launchSegment
    /// Moves focus; never read in a view (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: String?
    @State private var tracker = FocusTracker<String>()
    @State private var memory = DiscoverFocusMemory()

    private static let launchSegment = LaunchOptions.value("-popularSegment").flatMap(PopularSegment.init) ?? .hot
    static let segmentsFocus = "popular.segments"
    /// The menu at the right of the bar.
    static let controlsFocus = "popular.controls"

    private static func isOnTheBar(_ id: String) -> Bool { id == segmentsFocus || id == controlsFocus }

    var body: some View {
        ScrollViewReader { proxy in
            page.modifier(DiscoverBackToTop(memory: memory) {
                discoverScrollToTop(proxy) { focus = store.flatMap(firstItem) }
            })
        }
        .onAppear { tracker.onMove = { old, new in moved(from: old, to: new) } }
    }

    private var page: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: DiscoverLayout.belowControlBar) {
                ControlBar {
                    // Focus on the picker is a question the page asks (is focus waiting on the bar?).
                    DiscoverFocusProbe {
                        GlassSegmented(selection: $segment, choices: PopularSegment.allCases.map { Choice($0, $0.title) })
                            .fixedSize()
                    }
                    .tracksFocus(Self.segmentsFocus, in: tracker)
                } trailing: {
                    DiscoverCrossFade(key: segment) {
                        if let store { controls(store) }
                    }
                }
                .id(DiscoverLayout.topID)
                DiscoverCrossFade(key: segment) {
                    if let store {
                        content(store)
                    } else {
                        GridSkeleton(rows: 1).padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
                // Down from the bar: where the user left this list, else its first item.
                .modifier(DiscoverDefaultFocus(memory: memory, focus: $focus, entry: { entryFocus }))
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        // Into the page (launch, the sidebar): the content, not the bar.
        .modifier(DiscoverDefaultFocus(memory: memory, focus: $focus, entry: { entryFocus }))
        .ambientBackground(intensity: 0.4)
        .screenID("popular")
        .onChange(of: segment) { memory.isWaiting = false }
        .onChange(of: store.flatMap(firstItem)) { _, first in
            // Focus came in before the list did and waited on the bar: it goes to the first item.
            if let first, memory.isWaiting, tracker.current.map(Self.isOnTheBar) == true { focus = first }
        }
        .task { if store == nil { store = PopularStore(services) } }
    }

    private var entryFocus: String? {
        guard let store else { return nil }
        return memory.last[listKey(store)] ?? firstItem(store)
    }

    /// Where focus went: a lockup, a control of the bar, or `nil` (out of the page).
    private func moved(from old: String?, to new: String?) {
        guard let new, !Self.isOnTheBar(new) else {
            // Out of the content: Down works out again where to go back in.
            if let old, !Self.isOnTheBar(old) { memory.leftTheContent() }
            memory.setBelowTheTop(false)
            // Into the page on the bar's menu, where the system may put focus when the sidebar
            // closes by itself: on to the first item, as when coming in from the sidebar.
            if new == Self.controlsFocus, old == nil, memory.isWaiting, let first = store.flatMap(firstItem) { focus = first }
            return
        }
        memory.isWaiting = false
        guard let store else { return }
        memory.last[listKey(store)] = new
        // A lockup past the first row: the page has scrolled.
        memory.setBelowTheTop(!firstRow(store).contains(new))
    }

    // MARK: - Segments

    @ViewBuilder private func content(_ store: PopularStore) -> some View {
        switch segment {
        case .hot: hot(store.hot)
        case .weekly: weekly(store.weekly)
        case .mustWatch: mustWatch(store.mustWatch)
        case .ranking: ranking(store.ranking)
        case .music: music(store.music)
        }
    }

    /// The right of the control bar: the segment's own menu.
    @ViewBuilder private func controls(_ store: PopularStore) -> some View {
        switch segment {
        case .hot, .mustWatch:
            EmptyView()
        case .weekly:
            if let selected = store.weekly.selected {
                PopularIssueMenu(issues: store.weekly.issues.items, selected: selected, number: \.number,
                                 detail: \.popularDates, year: \.popularYear) { store.weekly.selected = $0 }
                    .focused($focus, equals: Self.controlsFocus)
                    .tracksFocus(Self.controlsFocus, in: tracker)
            }
        case .ranking:
            // 分类, not 分区: the list also has 番剧, 电影 and the other season rankings.
            // A shared menu, which cannot report from inside.
            DiscoverFocusProbe {
                FilterMenuButton(title: "分类", selection: Binding(get: { store.ranking.tab }, set: { store.ranking.tab = $0 }),
                                 choices: PopularRankingModel.choices, systemImage: "square.grid.2x2")
                    .accessibilityIdentifier("popular.ranking")
            }
            .tracksFocus(Self.controlsFocus, in: tracker)
        case .music:
            if let selected = store.music.selected {
                PopularIssueMenu(issues: store.music.issues.items, selected: selected, number: \.number,
                                 detail: \.popularDate, year: \.popularYear) { store.music.selected = $0 }
                    .focused($focus, equals: Self.controlsFocus)
                    .tracksFocus(Self.controlsFocus, in: tracker)
            }
        }
    }

    private func hot(_ list: DiscoverPagedList<PopularVideo, Int>) -> some View {
        DiscoverListState(list: list, emptyTitle: "暂时没有热门视频", emptyMessage: "热门每天都在更新，过一会儿再来看看。") {
            DiscoverVideoGrid(items: list.items, card: \.card, focus: $focus, tracker: tracker, onNearEnd: { Task { await list.loadMore() } },
                              model: { video in
                                  // The reason ("百万播放") is a tag on the cover (SPEC 6.3).
                                  var model = LockupModel(video.card)
                                  model.badge = video.reason
                                  return model
                              }, play: play)
        }
        .discoverSettledTask { await list.loadIfNeeded() }
    }

    /// The issue's title and week, then its videos with the editors' notes.
    private func weekly(_ model: PopularIssuesModel<WeeklyIssue, PopularVideo>) -> some View {
        DiscoverCrossFade(key: model.selected?.number) {
            if let issue = model.selected, let videos = model.items {
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    SectionHeader(title: issue.title.discoverNonEmpty ?? "第 \(issue.number) 期", note: issue.popularDates)
                        .padding(.horizontal, Theme.Metrics.safeH)
                    DiscoverListState(list: videos, emptyTitle: "这一期还没有视频", emptyMessage: "在右上角的期数里换一期看看。") {
                        DiscoverVideoGrid(items: videos.items, card: \.card, focus: $focus, tracker: tracker,
                                          model: { LockupModel($0.card, meta: $0.reason) }, play: play)
                    }
                }
            } else {
                DiscoverListState(list: model.issues, emptyTitle: "每周必看暂时是空的", emptyMessage: "过一会儿再来看看。") { EmptyView() }
            }
        }
        .discoverSettledTask(id: model.selected?.number) { await model.load() }
    }

    /// Each video with what it achieved.
    private func mustWatch(_ list: DiscoverPagedList<PopularVideo, Int>) -> some View {
        DiscoverListState(list: list, emptyTitle: "入站必刷暂时是空的", emptyMessage: "过一会儿再来看看。") {
            DiscoverVideoGrid(items: list.items, card: \.card, focus: $focus, tracker: tracker,
                              model: { LockupModel($0.card, meta: $0.reason) }, play: play)
        }
        .discoverSettledTask { await list.loadIfNeeded() }
    }

    /// What following a season of this ranking is called: 追番 for 番剧 and 国创, 追剧 for the rest.
    private static func followWord(_ tab: RankingTab) -> String {
        if case let .seasons(seasonType) = tab.kind, seasonType == 1 || seasonType == 4 { return "追番" }
        return "追剧"
    }

    private func ranking(_ model: PopularRankingModel) -> some View {
        DiscoverCrossFade(key: model.tab.route) {
            let list = model.entries
            DiscoverListState(list: list, emptyTitle: "这个榜单暂时是空的", emptyMessage: "在右上角的分类里换一个榜单看看。",
                              skeleton: model.ranksSeasons ? .rankedPosters : .rankedVideos) {
                let seasons = list.items.compactMap { if case let .season(s) = $0 { s } else { nil } }
                if !seasons.isEmpty {
                    PopularRankedPosterGrid(seasons: seasons, follows: Self.followWord(model.tab), focus: $focus, tracker: tracker) {
                        navigator?.push(.season(.season($0.seasonID)))
                    }
                } else {
                    let videos = list.items.compactMap { if case let .video(v) = $0 { v } else { nil } }
                    PopularRankedVideoGrid(items: videos, focus: $focus, tracker: tracker) { play($0.card, after: videos.map(\.card)) }
                }
            }
        }
        .discoverSettledTask(id: model.tab.route) { await model.entries.loadIfNeeded() }
    }

    private func music(_ model: PopularIssuesModel<MusicChartIssue, PopularRankedVideo>) -> some View {
        DiscoverCrossFade(key: model.selected?.id) {
            if let songs = model.items {
                DiscoverListState(list: songs, emptyTitle: "这一期音乐榜还没有内容", emptyMessage: "在右上角的期数里换一期看看。", skeleton: .rankedVideos) {
                    PopularRankedVideoGrid(items: songs.items, focus: $focus, tracker: tracker) { play($0.card, after: songs.items.map(\.card)) }
                }
            } else {
                DiscoverListState(list: model.issues, emptyTitle: "音乐榜暂时是空的", emptyMessage: "过一会儿再来看看。", skeleton: .rankedVideos) { EmptyView() }
            }
        }
        .discoverSettledTask(id: model.selected?.id) { await model.load() }
    }

    // MARK: - Focus and playback

    /// Names the list on screen, so each keeps its own place.
    private func listKey(_ store: PopularStore) -> String {
        switch segment {
        case .hot: "hot"
        case .weekly: "weekly.\(store.weekly.selected?.number ?? 0)"
        case .mustWatch: "mustWatch"
        case .ranking: "ranking.\(store.ranking.tab.route)"
        case .music: "music.\(store.music.selected?.id ?? 0)"
        }
    }

    /// The lockups of the first row of the list on screen.
    private func firstRow(_ store: PopularStore) -> [String] {
        switch segment {
        case .hot: store.hot.items.prefix(4).map(\.id)
        case .weekly: (store.weekly.items?.items ?? []).prefix(4).map(\.id)
        case .mustWatch: store.mustWatch.items.prefix(4).map(\.id)
        case .ranking: store.ranking.entries.items.prefix(store.ranking.ranksSeasons ? PopularRankLayout.posters.columns
                                                                                    : PopularRankLayout.videos.columns).map(\.id)
        case .music: (store.music.items?.items ?? []).prefix(PopularRankLayout.videos.columns).map(\.id)
        }
    }

    /// The first lockup of the list on screen.
    private func firstItem(_ store: PopularStore) -> String? {
        switch segment {
        case .hot: store.hot.items.first?.id
        case .weekly: store.weekly.items?.items.first?.id
        case .mustWatch: store.mustWatch.items.first?.id
        case .ranking: store.ranking.entries.items.first?.id
        case .music: store.music.items?.items.first?.id
        }
    }

    /// Plays `card`; the videos after it in its list follow.
    private func play(_ card: VideoCard, after list: [VideoCard]) {
        let next = list.firstIndex(of: card).map { Array(list[(list.index(after: $0))...].prefix(20)) } ?? []
        player.play(.video(card, queue: next))
    }
}

/// The issues of a list published weekly, as a menu in the control bar: "期数：第 401 期", the
/// latest eight first, then one submenu per year. A `FilterMenuButton` lists its choices flat, and
/// 每周必看 has four hundred issues.
struct PopularIssueMenu<Issue: Identifiable & Hashable>: View {
    let issues: [Issue]
    let selected: Issue
    let number: (Issue) -> Int
    /// Shown after the number in the menu: the week, or the day the issue came out.
    let detail: (Issue) -> String?
    let year: (Issue) -> Int?
    let pick: (Issue) -> Void

    var body: some View {
        Menu {
            Section("最近") { ForEach(issues.prefix(8)) { item($0) } }
            if issues.count > 8 {
                Section("往期") {
                    ForEach(years, id: \.self) { year in
                        Menu("\(String(year)) 年") { ForEach(issues.dropFirst(8).filter { self.year($0) == year }) { item($0) } }
                    }
                }
            }
        } label: {
            // Reports to the page's tracker, from inside the menu where its focus is known.
            Label("期数：第 \(number(selected)) 期", systemImage: "calendar").reportsFocus()
        }
        .accessibilityIdentifier("popular.issues")
    }

    private var years: [Int] {
        var seen = Set<Int>()
        return issues.dropFirst(8).compactMap(year).filter { seen.insert($0).inserted }
    }

    private func item(_ issue: Issue) -> some View {
        Button { pick(issue) } label: {
            let text = ["第 \(number(issue)) 期", detail(issue)].compactMap { $0 }.joined(separator: " · ")
            if issue == selected { Label(text, systemImage: "checkmark") } else { Text(text) }
        }
    }
}
