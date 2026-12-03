import SwiftUI
import BiliKit

// A first version that keeps what the app could already do. The library agent replaces it.

/// 稍后再看.
struct WatchLaterScreen: View {
    var body: some View {
        VideoFeedScreen(title: "稍后再看") { services in
            { _ in (try await services.interact.watchLater(), nil) }
        }
        .screenID("watchLater")
    }
}
