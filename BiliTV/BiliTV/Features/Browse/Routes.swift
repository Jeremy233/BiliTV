import SwiftUI
import BiliKit

/// Navigation targets shared by every tab's NavigationStack.
struct UploaderRoute: Hashable, Identifiable {
    var id: Int { mid }
    let mid: Int
    let name: String
}

enum LibraryRoute: Hashable {
    case watchLater
    case folder(FavFolder)
}

extension View {
    /// Registers video detail, uploader and library destinations.
    func biliDestinations() -> some View {
        navigationDestination(for: VideoCard.self) { VideoDetailView(card: $0) }
            .navigationDestination(for: UploaderRoute.self) { UploaderView(route: $0) }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .watchLater: LibraryGrid.watchLater
                case .folder(let f): LibraryGrid.folder(f)
                }
            }
    }
}

/// A pushed (not tab-level) paged grid: builds its model from the services on first appear.
struct PagedGrid: View {
    let title: String
    var showsRefresh = false
    var refreshTitle = "刷新"
    let makeLoader: (AppServices) -> FeedModel.Loader

    @Environment(\.services) private var services
    @State private var model: FeedModel?

    var body: some View {
        Group {
            if let model {
                VideoGrid(model: model, title: title, showsRefresh: showsRefresh, refreshTitle: refreshTitle)
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil { model = FeedModel(loader: makeLoader(services)) }
            await model?.loadIfNeeded()
        }
    }
}

enum LibraryGrid {
    static var watchLater: PagedGrid {
        PagedGrid(title: "稍后再看", showsRefresh: true) { s in
            { _ in (try await s.interact.watchLater(), nil) }
        }
    }

    static func folder(_ f: FavFolder) -> PagedGrid {
        PagedGrid(title: f.title, showsRefresh: true) { s in
            { token in
                let page = token?.page ?? 1
                let r = try await s.interact.folderContents(id: f.id, page: page)
                return (r.cards, r.nextPage.map(PageToken.page))
            }
        }
    }
}

/// Error text for a failed action, with the not-logged-in case spelled out.
func actionErrorText(_ error: Error) -> String {
    if let b = error as? BiliError {
        if b.isNotLoggedIn { return "需要先登录（「我的」页扫码）" }
        if case let .api(code, message) = b { return message.isEmpty ? "操作失败（\(code)）" : "\(message)（\(code)）" }
        return b.description
    }
    return error.localizedDescription
}

/// How many pages deep each tab's navigation is, so the root's Back handling can leave a tab
/// alone while it still has pages to pop.
@MainActor @Observable
final class NavDepths {
    var counts: [String: Int] = [:]
    func isAtRoot(_ key: String) -> Bool { (counts[key] ?? 0) == 0 }
}

/// A NavigationStack that reports its depth under `key` (the tab's id).
struct TrackedStack<Content: View>: View {
    let key: String
    @ViewBuilder let content: () -> Content

    @State private var path = NavigationPath()
    @Environment(NavDepths.self) private var depths

    var body: some View {
        NavigationStack(path: $path) { content() }
            .onChange(of: path.count) { _, n in depths.counts[key] = n }
    }
}
