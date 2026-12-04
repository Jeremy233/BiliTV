import SwiftUI

/// Which extra audio track to offer next to plain AAC (the device falls back to AAC itself).
enum AudioMode: String, CaseIterable {
    case dolby, hiRes, aac
    var label: String {
        switch self {
        case .dolby: "自动（杜比优先）"
        case .hiRes: "Hi-Res 无损"
        case .aac: "普通"
        }
    }
    static var current: AudioMode {
        // `-audio dolby|hiRes|aac` launch argument (testing) wins over the setting.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-audio"), i + 1 < args.count, let m = AudioMode(rawValue: args[i + 1]) { return m }
        return UserDefaults.standard.string(forKey: SettingsKeys.audioMode).flatMap(AudioMode.init(rawValue:)) ?? .dolby
    }
}

enum SettingsKeys {
    static let cdnMode = "settings.cdnMode"
    static let customHost = "settings.customHost"
    static let threadCount = "settings.threadCount"
    static let bufferAhead = "settings.bufferAheadSeconds"
    static let audioAcceleration = "settings.audioAcceleration"
    static let btrEnabled = "settings.btrEnabled"
    static let preferredQuality = "settings.preferredQuality"
    static let autoplayNextKey = "settings.autoplayNext"
    static let loopPlaybackKey = "settings.loopPlayback"
    static let showStats = "settings.showStats"
    static let audioMode = "settings.audioMode"

    /// Stats overlay during playback (default on).
    static func statsVisible(_ d: UserDefaults = .standard) -> Bool {
        d.object(forKey: showStats) == nil ? true : d.bool(forKey: showStats)
    }

    /// Play the next part when one ends (default on).
    static func autoplayNext(_ d: UserDefaults = .standard) -> Bool {
        d.object(forKey: autoplayNextKey) == nil ? true : d.bool(forKey: autoplayNextKey)
    }

    /// Start the video again when it ends instead of showing the end screen (default off).
    static func loopPlayback(_ d: UserDefaults = .standard) -> Bool { d.bool(forKey: loopPlaybackKey) }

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
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-btr"), i + 1 < args.count { config.btrEnabled = args[i + 1].lowercased() != "off" }
        return config
    }
}

struct SettingsView: View {
    @AppStorage(SettingsKeys.cdnMode) private var cdnMode: CDNMode = .mainlandMultiThread
    @AppStorage(SettingsKeys.customHost) private var customHost = ""
    @AppStorage(SettingsKeys.threadCount) private var threadCount = 0
    @AppStorage(SettingsKeys.bufferAhead) private var bufferAhead = 45.0
    @AppStorage(SettingsKeys.audioAcceleration) private var audioAcceleration = true
    @AppStorage(SettingsKeys.btrEnabled) private var btrEnabled = true
    @AppStorage(SettingsKeys.preferredQuality) private var preferredQuality: VideoQuality = .dolbyVision
    @AppStorage(SettingsKeys.autoplayNextKey) private var autoplayNext = true
    @AppStorage(SettingsKeys.loopPlaybackKey) private var loopPlayback = false
    @AppStorage(SettingsKeys.showStats) private var showStats = true
    @AppStorage(SettingsKeys.audioMode) private var audioMode: AudioMode = .dolby

    @AppStorage(DanmakuSettings.Keys.enabled) private var danmakuEnabled = true
    @AppStorage(DanmakuSettings.Keys.opacity) private var danmakuOpacity = 0.85
    @AppStorage(DanmakuSettings.Keys.fontScale) private var danmakuFontScale = 1.0
    @AppStorage(DanmakuSettings.Keys.maxOnScreen) private var danmakuMax = 100
    @AppStorage(DanmakuSettings.Keys.area) private var danmakuArea: DanmakuSettings.Area = .full
    @AppStorage(DanmakuSettings.Keys.speed) private var danmakuSpeed = 8.0

