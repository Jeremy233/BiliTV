import SwiftUI
import Observation
import BiliKit

/// 搜索 (SPEC 6.5), on the system search experience: tvOS draws the search field and the keyboard,
/// and brings dictation and the phone keyboard. Before anything is typed the screen shows 热搜 and
/// 搜索历史 in the dark; while typing, the system's suggestions; then the results by kind, lit by
/// the cover in focus.
///
/// Launch arguments: `-searchQuery <text>` searches at once, and `-searchSegment <segment>` (a
/// `SearchSegment` raw value: all, video, bangumi, film, live, user) picks the kind shown.
struct SearchScreen: View {
    @Environment(\.services) private var services
    @Environment(AmbientLight.self) private var ambient
    @State private var query = Self.launchQuery ?? ""
    @State private var segment = Self.launchSegment ?? .all
    @State private var session: SearchSession?
    @State private var history = SearchHistory()
    @State private var trending = SearchTrending()
    @State private var suggestions: [String] = []
    /// The word was picked from a list, not typed: search without waiting for typing to settle.
    @State private var searchAtOnce = Self.launchQuery != nil

    private static let launchQuery = LaunchOptions.value("-searchQuery")
    private static let launchSegment = LaunchOptions.value("-searchSegment").flatMap(SearchSegment.init(rawValue:))

    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScreenScroll {
            ZStack(alignment: .topLeading) {
                if keyword.isEmpty {
                    if let list = trending.list { SearchHome(trending: list, history: history, onPick: pick).transition(.opacity) }
                } else if let session {
                    SearchResultsView(session: session, segment: $segment, onOpen: { history.record(session.keyword) }, onPick: pick)
                        // The previous word's results stay, dimmed, until the new ones arrive.
                        .opacity(session.keyword == keyword ? 1 : 0.4)
                        .animation(Theme.Motion.fade, value: session.keyword == keyword)
                        .transition(.opacity)
                } else {
                    resultsSkeleton.transition(.opacity)
                }
            }
            .animation(Theme.Motion.fade, value: keyword.isEmpty)
            .animation(Theme.Motion.fade, value: session == nil)
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .searchable(text: $query, prompt: "搜索视频、番剧、UP 主")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { Text($0).searchCompletion($0) }
        }
        .onSubmit(of: .search) { history.record(keyword) }
        .ambientBackground(intensity: 0.36)
        // The system lays out the search field, the keyboard and the results area.
        .screenID("search", fullBleed: false)
        .task { await trending.load(services.search) }
        .task(id: keyword) { await search() }
        .task(id: keyword) { await suggest() }
        // The keyboard, 热搜 and the history have no artwork: the room stays dark (SPEC 3.4).
        .onAppear { if keyword.isEmpty { ambient.clear() } }
        .onChange(of: keyword.isEmpty) { _, isEmpty in if isEmpty { ambient.clear() } }
    }

    /// The results' shape while the first page of a word loads.
    private var resultsSkeleton: some View {
        VStack(alignment: .leading, spacing: 44) {
            SearchControlBar {
                Capsule().fill(Theme.Palette.placeholder).frame(width: SearchControlBarMetrics.segmentedWidth, height: 70)
            } trailing: {
                EmptyView()
            }
            GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
        }
        .accessibilityHidden(true)
    }

    /// Searches once typing has paused, and swaps the results in when the first page has arrived.
    private func search() async {
        guard !keyword.isEmpty else { session = nil; return }
        guard session?.keyword != keyword else { return }
        if searchAtOnce {
            searchAtOnce = false
        } else {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
        }
        let next = SearchSession(keyword: keyword, service: services.search)
        await next.loadIfNeeded(segment)
        guard !Task.isCancelled else { return }
        session = next
    }

    private func suggest() async {
        guard !keyword.isEmpty else { suggestions = []; return }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let term = keyword
        // The system already offers the typed word itself as the first suggestion.
        suggestions = ((try? await services.search.suggestions(for: term)) ?? []).filter { $0 != term }
    }

    /// A word from 热搜 or the history; empty clears the field.
    private func pick(_ word: String) {
        searchAtOnce = !word.isEmpty && word != keyword
        query = word
        history.record(word)
    }
}

/// 热搜, loaded once. Made with the screen and handed the service by its first load, so the list
/// never hangs on a state value assigned at the start of `.task`, which can be lost.
@MainActor @Observable
private final class SearchTrending {
    private(set) var list: SearchPagedList<SearchTrendingWord, Int>?

    func load(_ service: any SearchService) async {
        if list == nil { list = SearchPagedList { _ in (try await service.trending(), nil) } }
        await list?.loadIfNeeded()
    }
}
