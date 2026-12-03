import Foundation

/// The sidebar destinations, in display order. Raw values are the `-tab` launch argument.
enum AppTab: String, CaseIterable, Hashable, Identifiable {
    case search, home, following, popular, zones, pgc, live
    case history, watchLater, favorites, bangumi
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: "搜索"
        case .home: "首页"
        case .following: "动态"
        case .popular: "热门"
        case .zones: "分区"
        case .pgc: "番剧影视"
        case .live: "直播"
        case .history: "历史记录"
        case .watchLater: "稍后再看"
        case .favorites: "收藏夹"
        case .bangumi: "追番追剧"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .search: "magnifyingglass"
        case .home: "house"
        case .following: "person.2"
        case .popular: "flame"
        case .zones: "square.grid.2x2"
        case .pgc: "tv"
        case .live: "dot.radiowaves.left.and.right"
        case .history: "clock"
        case .watchLater: "text.badge.plus"
        case .favorites: "star"
        case .bangumi: "heart"
        case .settings: "gearshape"
        }
    }
}
