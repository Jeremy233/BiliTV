import Foundation
import Observation

/// UserDefaults keys. The older ones keep their names so settings made before the redesign survive.
enum SettingsKeys {
    static let cdnMode = "settings.cdnMode"
    static let customHost = "settings.customHost"
    static let threadCount = "settings.threadCount"
    static let bufferAhead = "settings.bufferAheadSeconds"
    static let audioAcceleration = "settings.audioAcceleration"
    static let btrEnabled = "settings.btrEnabled"
    static let preferredQuality = "settings.preferredQuality"
    static let codecPreference = "settings.codecPreference"
    static let autoplayNextKey = "settings.autoplayNext"
    static let resumeHint = "settings.resumeHint"
    static let showStats = "settings.showStats"
    static let audioMode = "settings.audioMode"
    static let subtitlesOn = "settings.subtitlesOn"
    static let subtitleLanguage = "settings.subtitleLanguage"
    static let homeLayout = "settings.homeLayout"
    static let videoOpening = "settings.videoOpening"

    /// The proxy settings as the playback services read them, off the main actor.
    static func proxyConfiguration(_ defaults: UserDefaults = .standard) -> ProxyConfiguration {
        var config = ProxyConfiguration()
        if let raw = defaults.string(forKey: cdnMode), let mode = CDNMode(rawValue: raw) { config.cdnMode = mode }
        config.customHost = defaults.string(forKey: customHost) ?? ""
        config.threadCount = defaults.integer(forKey: threadCount)   // 0 / unset = auto
        let ahead = defaults.double(forKey: bufferAhead)
        if ahead > 0 { config.bufferAheadSeconds = ahead }
        if defaults.object(forKey: audioAcceleration) != nil { config.audioAcceleration = defaults.bool(forKey: audioAcceleration) }
        if defaults.object(forKey: btrEnabled) != nil { config.btrEnabled = defaults.bool(forKey: btrEnabled) }
        // `-btr off|on` launch argument (A/B runs) wins over the stored setting.
        if let value = LaunchOptions.value("-btr") { config.btrEnabled = value.lowercased() != "off" }
        return config
    }
}

/// Which extra audio track to offer next to plain AAC (the device falls back to AAC itself).
enum AudioMode: String, CaseIterable, Identifiable {
    case dolby, hiRes, aac

    var id: String { rawValue }
    var label: String {
        switch self {
        case .dolby: "杜比全景声"
        case .hiRes: "Hi-Res 无损"
        case .aac: "普通"
        }
    }

    static var current: AudioMode {
        // `-audio dolby|hiRes|aac` launch argument (testing) wins over the setting.
        if let raw = LaunchOptions.value("-audio"), let mode = AudioMode(rawValue: raw) { return mode }
        return UserDefaults.standard.string(forKey: SettingsKeys.audioMode).flatMap(AudioMode.init(rawValue:)) ?? .dolby
    }
}

/// What selecting a video in a list does.
enum VideoOpening: String, CaseIterable, Identifiable {
    /// Plays it at once.
    case play
    /// Opens its detail page, which loads the video meanwhile; 播放 there starts it.
    case detail

    var id: String { rawValue }
    var label: String {
        switch self {
        case .play: "直接播放"
        case .detail: "进入详情页"
        }
    }
}

/// Which video codec to pick when a quality comes in more than one.
enum SettingsCodecPreference: String, CaseIterable, Identifiable {
    /// Smaller files at the same picture; what Dolby Vision and HDR use anyway.
    case hevc
    /// The most compatible stream, for a TV that stutters on HEVC.
    case avc

    var id: String { rawValue }
    var label: String {
        switch self {
        case .hevc: "HEVC 优先"
        case .avc: "AVC 优先"
        }
    }

    static var current: SettingsCodecPreference {
        UserDefaults.standard.string(forKey: SettingsKeys.codecPreference).flatMap(SettingsCodecPreference.init(rawValue:)) ?? .hevc
    }
}

/// The subtitle language to turn on by itself.
enum SettingsSubtitleLanguage: String, CaseIterable, Identifiable {
    case chinese, english, any

    var id: String { rawValue }
    var label: String {
        switch self {
        case .chinese: "中文"
        case .english: "English"
        case .any: "第一个可用的"
        }
    }

    /// Whether a Bilibili subtitle language code (`zh-CN`, `ai-zh`, `en-US`) is this language.
    func matches(_ lan: String) -> Bool {
        switch self {
        case .chinese: lan.hasPrefix("zh") || lan.hasPrefix("ai-zh")
        case .english: lan.hasPrefix("en") || lan.hasPrefix("ai-en")
        case .any: true
        }
    }
}

/// The preferences other features read: playback, danmaku, subtitles and the network. One instance
/// for the app, persisted in UserDefaults as each value changes.
///
///     SettingsStore.shared.danmaku.fontScale
///     SettingsStore.shared.preferredQuality
@MainActor @Observable
final class SettingsStore {
    static let shared = SettingsStore()

    // MARK: Playback

