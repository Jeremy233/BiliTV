import SwiftUI
import BiliKit

/// The full page of one video, reached from "查看详情" in a long-press menu. Wraps the existing
/// detail view; the player agent redesigns it.
struct VideoDetailScreen: View {
    let bvid: String

    var body: some View {
        VideoDetailView(card: VideoCard(bvid: bvid, title: "", cover: nil, ownerName: "", ownerMID: 0,
                                        durationText: nil, viewsText: nil, published: nil))
            .screenID("videoDetail")
    }
}
