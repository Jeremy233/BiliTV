import SwiftUI
import BiliKit

/// 热门. First version: the combined popular list. The discover agent replaces it with
/// 综合热门, 每周必看, 入站必刷 and 排行榜.
struct PopularScreen: View {
    var body: some View {
        VideoFeedScreen(title: "综合热门") { services in
            { token in
                let page = token?.page ?? 1
                let result = try await services.browse.popular(page: page)
                return (result.cards, result.hasMore ? .page(page + 1) : nil)
            }
        }
        .screenID("popular")
    }
}
