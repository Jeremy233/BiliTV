import Foundation

/// Everything the app talks to, in one value in the environment (`@Environment(\.services)`).
///
/// The first six are the services the player and the shared actions use. The rest are one per
/// feature domain; each lives in `Services/<Domain>/` and is owned by the agent that builds that
/// feature, so nobody edits this file to add a method.
struct AppServices: Sendable {
    let auth: any AuthService
    let playURL: any PlayURLService
    let proxy: any PlaybackProxy
    let browse: any BrowseService
    let danmaku: any DanmakuService
    let interact: any InteractService

    let home: any HomeService
    let following: any FollowingService
    let popular: any PopularService
    let zones: any ZoneService
    let search: any SearchService
    let uploader: any UploaderService
    let library: any LibraryService
    let pgc: any PGCService
    let live: any LiveService

    /// Real BiliKit / BTRCore services; pass `-useMocks` as a launch argument for the offline mocks.
    static func makeDefault() -> AppServices {
        LaunchOptions.useMocks ? makeMocks() : RealServices.make()
    }

    static func makeMocks() -> AppServices {
        AppServices(
            auth: MockAuthService(),
            playURL: MockPlayURLService(),
            proxy: MockPlaybackProxy(),
            browse: MockBrowseService(),
            danmaku: MockDanmakuService(),
            interact: MockInteractService(),
            home: MockHomeService(),
            following: MockFollowingService(),
            popular: MockPopularService(),
            zones: MockZoneService(),
            search: MockSearchService(),
            uploader: MockUploaderService(),
            library: MockLibraryService(),
            pgc: MockPGCService(),
            live: MockLiveService()
        )
    }
}
