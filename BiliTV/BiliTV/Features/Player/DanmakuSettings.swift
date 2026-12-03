import Foundation

/// User preferences for the danmaku overlay (stored in UserDefaults, edited in Settings).
struct DanmakuSettings: Equatable {
    enum Area: String, CaseIterable, Identifiable {
        case full, half, quarter
        var id: String { rawValue }
        var label: String {
            switch self {
            case .full: "全屏"
            case .half: "半屏"
            case .quarter: "顶部 1/4"
            }
        }
        var fraction: Double {
            switch self {
            case .full: 0.92
            case .half: 0.5
            case .quarter: 0.25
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
    }

    static let opacityOptions: [Double] = [1.0, 0.85, 0.7, 0.5, 0.3]
    static let fontScaleOptions: [Double] = [0.8, 1.0, 1.2, 1.5]
    /// 0 = unlimited.
    static let maxOnScreenOptions: [Int] = [30, 60, 100, 200, 0]
    /// Seconds a scrolling comment takes to cross the screen.
    static let speedOptions: [Double] = [6, 8, 10, 12]

    var enabled = true
    var opacity = 0.85
    var fontScale = 1.0
    var maxOnScreen = 100
    var area = Area.full
    var scrollDuration = 8.0

    static func load(_ d: UserDefaults = .standard) -> DanmakuSettings {
        var s = DanmakuSettings()
        if d.object(forKey: Keys.enabled) != nil { s.enabled = d.bool(forKey: Keys.enabled) }
        if d.object(forKey: Keys.opacity) != nil { s.opacity = d.double(forKey: Keys.opacity) }
        if d.object(forKey: Keys.fontScale) != nil { s.fontScale = d.double(forKey: Keys.fontScale) }
        if d.object(forKey: Keys.maxOnScreen) != nil { s.maxOnScreen = d.integer(forKey: Keys.maxOnScreen) }
        if let raw = d.string(forKey: Keys.area), let a = Area(rawValue: raw) { s.area = a }
        if d.object(forKey: Keys.speed) != nil { s.scrollDuration = d.double(forKey: Keys.speed) }
        // `-danmaku off|on` launch argument (tests) wins over the stored setting.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-danmaku"), i + 1 < args.count { s.enabled = args[i + 1].lowercased() != "off" }
        return s
    }
}
