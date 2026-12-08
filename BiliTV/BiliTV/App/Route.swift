import SwiftUI
import Observation
import BiliKit

/// Which season a screen should open: by season, by one of its episodes, or by media id.
enum SeasonRef: Hashable, Sendable {
    case season(Int)
    case episode(Int)
    case media(Int)
}

/// Destinations any feature may push. A feature keeps its private destinations to itself: its own
/// `navigationDestination(for:)` on its root screen, pushed with `Navigator.push(_:)`.
enum Route: Hashable {
    case uploader(mid: Int, name: String)
    case videoDetail(bvid: String)
    case season(SeasonRef)
    case zone(id: Int, name: String)
    case favFolder(id: Int, title: String)
    case collection(mid: Int, id: Int, title: String, isSeries: Bool)
    case liveArea(parentID: Int, areaID: Int, name: String)
    case followingList
}

/// Pushed by `-route gallery`.
struct GalleryRoute: Hashable {}

extension View {
    /// Registers the shared destinations. `TabRoot` applies it once per tab.
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case let .uploader(mid, name): UploaderScreen(mid: mid, name: name)
            case let .videoDetail(bvid): VideoDetailScreen(bvid: bvid)
            case let .season(ref): SeasonScreen(ref: ref)
            case let .zone(id, name): ZoneScreen(id: id, name: name)
            case let .favFolder(id, title): FolderScreen(id: id, title: title)
            case let .collection(mid, id, title, isSeries): CollectionScreen(mid: mid, id: id, title: title, isSeries: isSeries)
            case let .liveArea(parentID, areaID, name): LiveAreaScreen(parentID: parentID, areaID: areaID, name: name)
            case .followingList: FollowingListScreen()
            }
        }
        .navigationDestination(for: GalleryRoute.self) { _ in GalleryScreen() }
    }
}

/// The app's navigation: which tab is showing, and every tab's stack. There is one, set in the
/// environment at the app's root, so every screen reaches it, pushed screens included. (An object
/// set on a tab's own stack does not reach the screens pushed onto that stack.) A push goes onto the
/// stack of the tab that is showing.
///
///     @Environment(Navigator.self) private var navigator: Navigator?
///     navigator?.push(.uploader(mid: card.ownerMID, name: card.ownerName))
@MainActor @Observable
final class Navigator {
    /// The tab on screen. Set it to switch tabs.
    var tab: AppTab
    private var paths: [AppTab: NavigationPath] = [:]
    /// What each tab's stack holds, as far as it is known: the routes pushed with `push(_:)`, and nil
    /// for a feature's own destination. A `NavigationPath` does not say what is in it.
    @ObservationIgnored private var routes: [AppTab: [Route?]] = [:]

    init(tab: AppTab = .home) { self.tab = tab }

    /// The stack of the tab on screen.
    var path: NavigationPath {
        get { paths[tab, default: NavigationPath()] }
        set { set(newValue, of: tab) }
    }

    /// The page on top of the stack of the tab on screen, when it is one of the shared routes.
    var top: Route? { routes[tab]?.last ?? nil }

    func push(_ route: Route) {
        path.append(route)
        routes[tab]?[path.count - 1] = route
    }

    /// For a feature's private destination type.
    func push<Value: Hashable>(_ value: Value) { path.append(value) }

    /// One tab's stack, for its `NavigationStack`.
    func path(of tab: AppTab) -> Binding<NavigationPath> {
        Binding(get: { self.paths[tab, default: NavigationPath()] }, set: { self.set($0, of: tab) })
    }

    /// Stores a stack and keeps `routes` as long as it: Back drops the last, a push adds one.
    private func set(_ path: NavigationPath, of tab: AppTab) {
        paths[tab] = path
        var known = routes[tab] ?? []
        if known.count > path.count { known.removeLast(known.count - path.count) }
        while known.count < path.count { known.append(nil) }
        routes[tab] = known
    }
}

/// Wraps a tab's root screen in its own navigation stack with the shared destinations.
struct TabRoot<Content: View>: View {
    let tab: AppTab
    @ViewBuilder let content: () -> Content

    @Environment(Navigator.self) private var navigator

    var body: some View {
        NavigationStack(path: navigator.path(of: tab)) {
            content().routeDestinations()
        }
    }
}

/// Error text for a failed action, with the not-logged-in case spelled out.
func actionErrorText(_ error: Error) -> String {
    if let bili = error as? BiliError {
        if bili.isNotLoggedIn { return "需要先登录" }
        if case let .api(code, message) = bili { return message.isEmpty ? "操作失败（\(code)）" : "\(message)（\(code)）" }
        return bili.description
    }
    return error.localizedDescription
}
