import Foundation
import Observation
import BiliKit

/// 空降助手's settings (SPEC 6.20), in UserDefaults. Off by default: while it is on, the player asks
/// a third-party service about the video that is playing.
@MainActor @Observable
final class SponsorSkipSettings {
    static let shared = SponsorSkipSettings()

    /// What happens at a segment.
    enum Mode: String, CaseIterable {
        case automatic, button

        var label: String {
            switch self {
            case .automatic: "自动跳过"
            case .button: "只显示“跳过”按钮"
            }
        }
    }

    var isOn: Bool { didSet { defaults.set(isOn, forKey: Keys.on) } }
    var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }
    var categories: Set<SponsorSkipCategory> {
        didSet { defaults.set(categories.map(\.rawValue).sorted(), forKey: Keys.categories) }
    }

    /// The player looks segments up only when this is true.
    var isActive: Bool { isOn && !categories.isEmpty }

    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let on = "settings.sponsorSkip.on"
        static let mode = "settings.sponsorSkip.mode"
        static let categories = "settings.sponsorSkip.categories"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var on = defaults.bool(forKey: Keys.on)
        var mode = defaults.string(forKey: Keys.mode).flatMap(Mode.init(rawValue:)) ?? .automatic
        // `-sponsorSkip auto|button|off` (tests and screenshots) wins over the stored setting without changing it.
        switch LaunchOptions.value("-sponsorSkip") {
        case "auto": (on, mode) = (true, .automatic)
        case "button": (on, mode) = (true, .button)
        case "off": on = false
        default: break
        }
        isOn = on
        self.mode = mode
        categories = defaults.stringArray(forKey: Keys.categories).map { Set($0.compactMap(SponsorSkipCategory.init(rawValue:))) }
            ?? [.sponsor]
    }
}

extension SponsorSkipCategory {
    /// The kind, as the settings list it.
    var label: String {
        switch self {
        case .sponsor: "赞助广告"
        case .selfpromo: "自我推广"
        case .intro: "片头"
        case .outro: "片尾"
        case .interaction: "互动提醒"
        }
    }

    /// What a skip of it is called: "已跳过赞助片段", "跳过片头".
    var skipName: String {
        switch self {
        case .sponsor: "赞助片段"
        case .selfpromo: "自我推广"
        case .intro: "片头"
        case .outro: "片尾"
        case .interaction: "互动提醒"
        }
    }
}