    /// BTR's choices; 0 = automatic.
    private let threadOptions = [0, 4, 8, 16, 32, 64, 128]
    private let bufferOptions: [Double] = [30, 45, 90, 180]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CycleRow(title: "首选画质", selection: $preferredQuality, options: VideoQuality.allCases) { $0.label }
                    CycleRow(title: "音轨", selection: $audioMode, options: AudioMode.allCases) { $0.label }
                    SwitchRow(title: "自动播放下一集", isOn: $autoplayNext)
                    SwitchRow(title: "循环播放", isOn: $loopPlayback)
                    SwitchRow(title: "显示播放统计", isOn: $showStats)
                } header: {
                    Text("播放")
                } footer: {
                    Text("播放不高于首选画质的最好一档：杜比视界 → HDR → 4K → 1080P 60帧 → … 音轨：杜比 / Hi-Res 只在视频有时使用，设备不支持时自动用普通音轨。循环播放：播完从头再放；关闭时最后一集播完显示播放列表和相关推荐。播放中下滑打开信息栏，可切换画质、倍速、字幕和分集；进度条显示时再按下键看简介、评论、播放列表和相关推荐。")
                }

                Section {
                    SwitchRow(title: "弹幕", isOn: $danmakuEnabled)
                    if danmakuEnabled {
                        CycleRow(title: "透明度", selection: $danmakuOpacity, options: DanmakuSettings.opacityOptions) { "\(Int(($0 * 100).rounded()))%" }
                        CycleRow(title: "字号", selection: $danmakuFontScale, options: DanmakuSettings.fontScaleOptions) { "\(Int(($0 * 100).rounded()))%" }
                        CycleRow(title: "最多同屏", selection: $danmakuMax, options: DanmakuSettings.maxOnScreenOptions) { $0 == 0 ? "不限" : "\($0) 条" }
                        CycleRow(title: "显示区域", selection: $danmakuArea, options: DanmakuSettings.Area.allCases) { $0.label }
                        CycleRow(title: "滚动速度", selection: $danmakuSpeed, options: DanmakuSettings.speedOptions) { "\(Int($0)) 秒/屏" }
                    }
                } header: {
                    Text("弹幕")
                } footer: {
                    Text("播放中下滑打开信息栏，可用「弹幕」按钮快速开关。")
                }

                Section {
                    SwitchRow(title: "BTR 多线程加速", isOn: $btrEnabled)
                    CycleRow(title: "CDN 模式", selection: $cdnMode, options: CDNMode.allCases) { $0.label }
                    if cdnMode == .custom {
                        TextField("自定义 CDN 节点（例如 upos-sz-mirrorali.bilivideo.com）", text: $customHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("网络")
                } footer: {
                    Text("按一下切换到下一个选项。BTR 关闭时和普通播放器一样，只用一条连接直连 B站给的地址，适合对比测试。大陆 CDN（BTR 默认）：多个大陆节点并行分块下载；海外 CDN：海外节点加上 B站返回的海外地址。")
                }

                Section("下载") {
                    CycleRow(title: "每路线程数", selection: $threadCount, options: threadOptions) { $0 == 0 ? "自动（8–64）" : "\($0)" }
                    CycleRow(title: "预读时长", selection: $bufferAhead, options: bufferOptions) { "\(Int($0)) 秒" }
                    SwitchRow(title: "音频也加速", isOn: $audioAcceleration)
                }

                Section("关于") {
                    // Plain rows can't take focus on tvOS, so the list can't scroll down to them:
                    // make them (inert) buttons.
                    InfoRow(title: "版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    InfoRow(title: "服务", value: ProcessInfo.processInfo.arguments.contains("-useMocks") ? "模拟数据" : "BiliKit + BTRCore")
                }
            }
            .navigationTitle("设置")
        }
    }
}

/// One row that steps through its options on each press. Used instead of `Picker`, whose
/// pushed option list renders blank on tvOS 27 inside this TabView + NavigationStack.
struct CycleRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Button {
            let i = options.firstIndex(of: selection) ?? -1
            selection = options[(i + 1) % options.count]
        } label: {
            LabeledContent(title, value: label(selection))
        }
    }
}

/// A read-only row that can still be focused (and so scrolled to) with the remote.
struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        Button {} label: { LabeledContent(title, value: value) }
    }
}

/// On/off row showing 开 / 关 (the system Toggle shows "On/Off" in the device language).
struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: { LabeledContent(title, value: isOn ? "开" : "关") }
    }
}
