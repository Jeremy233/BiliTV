import Foundation
import BiliKit

/// How danmaku look in the living room (SPEC 6.14). Edited in Settings and in the player's 弹幕
/// menu; `SettingsStore.shared.danmaku` holds the current value.
struct DanmakuSettings: Equatable {
    /// How much of the picture, from the top, danmaku may use.
    enum Area: String, CaseIterable, Identifiable {
        case quarter, half, threeQuarters, full
        var id: String { rawValue }
        var label: String {
            switch self {
            case .quarter: "顶部 1/4"
            case .half: "上半屏"
            case .threeQuarters: "3/4 屏"
            case .full: "全屏"
            }
        }
        var fraction: Double {
            switch self {
            case .quarter: 0.25
            case .half: 0.5
            case .threeQuarters: 0.75
            case .full: 0.92
            }
        }
    }

    enum Keys {
        static let enabled = "danmaku.enabled"
        static let opacity = "danmaku.opacity"
        static let fontScale = "danmaku.fontScale"
        static let maxOnScreen = "danmaku.maxOnScreen"
        static let area = "danmaku.area"
        static let speed = "danmaku.speed"
        static let blockScroll = "danmaku.blockScroll"
        static let blockFixed = "danmaku.blockFixed"
        static let blockColored = "danmaku.blockColored"
        static let smartLevel = "danmaku.smartLevel"
        static let syncBlocklist = "danmaku.syncBlocklist"
        static let avoidSubtitles = "danmaku.avoidSubtitles"
        static let avoidPeople = "danmaku.avoidPeople"
    }

    /// (value, label) pairs offered in Settings and in the player menu.
    static let fontScales: [(Double, String)] = [(0.75, "75%"), (1, "100%"), (1.25, "125%"), (1.5, "150%"), (1.75, "175%")]
    static let opacities: [(Double, String)] = [(1, "100%"), (0.85, "85%"), (0.7, "70%"), (0.5, "50%"), (0.3, "30%")]
    /// Seconds a scrolling comment takes to cross the screen.
    static let speeds: [(Double, String)] = [(13, "慢"), (10, "适中"), (8, "快"), (6, "很快")]
    /// Most comments on screen at once; 0 = no limit.
    static let densities: [(Int, String)] = [(30, "稀疏"), (60, "正常"), (120, "密集"), (0, "不限")]
    /// Bilibili's 屏蔽等级: comments the community rated below this are hidden. 0 = off.
    static let smartLevels: [(Int, String)] = [(0, "关")] + (1...10).map { ($0, "\($0) 级") }

    var enabled = true
    var area = Area.half
    var fontScale = 1.25
    var opacity = 0.85
    var scrollDuration = 10.0
    var maxOnScreen = 60
    /// 按类型屏蔽.
    var blockScroll = false
    var blockFixed = false
    var blockColored = false
    var smartLevel = 3
    /// Hide the comments the account's own block list (keywords, users) matches.
    var syncBlocklist = true
    /// Keep danmaku out of the subtitle band while subtitles show.
    var avoidSubtitles = true
    /// 人像防挡: danmaku pass behind the people when the video has a person mask (`DanmakuMaskView`).
    var avoidPeople = true

    static func load(_ d: UserDefaults = .standard) -> DanmakuSettings {
        var s = DanmakuSettings()
        func bool(_ key: String, _ value: inout Bool) { if d.object(forKey: key) != nil { value = d.bool(forKey: key) } }
        func double(_ key: String, _ value: inout Double) { if d.object(forKey: key) != nil { value = d.double(forKey: key) } }
        func int(_ key: String, _ value: inout Int) { if d.object(forKey: key) != nil { value = d.integer(forKey: key) } }
        bool(Keys.enabled, &s.enabled)
        double(Keys.opacity, &s.opacity)
        double(Keys.fontScale, &s.fontScale)
        int(Keys.maxOnScreen, &s.maxOnScreen)
        if let raw = d.string(forKey: Keys.area), let a = Area(rawValue: raw) { s.area = a }
        double(Keys.speed, &s.scrollDuration)
        bool(Keys.blockScroll, &s.blockScroll)
        bool(Keys.blockFixed, &s.blockFixed)
        bool(Keys.blockColored, &s.blockColored)
        int(Keys.smartLevel, &s.smartLevel)
        bool(Keys.syncBlocklist, &s.syncBlocklist)
        bool(Keys.avoidSubtitles, &s.avoidSubtitles)
        bool(Keys.avoidPeople, &s.avoidPeople)
        // Values an older version stored snap to the nearest choice offered now.
        s.fontScale = nearest(s.fontScale, in: fontScales)
        s.opacity = nearest(s.opacity, in: opacities)
        s.scrollDuration = nearest(s.scrollDuration, in: speeds)
        if !densities.contains(where: { $0.0 == s.maxOnScreen }) { s.maxOnScreen = nearest(s.maxOnScreen, in: densities.filter { $0.0 > 0 }) }
        // `-danmaku off|on` launch argument (tests) wins over the stored setting.
        if let value = LaunchOptions.value("-danmaku") { s.enabled = value.lowercased() != "off" }
        return s
    }

    func save(to d: UserDefaults = .standard) {
        d.set(enabled, forKey: Keys.enabled)
        d.set(opacity, forKey: Keys.opacity)
        d.set(fontScale, forKey: Keys.fontScale)
        d.set(maxOnScreen, forKey: Keys.maxOnScreen)
        d.set(area.rawValue, forKey: Keys.area)
        d.set(scrollDuration, forKey: Keys.speed)
        d.set(blockScroll, forKey: Keys.blockScroll)
        d.set(blockFixed, forKey: Keys.blockFixed)
        d.set(blockColored, forKey: Keys.blockColored)
        d.set(smartLevel, forKey: Keys.smartLevel)
        d.set(syncBlocklist, forKey: Keys.syncBlocklist)
        d.set(avoidSubtitles, forKey: Keys.avoidSubtitles)
        d.set(avoidPeople, forKey: Keys.avoidPeople)
    }

    /// Whether the filters let this comment through (the account block list is applied separately).
    func allows(_ d: Danmaku) -> Bool {
        guard let mode = d.displayMode else { return false }
        if blockScroll, mode == .scroll { return false }
        if blockFixed, mode != .scroll { return false }
        if blockColored, d.color & 0xFFFFFF != 0xFFFFFF { return false }
        if smartLevel > 0, d.weight > 0, d.weight < Int32(smartLevel) { return false }
        return true
    }

    private static func nearest<V: Comparable & SignedNumeric>(_ value: V, in options: [(V, String)]) -> V {
        options.min { abs($0.0 - value) < abs($1.0 - value) }?.0 ?? value
    }

    /// The label of an option, for the player's menus.
    static func label<V: Equatable>(_ value: V, in options: [(V, String)]) -> String {
        options.first { $0.0 == value }?.1 ?? ""
    }
}