    /// Play the best quality the video has that is not above this one.
    var preferredQuality: VideoQuality { didSet { defaults.set(preferredQuality.rawValue, forKey: SettingsKeys.preferredQuality) } }
    var codecPreference: SettingsCodecPreference { didSet { defaults.set(codecPreference.rawValue, forKey: SettingsKeys.codecPreference) } }
    var audioMode: AudioMode { didSet { defaults.set(audioMode.rawValue, forKey: SettingsKeys.audioMode) } }
    /// When a video ends, offer the next one and play it after a countdown.
    var autoplayNext: Bool { didSet { defaults.set(autoplayNext, forKey: SettingsKeys.autoplayNextKey) } }
    /// After resuming, offer "从头播放" for the first seconds.
    var resumeHint: Bool { didSet { defaults.set(resumeHint, forKey: SettingsKeys.resumeHint) } }
    /// What selecting a video in a list does: play it, or open its detail page.
    var videoOpening: VideoOpening { didSet { defaults.set(videoOpening.rawValue, forKey: SettingsKeys.videoOpening) } }

    // MARK: Danmaku and subtitles

    var danmaku: DanmakuSettings { didSet { danmaku.save(to: defaults) } }
    var subtitlesOn: Bool { didSet { defaults.set(subtitlesOn, forKey: SettingsKeys.subtitlesOn) } }
    var subtitleLanguage: SettingsSubtitleLanguage { didSet { defaults.set(subtitleLanguage.rawValue, forKey: SettingsKeys.subtitleLanguage) } }

    // MARK: 首页

    /// Which sections 首页 shows, in what order. With `-useMocks` or `-homeLayout` it is not saved, so
    /// tests on a device never change the owner's page.
    var homeLayout: HomeLayout {
        didSet {
            guard !LaunchOptions.useMocks, LaunchOptions.value("-homeLayout") == nil,
                  let data = try? JSONEncoder().encode(homeLayout) else { return }
            defaults.set(data, forKey: SettingsKeys.homeLayout)
        }
    }

    // MARK: Network

    var proxy: ProxyConfiguration { didSet { save(proxy) } }

    // MARK: Debug

    /// The statistics overlay in the player.
    var showStats: Bool { didSet { defaults.set(showStats, forKey: SettingsKeys.showStats) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferredQuality = VideoQuality(rawValue: defaults.integer(forKey: SettingsKeys.preferredQuality)) ?? .dolbyVision
        codecPreference = defaults.string(forKey: SettingsKeys.codecPreference).flatMap(SettingsCodecPreference.init(rawValue:)) ?? .hevc
        audioMode = defaults.string(forKey: SettingsKeys.audioMode).flatMap(AudioMode.init(rawValue:)) ?? .dolby
        autoplayNext = defaults.object(forKey: SettingsKeys.autoplayNextKey) as? Bool ?? true
        resumeHint = defaults.object(forKey: SettingsKeys.resumeHint) as? Bool ?? true
        videoOpening = defaults.string(forKey: SettingsKeys.videoOpening).flatMap(VideoOpening.init(rawValue:)) ?? .play
        danmaku = DanmakuSettings.load(defaults)
        subtitlesOn = defaults.object(forKey: SettingsKeys.subtitlesOn) as? Bool ?? false
        // `-subtitles on|off` (tests and screenshots) wins over the stored setting.
        if let value = LaunchOptions.value("-subtitles") { subtitlesOn = value.lowercased() != "off" }
        subtitleLanguage = defaults.string(forKey: SettingsKeys.subtitleLanguage).flatMap(SettingsSubtitleLanguage.init(rawValue:)) ?? .chinese
        proxy = SettingsKeys.proxyConfiguration(defaults)
        showStats = defaults.object(forKey: SettingsKeys.showStats) as? Bool ?? false
        homeLayout = Self.loadHomeLayout(defaults)
    }

    private static func loadHomeLayout(_ defaults: UserDefaults) -> HomeLayout {
        if let spec = LaunchOptions.value("-homeLayout") { return HomeLayout(spec: spec) ?? .standard }
        guard !LaunchOptions.useMocks, let data = defaults.data(forKey: SettingsKeys.homeLayout),
              let stored = try? JSONDecoder().decode(HomeLayout.self, from: data) else { return .standard }
        return stored
    }

    /// `-qn <n>` (debug runs) wins over the setting.
    var startQuality: VideoQuality {
        LaunchOptions.value("-qn").flatMap(Int.init).flatMap(VideoQuality.init(rawValue:)) ?? preferredQuality
    }

    private func save(_ c: ProxyConfiguration) {
        defaults.set(c.cdnMode.rawValue, forKey: SettingsKeys.cdnMode)
        defaults.set(c.customHost, forKey: SettingsKeys.customHost)
        defaults.set(c.threadCount, forKey: SettingsKeys.threadCount)
        defaults.set(c.bufferAheadSeconds, forKey: SettingsKeys.bufferAhead)
        defaults.set(c.audioAcceleration, forKey: SettingsKeys.audioAcceleration)
        defaults.set(c.btrEnabled, forKey: SettingsKeys.btrEnabled)
    }
}
