import SwiftUI
import BiliKit
import BTRCore
import AVFoundation

@main
struct BiliTVApp: App {
    @State private var services = AppServices.makeDefault()
    @State private var follows = FollowStore()
    @State private var navDepths = NavDepths()

    init() {
        #if DEBUG
        BTRLog.handler = { print("[BTR] \($0)") }
        let modes = AVPlayer.availableHDRModes
        print("[Display] eligibleForHDR=\(AVPlayer.eligibleForHDRPlayback) hlg=\(modes.contains(.hlg)) hdr10=\(modes.contains(.hdr10)) dolbyVision=\(modes.contains(.dolbyVision))")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.services, services)
                .environment(follows)
                .environment(navDepths)
                .task { await follows.loadIfNeeded(services) }
        }
    }
}

struct RootView: View {
    enum Tab: String, Hashable { case home, popular, following, search, history, login, settings, debugPlay }

    @State private var selection: Tab = Self.initialTab
    @Environment(NavDepths.self) private var navDepths

    /// `-tab home|following|search|history|login|settings|play` launch argument, for screenshots / debugging.
    private static var initialTab: Tab {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-tab"), i + 1 < args.count else { return .home }
        return args[i + 1] == "play" ? .debugPlay : Tab(rawValue: args[i + 1]) ?? .home
    }

    /// Debug: `-detail BVxxxx` opens that video's detail page on launch (screenshots without a remote).
    private static let launchDetail: VideoCard? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-detail"), i + 1 < args.count {
            return VideoCard(bvid: args[i + 1], title: "", cover: nil, ownerName: "", ownerMID: 0,
                             durationText: nil, viewsText: nil, published: nil)
        }
        #endif
        return nil
    }()

    /// Debug: `-uploader <mid>` opens that uploader's page on launch.
    private static let launchUploader: UploaderRoute? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-uploader"), i + 1 < args.count, let mid = Int(args[i + 1]) {
            return UploaderRoute(mid: mid, name: "")
        }
        #endif
        return nil
    }()

    /// Set while a debug launch target (-detail / -uploader) is on screen; ⏎ Back returns to the tabs.
    @State private var showLaunchTarget = Self.launchDetail != nil || Self.launchUploader != nil

    var body: some View {
        // Debug launch targets replace the tabs (a cover presented at launch was flaky) until Back.
        if showLaunchTarget, let card = Self.launchDetail {
            NavigationStack { VideoDetailView(card: card).biliDestinations() }
                .onExitCommand { showLaunchTarget = false }
        } else if showLaunchTarget, let route = Self.launchUploader {
            NavigationStack { UploaderView(route: route).biliDestinations() }
                .onExitCommand { showLaunchTarget = false }
        } else {
            tabs
                // Back only leaves the app from 首页. On any other tab (once its own navigation
                // has been popped) it returns to 首页 instead; `nil` keeps the system behaviour.
                // Only at the tab's root: with pages pushed, Back must pop them first.
                .onExitCommand(perform: selection == .home || !navDepths.isAtRoot(selection.rawValue)
                               ? nil : { selection = .home })
        }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            FeedTab.home
                .tabItem { Label("首页", systemImage: "house") }
                .tag(Tab.home)
            PopularTab()
                .tabItem { Label("热门", systemImage: "flame") }
                .tag(Tab.popular)
            FeedTab.following
                .tabItem { Label("动态", systemImage: "person.2") }
                .tag(Tab.following)
            SearchTab()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(Tab.search)
            FeedTab.history
                .tabItem { Label("历史", systemImage: "clock") }
                .tag(Tab.history)
            MyTab()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(Tab.login)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(Tab.settings)
            DebugPlayView()
                .tabItem { Label("调试", systemImage: "ladybug") }
                .tag(Tab.debugPlay)
        }
    }
}

private struct ServicesKey: EnvironmentKey {
    static let defaultValue = AppServices.makeDefault()
}

extension EnvironmentValues {
    var services: AppServices {
        get { self[ServicesKey.self] }
        set { self[ServicesKey.self] = newValue }
    }
}
