import SwiftUI
import BiliKit

/// A tab with its own navigation stack showing one paged feed.
struct FeedTab: View {
    let title: String
    /// Tab id for back-button handling (matches RootView.Tab raw values).
    var navKey = ""
    var showsRefresh = false
    var refreshTitle = "刷新"
    var showsFollowBadge = true
    /// Built once from the services when the tab first appears.
    let makeLoader: (AppServices) -> FeedModel.Loader

    @Environment(\.services) private var services
    @State private var model: FeedModel?

    var body: some View {
        TrackedStack(key: navKey) {
            Group {
                if let model {
                    VideoGrid(model: model, title: title, showsRefresh: showsRefresh, refreshTitle: refreshTitle,
                              showsFollowBadge: showsFollowBadge)
                } else {
                    ProgressView()
                }
            }
            .biliDestinations()
        }
        .task {
            if model == nil { model = FeedModel(loader: makeLoader(services)) }
            // Retries after a login on the 我的 tab, too.
            await model?.loadIfNeeded()
        }
    }
}

extension FeedTab {
    static var home: FeedTab {
        FeedTab(title: "推荐", navKey: "home", showsRefresh: true, refreshTitle: "换一批") { s in
            { token in
                let i = token?.index ?? 1
                return (try await s.browse.recommended(index: i), .index(i + 1))
            }
        }
    }

    static var following: FeedTab {
        FeedTab(title: "关注的 UP 主", navKey: "following", showsRefresh: true, showsFollowBadge: false) { s in
            { token in
                let p = try await s.browse.followed(offset: token?.offset)
                return (p.cards, p.nextOffset.map(PageToken.offset))
            }
        }
    }

    static var history: FeedTab {
        FeedTab(title: "观看历史", navKey: "history", showsRefresh: true) { s in
            { token in
                let p = try await s.browse.history(after: token?.historyCursor)
                return (p.cards, p.next.map(PageToken.history))
            }
        }
    }
}

/// System search keyboard on top, results grid below. A new model per query.
struct SearchTab: View {
    @Environment(\.services) private var services
    @State private var query = ""
    @State private var model: FeedModel?

    var body: some View {
        TrackedStack(key: "search") {
            Group {
                if let model {
                    VideoGrid(model: model)
                } else {
                    Text("输入关键词搜索视频").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .biliDestinations()
            .searchable(text: $query, prompt: "搜索视频")
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { model = nil; return }
            // Debounce typing on the on-screen keyboard.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let browse = services.browse
            let m = FeedModel { token in
                let page = token?.page ?? 1
                let r = try await browse.search(q, page: page)
                return (r.cards, r.page < r.numPages ? .page(page + 1) : nil)
            }
            model = m
            await m.reload()
        }
    }
}
