import SwiftUI
import BiliKit

/// 动态. First version: videos from followed uploaders. The discover agent replaces it.
struct FollowingScreen: View {
    var body: some View {
        VideoFeedScreen(title: "关注的 UP 主", meta: { card in
            card.published.map { $0.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh_CN"))) }
        }) { services in
            { token in
                let page = try await services.browse.followed(offset: token?.offset)
                return (page.cards, page.nextOffset.map(PageToken.offset))
            }
        }
        .screenID("following")
    }
}
