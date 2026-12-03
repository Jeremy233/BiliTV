import SwiftUI
import BiliKit

/// 搜索. First version: the system search field, trending words, and video results. The
/// search agent replaces it with typed results, suggestions and filters.
struct SearchScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @State private var query = ""
    @State private var results: FeedModel?
    @State private var hotWords: [String] = []

    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 36) {
                if keyword.isEmpty {
                    trending
                } else if let results, !results.cards.isEmpty {
                    LockupGrid(items: results.cards) { card in
                        VideoLockup(model: LockupModel(card)) { player.play(.video(card)) }
                            .videoContextMenu(card)
                            .onAppear { Task { await results.loadMore(after: card) } }
                    }
                } else if case .failed(let message) = results?.phase {
                    ErrorStateView(message: message) { Task { await results?.reload() } }
                } else if case .loaded = results?.phase {
                    EmptyStateView(title: "没有找到相关视频", systemImage: "magnifyingglass")
                } else {
                    GridSkeleton()
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, 40)
        }
        .searchable(text: $query, prompt: "搜索视频")
        .ambientBackground(intensity: 0.3)
        // The system places the search field and the results area.
        .screenID("search", fullBleed: false)
        .task { if hotWords.isEmpty { hotWords = (try? await services.browse.hotWords()) ?? [] } }
        .task(id: keyword) {
            guard !keyword.isEmpty else { results = nil; return }
            // Wait for typing on the on-screen keyboard to settle.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let browse = services.browse, text = keyword
            let model = FeedModel { token in
                let page = token?.page ?? 1
                let result = try await browse.search(text, page: page)
                return (result.cards, result.page < result.numPages ? .page(page + 1) : nil)
            }
            results = model
            await model.reload()
        }
    }

    @ViewBuilder private var trending: some View {
        if hotWords.isEmpty {
            EmptyStateView(title: "输入关键词开始搜索", systemImage: "magnifyingglass")
        } else {
            SectionHeader(title: "热搜")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Metrics.gutter), count: 4),
                      alignment: .leading, spacing: 28) {
                ForEach(hotWords, id: \.self) { word in
                    Button { query = word } label: { Text(word).lineLimit(1).frame(maxWidth: .infinity) }
                }
            }
        }
    }
}
