import SwiftUI

/// The app shell: the sidebar, one navigation stack per tab, and the things presented over
/// everything (player, login, toasts).
struct RootView: View {
    @State private var appliedLaunchRoute = false

    @Environment(\.services) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows

    var body: some View {
        @Bindable var navigator = navigator
        @Bindable var player = player
        @Bindable var account = account

        TabView(selection: $navigator.tab) {
            Tab(value: AppTab.search, role: .search) {
                TabRoot(tab: .search) { SearchScreen() }
            }
            .accessibilityIdentifier("tab.search")
            item(.home) { HomeScreen() }
            // With the number of new items since 动态 was last opened (SPEC 4).
            item(.following, count: FollowingBadge.shared.count) { FollowingScreen() }
            item(.popular) { PopularScreen() }
            item(.zones) { ZonesScreen() }
            item(.pgc) { PGCScreen() }
            item(.live) { LiveScreen() }
            TabSection("我的") {
                item(.history) { HistoryScreen() }
                item(.watchLater) { WatchLaterScreen() }
                item(.favorites) { FavoritesScreen() }
                item(.bangumi) { BangumiFollowScreen() }
            }
            // A section of its own, so 设置 comes last: the sidebar lists plain tabs before sections.
            TabSection {
                item(.settings) { SettingsScreen() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Back walks up one level per press (SPEC 4): from a page to the sidebar (the system does
        // that), from the sidebar of any other tab to 首页, and only from 首页's sidebar out of the
        // app. One press too many used to leave the app from wherever the sidebar was open.
        .onExitCommand(perform: navigator.tab == .home ? nil : { navigator.tab = .home })
        .fullScreenCover(item: $player.current) { request in
            PlayerEntrance(request: request) {
                PlayerHost(request: request)
                    .overlay { ToastOverlay() }
            }
            // Replaces any `screen.<name>` the presented view sets on its root: inside the
            // player there is one identifier, `player`.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("player")
            // The page underneath shows through while the player fades in and out.
            .presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $account.isShowingLogin) {
            LoginSheet()
        }
        .overlay { ToastOverlay() }
        .task {
            // Before anything asynchronous, so a pushed screen is on top when focus first settles.
            applyLaunchRoute()
            account.attach(services)
            await account.refresh()
            await follows.loadIfNeeded(services)
        }
        .onChange(of: account.isLoggedIn) { _, loggedIn in
            if loggedIn { Task { await follows.loadIfNeeded(services) } } else { follows.reset() }
        }
        .task(id: account.isLoggedIn) {
            await FollowingBadge.shared.track(services, signedIn: account.isLoggedIn)
        }
        // Memory warning: decoded pictures and the video bytes kept for seeking back can be made or
        // fetched again; the system ending the app cannot be undone.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            ImagePipeline.shared.releaseMemory()
            Task { await services.proxy.releaseMemory() }
        }
    }

    /// `count` is a number of new items to show with the tab. tvOS has no badge for a sidebar tab,
    /// so the number follows the title.
    private func item<Content: View>(_ tab: AppTab, count: Int = 0,
                                     @ViewBuilder content: @escaping () -> Content) -> some TabContent<AppTab> {
        Tab(count > 0 ? "\(tab.title)  \(min(count, 99))" : tab.title, systemImage: tab.systemImage, value: tab) {
            TabRoot(tab: tab, content: content)
        }
        .accessibilityIdentifier("tab.\(tab.rawValue)")
    }

    /// `-route …` and the older debug arguments (`-autoplay BVxxxx [-qn 126] [-page 2]`, `-probe BVxxxx`).
    private func applyLaunchRoute() {
        guard !appliedLaunchRoute else { return }
        appliedLaunchRoute = true
        switch LaunchOptions.route {
        case .gallery: navigator.push(GalleryRoute())
        case .uploader(let mid): navigator.push(.uploader(mid: mid, name: ""))
        case .video(let bvid): navigator.push(.videoDetail(bvid: bvid))
        case .play(let bvid): player.play(PlayRequest(kind: .video(bvid: bvid, page: nil)))
        case .season(let id): navigator.push(.season(.season(id)))
        case .zone(let id): navigator.push(.zone(id: id, name: ""))
        case .live(let id): player.play(.live(roomID: id))
        case .login: account.requireLogin()
        case nil: applyDebugArguments()
        }
    }

    private func applyDebugArguments() {
        #if DEBUG
        let qn = LaunchOptions.value("-qn").flatMap(Int.init) ?? VideoQuality.dolbyVision.rawValue
        if let bvid = LaunchOptions.value("-probe") {
            Task.detached { await NetProbe.run(bvid: bvid, qn: qn, client: RealServices.client) }
        } else if let bvid = LaunchOptions.value("-autoplay") {
            player.play(PlayRequest(kind: .video(bvid: bvid, page: LaunchOptions.value("-page").flatMap(Int.init))))
        }
        #endif
    }
}

