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

/// System search keyboard on top. With no query: search history and trending words. With a
/// query: 视频 or UP主 results.
struct SearchTab: View {
    enum Kind: String, CaseIterable { case video = "视频", user = "UP主" }

    @Environment(\.services) private var services
    @State private var query = ""
    @State private var kind: Kind = .video
    @State private var model: FeedModel?
    @State private var hotWords: [String] = []
    @State private var history = SearchHistory.load()

    var body: some View {
        TrackedStack(key: "search") {
            Group {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    suggestions
                } else if kind == .user {
                    UserResultsView(keyword: query.trimmingCharacters(in: .whitespacesAndNewlines), header: AnyView(kindPicker))
                        .id(query)
                } else if let model {
                    VideoGrid(model: model, header: AnyView(kindPicker))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .biliDestinations()
            .searchable(text: $query, prompt: "搜索视频或 UP 主")
        }
        .task { if hotWords.isEmpty { hotWords = (try? await services.browse.hotWords()) ?? [] } }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { model = nil; return }
            // Debounce typing on the on-screen keyboard.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            history = SearchHistory.add(q)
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

    private var kindPicker: some View {
        HStack(spacing: 16) {
            ForEach(Kind.allCases, id: \.self) { k in
                Button { kind = k } label: {
                    Text(k.rawValue).foregroundStyle(k == kind ? Color.pink : Color.primary)
                }
            }
            Spacer()
        }
        .font(.callout)
    }

    private var suggestions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if !history.isEmpty {
                    HStack {
                        Text("搜索历史").font(.headline)
                        Spacer()
                        Button("清除") { history = SearchHistory.clear() }.font(.caption)
                    }
                    chipRows(history)
                }
                if !hotWords.isEmpty {
                    Text("热搜").font(.headline)
                    chipRows(hotWords)
                }
                if history.isEmpty && hotWords.isEmpty {
                    Text("输入关键词搜索视频或 UP 主").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollClipDisabled()
    }

    /// Words as buttons, a few per row (tvOS has no flow layout).
    private func chipRows(_ words: [String]) -> some View {
        let rows = stride(from: 0, to: words.count, by: 4).map { Array(words[$0..<min($0 + 4, words.count)]) }
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 20) {
                    ForEach(rows[r], id: \.self) { w in
                        Button { query = w } label: { Text(w).lineLimit(1) }
                    }
                }
            }
        }
        .font(.callout)
    }
}

/// Recent search words, newest first, kept on this Apple TV only.
enum SearchHistory {
    private static let key = "search.history"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ q: String) -> [String] {
        let list = Array(([q] + load().filter { $0 != q }).prefix(12))
        UserDefaults.standard.set(list, forKey: key)
        return list
    }
    static func clear() -> [String] { UserDefaults.standard.removeObject(forKey: key); return [] }
}

/// Uploader search results; each opens the uploader page.
struct UserResultsView: View {
    let keyword: String
    let header: AnyView

    @Environment(\.services) private var services
    @State private var users: [UserResult] = []
    @State private var nextPage: Int? = 1
    @State private var loading = false
    @State private var error: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 3)

    var body: some View {
        ScrollView {
            header.padding(.bottom, 32)
            LazyVGrid(columns: columns, spacing: 40) {
                ForEach(users) { u in
                    NavigationLink(value: UploaderRoute(mid: u.mid, name: u.name)) { row(u) }
                        .buttonStyle(BiliCardStyle())
                }
            }
            if loading { ProgressView().padding(40) }
            else if let error { Text(error).foregroundStyle(.secondary).padding(40) }
            else if users.isEmpty { Text("没有找到 UP 主").foregroundStyle(.secondary).padding(40) }
            else if nextPage != nil { Button("加载更多") { Task { await load() } }.padding(40) }
        }
        .scrollClipDisabled()
        .task { if users.isEmpty { await load() } }
    }

    private func row(_ u: UserResult) -> some View {
        HStack(spacing: 24) {
            AsyncImage(url: u.face.flatMap { URL(string: "\($0.absoluteString)@160w_160h_1c.webp") }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.gray.opacity(0.3) }
            .frame(width: 110, height: 110)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: 8) {
                Text(u.name).font(.callout.bold()).lineLimit(1)
                Text("\(BiliFormat.count(u.fans)) 粉丝 · \(u.videos) 个视频").font(.caption).foregroundStyle(.secondary)
                if !u.sign.isEmpty { Text(u.sign).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        guard let page = nextPage, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await services.browse.searchUsers(keyword, page: page)
            let seen = Set(users.map(\.mid))
            users += r.users.filter { !seen.contains($0.mid) }
            nextPage = r.page < r.numPages ? page + 1 : nil
        } catch { self.error = "搜索失败：\(actionErrorText(error))" }
    }
}
