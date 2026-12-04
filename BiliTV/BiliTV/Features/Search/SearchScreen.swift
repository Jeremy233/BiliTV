import SwiftUI
import BiliKit

/// 搜索, on the system search experience: tvOS draws the search field and the keyboard, and brings
/// dictation and the phone keyboard. Before anything is typed the screen shows 热搜 and 搜索历史;
/// while typing, the system's suggestion list; then the results by kind.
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
    @State private var trending: SearchPagedList<SearchTrendingWord, Int>?
    @State private var suggestions: [String] = []
    /// The word was picked from a list, not typed: search without waiting for typing to settle.
    @State private var searchAtOnce = Self.launchQuery != nil

    private static let launchQuery = LaunchOptions.value("-searchQuery")
    private static let launchSegment = LaunchOptions.value("-searchSegment").flatMap(SearchSegment.init(rawValue:))

    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScreenScroll {
            Group {
                if keyword.isEmpty {
                    if let trending { SearchHome(trending: trending, history: history, onPick: pick) }
                } else if let session {
                    SearchResultsView(session: session, segment: $segment, alternatives: trending?.items ?? [],
                                      onOpen: { history.record(session.keyword) }, onPick: pick)
                        // The previous word's results stay, dimmed, until the new ones arrive.
                        .opacity(session.keyword == keyword ? 1 : 0.4)
                        .animation(Theme.Motion.quick, value: session.keyword == keyword)
                } else {
                    resultsSkeleton
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .searchable(text: $query, prompt: "搜索视频、番剧、UP 主")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { Text($0).searchCompletion($0) }
        }
        .onSubmit(of: .search) { history.record(keyword) }
        .ambientBackground(intensity: 0.34)
        // The system lays out the search field, the keyboard and the results area.
        .screenID("search", fullBleed: false)
        .task {
            if trending == nil {
                trending = SearchPagedList { [service = services.search] _ in (try await service.trending(), nil) }
            }
            await trending?.loadIfNeeded()
        }
        .task(id: keyword) { await search() }
        .task(id: keyword) { await suggest() }
        .onAppear { if keyword.isEmpty { ambient.clear() } }
        .onChange(of: keyword.isEmpty) { _, isEmpty in if isEmpty { ambient.clear() } }
    }

    private var resultsSkeleton: some View {
        VStack(alignment: .leading, spacing: 44) {
            Capsule().fill(Theme.Palette.placeholder).frame(width: 960, height: 66)
            GridSkeleton()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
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

    /// A word from 热搜, the history or the no-results suggestions; empty clears the field.
    private func pick(_ word: String) {
        searchAtOnce = !word.isEmpty && word != keyword
        query = word
        history.record(word)
    }
}
