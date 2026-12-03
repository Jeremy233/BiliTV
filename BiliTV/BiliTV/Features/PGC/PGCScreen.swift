import SwiftUI

// Stub. See docs/design/SPEC.md for what belongs here.

/// 番剧影视: the channel pages for 番剧, 国创, 电影, 电视剧, 纪录片 and 综艺.
struct PGCScreen: View {
    var body: some View { PlaceholderScreen(title: "番剧影视", name: "pgc", systemImage: "tv") }
}

/// One season (an anime, a film, a series): details and episodes.
struct SeasonScreen: View {
    let ref: SeasonRef

    var body: some View { PlaceholderScreen(title: "剧集详情", name: "season", systemImage: "tv") }
}
