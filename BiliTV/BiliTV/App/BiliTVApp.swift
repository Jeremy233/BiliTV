import SwiftUI
import BiliKit
import BTRCore
import AVFoundation

@main
struct BiliTVApp: App {
    @State private var services = AppServices.makeDefault()
    @State private var follows = FollowStore()
    @State private var account = AccountStore()
    @State private var navigator: Navigator
    @State private var player: PlayerCoordinator
    @State private var ambient = AmbientLight()

    init() {
        let navigator = Navigator(tab: LaunchOptions.initialTab ?? .home)
        _navigator = State(initialValue: navigator)
        _player = State(initialValue: PlayerCoordinator(navigator: navigator))
        FramePacingProbe.shared.startIfAsked()
        #if DEBUG
        ExceptionLog.install()
        BTRLog.handler = { print("[BTR] \($0)") }
        print("[Display] eligibleForHDR=\(AVPlayer.eligibleForHDRPlayback)")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.services, services)
                .environment(follows)
                .environment(account)
                .environment(navigator)
                .environment(player)
                .environment(ambient)
                // A cinema, not a document: the app is dark whatever the system appearance is.
                .preferredColorScheme(.dark)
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
