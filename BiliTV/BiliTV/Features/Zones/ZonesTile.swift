import SwiftUI
import BiliKit

/// An entry of 分区: one of the two special pages or a zone, with its symbol.
enum ZonesEntry: Identifiable, Hashable {
    case special(ZoneSpecial)
    case zone(Zone)

    /// The specials first (SPEC 6.4), then the zones in the site's order.
    static let all: [ZonesEntry] = ZoneSpecial.all.map(ZonesEntry.special) + Zone.all.map(ZonesEntry.zone)

    var id: String {
        switch self {
        case let .special(special): special.route
        case let .zone(zone): String(zone.tid)
        }
    }

    var name: String {
        switch self {
        case let .special(special): special.name
        case let .zone(zone): zone.name
        }
    }

    var systemImage: String {
        switch self {
        case let .special(special): Self.specialSymbols[special.route] ?? "sparkles"
        case let .zone(zone): Self.zoneSymbols[zone.tid] ?? "square.grid.2x2"
        }
    }

    private static let specialSymbols = [
        "hd": "4k.tv",
        "video_podcast": "mic",
    ]

    private static let zoneSymbols = [
        1005: "sparkles",                       // 动画
        1008: "gamecontroller",                 // 游戏
        1007: "repeat",                         // 鬼畜
        1003: "music.note",                     // 音乐
        1004: "figure.dance",                   // 舞蹈
        1001: "film",                           // 影视
        1002: "theatermasks",                   // 娱乐
        1010: "graduationcap",                  // 知识
        1012: "cpu",                            // 科技数码
        1009: "newspaper",                      // 资讯
        1020: "fork.knife",                     // 美食
        1021: "movieclapper",                   // 小剧场
        1013: "car",                            // 汽车
        1014: "hanger",                         // 时尚美妆
        1018: "figure.run",                     // 体育运动
        1024: "pawprint",                       // 动物
        1029: "video",                          // vlog
        1006: "paintpalette",                   // 绘画
        1011: "brain",                          // 人工智能
        1015: "sofa",                           // 家装房产
        1016: "tent",                           // 户外
        1017: "dumbbell",                       // 健身
        1019: "scissors",                       // 手工
        1022: "airplane",                       // 旅游出行
        1023: "leaf",                           // 三农
        1025: "figure.and.child.holdinghands",  // 亲子
        1026: "stethoscope",                    // 健康
        1027: "heart",                          // 情感
        1030: "puzzlepiece",                    // 生活兴趣
        1031: "lightbulb",                      // 生活经验
    ]
}

/// A tile of 分区: the zone's symbol and name on a quiet surface (SPEC 6.4). The interface has no
/// colour of its own (SPEC 3.0), so every tile is the same neutral surface; focus is the system's
/// lift and highlight, and the symbol brightens with the name, as a lockup's title does.
struct ZonesTile: View {
    let entry: ZonesEntry
    let action: () -> Void

    static let size = CGSize(width: Theme.Metrics.columnWidth(5), height: 160)

    var body: some View {
        Button(action: action) { ZonesTileLabel(entry: entry) }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.coverRadius))
            .accessibilityIdentifier("zone.\(entry.id)")
    }
}

private struct ZonesTileLabel: View {
    let entry: ZonesEntry

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: entry.systemImage)
                .font(Theme.Typography.section)
                .foregroundStyle(isFocused ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(entry.name)
                .font(Theme.Typography.section)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: ZonesTile.size.width, height: ZonesTile.size.height, alignment: .leading)
        .background(Theme.Palette.surface)
        .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
        .hoverEffect(.highlight)
        .animation(Theme.Motion.focus, value: isFocused)
        // Tells the page's tracker, from inside the button where its focus is known.
        .reportsFocus()
    }
}
