import SwiftUI
import BiliKit

// A first version that keeps what the app could already do. The library agent replaces it.

/// 历史记录.
struct HistoryScreen: View {
    var body: some View {
        VideoFeedScreen(title: "历史记录", meta: { card in
            guard let progress = card.progress else { return nil }
            return progress < 0 ? "已看完" : "看到 \(BiliFormat.duration(progress))"
        }) { services in
            { token in
                let page = try await services.browse.history(after: token?.historyCursor)
                return (page.cards, page.next.map(PageToken.history))
            }
        }
        .screenID("history")
    }
}
