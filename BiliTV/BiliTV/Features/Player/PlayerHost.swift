import SwiftUI

/// What `RootView` presents full screen for a `PlayRequest`: the right player for its kind.
struct PlayerHost: View {
    let request: PlayRequest

    var body: some View {
        switch request.kind {
        case .video, .episode:
            PlaybackScreen(request: request)
        case let .live(roomID):
            LiveRoomScreen(roomID: roomID)
        }
    }
}
