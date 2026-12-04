import SwiftUI
import BiliKit

/// An entry of 分区: one of the two special pages or a zone, with its symbol and colour.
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

    var systemImage: String { style.symbol }

    /// The zone's colour, used very faintly behind its tile and as the light it casts.
    var tint: Color { Color(hue: style.hue, saturation: 0.62, brightness: 0.86) }

    private var style: (symbol: String, hue: Double) {
        switch self {
        case let .special(special): Self.specialStyles[special.route] ?? ("sparkles", 0.6)
        case let .zone(zone): Self.zoneStyles[zone.tid] ?? ("square.grid.2x2", 0.6)
        }
    }

    private static let specialStyles: [String: (String, Double)] = [
        "hd": ("4k.tv", 0.12),
        "video_podcast": ("mic", 0.74),
    ]

    private static let zoneStyles: [Int: (String, Double)] = [
        1005: ("sparkles", 0.92),            // 动画
        1008: ("gamecontroller", 0.58),      // 游戏
        1007: ("repeat", 0.07),              // 鬼畜
        1003: ("music.note", 0.76),          // 音乐
        1004: ("figure.dance", 0.95),        // 舞蹈
        1001: ("film", 0.11),                // 影视
        1002: ("theatermasks", 0.02),        // 娱乐
        1010: ("graduationcap", 0.49),       // 知识
        1012: ("cpu", 0.6),                  // 科技数码
        1009: ("newspaper", 0.62),           // 资讯
        1020: ("fork.knife", 0.08),          // 美食
        1021: ("movieclapper", 0.99),        // 小剧场
        1013: ("car", 0.56),                 // 汽车
        1014: ("hanger", 0.89),              // 时尚美妆
        1018: ("figure.run", 0.38),          // 体育运动
        1024: ("pawprint", 0.09),            // 动物
        1029: ("video", 0.53),               // vlog
        1006: ("paintpalette", 0.8),         // 绘画
        1011: ("brain", 0.68),               // 人工智能
        1015: ("sofa", 0.12),                // 家装房产
        1016: ("tent", 0.33),                // 户外
        1017: ("dumbbell", 0.26),            // 健身
        1019: ("scissors", 0.04),            // 手工
        1022: ("airplane", 0.54),            // 旅游出行
        1023: ("leaf", 0.29),                // 三农
        1025: ("figure.and.child.holdinghands", 0.14), // 亲子
        1026: ("stethoscope", 0.45),         // 健康
        1027: ("heart", 0.97),               // 情感
        1030: ("puzzlepiece", 0.71),         // 生活兴趣
        1031: ("lightbulb", 0.15),           // 生活经验
    ]
}

/// A tile of 分区: the name and a symbol on a faint wash of the zone's colour (SPEC 6.4). Focus
/// lifts it, and its colour lights the room.
struct ZonesTile: View {
    let entry: ZonesEntry
    /// Called when the tile gains focus, to light the room in its colour.
    let onFocus: () -> Void
    let action: () -> Void

    static let size = CGSize(width: Theme.Metrics.columnWidth(5), height: 150)

    var body: some View {
        Button(action: action) { ZonesTileLabel(entry: entry, onFocus: onFocus) }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.coverRadius))
            .accessibilityIdentifier("zone.\(entry.id)")
    }
}

private struct ZonesTileLabel: View {
    let entry: ZonesEntry
    let onFocus: () -> Void

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let tint = entry.tint
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [tint.opacity(isFocused ? 0.5 : 0.26), tint.opacity(isFocused ? 0.26 : 0.1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(Color.white.opacity(0.05))
            // The symbol again, large and faint, cut by the tile's right edge.
            Image(systemName: entry.systemImage)
                .resizable()
                .scaledToFit()
                .frame(width: 128, height: 128)
                .foregroundStyle(.white.opacity(isFocused ? 0.16 : 0.08))
                .offset(x: 34, y: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: entry.systemImage)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 0)
                Text(entry.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .frame(width: ZonesTile.size.width, height: ZonesTile.size.height)
        .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
        .hoverEffect(.highlight)
        .background { FocusGlow(tint: tint, isOn: isFocused, cornerRadius: Theme.Metrics.coverRadius) }
        .animation(Theme.Motion.quick, value: isFocused)
        .onChange(of: isFocused) { _, focused in
            if focused { onFocus() }
        }
    }
}

/// The light of 分区: the focused tile's colour washing in from the top right and fading to black
/// toward the bottom. Tiles have no artwork, so this stands in for the shared ambient backdrop
/// (which, given no image, lays a grey wash over the screen).
struct ZonesRoomLight: View {
    let tint: Color?

    var body: some View {
        ZStack {
            Theme.Palette.background
            if let tint {
                RadialGradient(colors: [tint.opacity(0.36), tint.opacity(0.12), tint.opacity(0)],
                               center: UnitPoint(x: 0.72, y: 0.08), startRadius: 0, endRadius: 1250)
                    .id(tint)
                    .transition(.opacity)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.5), location: 0.55),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        // SPEC 3.4: the light follows focus after 0.1 s and fades over 0.9 s.
        .animation(Theme.Motion.ambient.delay(0.1), value: tint)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
