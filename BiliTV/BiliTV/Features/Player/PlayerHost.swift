import SwiftUI

/// What `RootView` presents full screen for a `PlayRequest`: the right player for its kind.
struct PlayerHost: View {
    let request: PlayRequest

    @AppStorage(SettingsKeys.preferredQuality) private var preferredQuality: VideoQuality = .dolbyVision

    var body: some View {
        switch request.kind {
        case let .video(bvid, page):
            PlayerScreen(request: VideoPlayRequest(bvid: bvid, quality: quality, page: page ?? 1, startPosition: request.startPosition))
        case .episode:
            PlaceholderScreen(title: request.title.isEmpty ? "番剧影视" : request.title, name: nil, systemImage: "tv",
                              note: "番剧和影视的播放正在接入。按返回键关闭。")
        case let .live(roomID):
            LiveRoomScreen(roomID: roomID)
        }
    }

    /// `-qn <n>` (debug runs) wins over the setting.
    private var quality: VideoQuality {
        LaunchOptions.value("-qn").flatMap(Int.init).flatMap(VideoQuality.init(rawValue:)) ?? preferredQuality
    }
}
