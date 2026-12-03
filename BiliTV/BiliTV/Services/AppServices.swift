import Foundation

/// Single place that decides which implementations the app uses.
/// Swap the mocks for BiliKit / BTRCore adapters here (see README).
struct AppServices: Sendable {
    let auth: any AuthService
    let playURL: any PlayURLService
    let proxy: any PlaybackProxy
    let browse: any BrowseService
    let danmaku: any DanmakuService
    let interact: any InteractService

    /// Real BiliKit / BTRCore services; pass `-useMocks` as a launch argument for the offline mocks.
    static func makeDefault() -> AppServices {
        ProcessInfo.processInfo.arguments.contains("-useMocks") ? makeMocks() : RealServices.make()
    }

    static func makeMocks() -> AppServices {
        AppServices(
            auth: MockAuthService(),
            playURL: MockPlayURLService(),
            proxy: MockPlaybackProxy(),
            browse: MockBrowseService(),
            danmaku: MockDanmakuService(),
            interact: MockInteractService()
        )
    }
}
