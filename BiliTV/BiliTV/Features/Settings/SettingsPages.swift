import SwiftUI
import BiliKit

/// The pages of 设置, pushed onto the tab's stack by `SettingsLinkRow`.
enum SettingsPage: String, Hashable {
    case home, playback, sponsorSkip, danmaku, subtitles, network, about, licenses, debugPlay

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .home: SettingsHomePage()
        case .playback: SettingsPlaybackPage()
        case .sponsorSkip: SponsorSkipSettingsScreen()
        case .danmaku: SettingsDanmakuPage()
        case .subtitles: SettingsSubtitlesPage()
        case .network: SettingsNetworkPage()
        case .about: SettingsAboutPage()
        case .licenses: SettingsLicensesPage()
        case .debugPlay: SettingsDebugPlayPage()
        }
    }

    /// The page that opens this one, when it is not 设置 itself.
    var parent: SettingsPage? { self == .licenses || self == .debugPlay ? .about : nil }
}

// MARK: - 首页

/// 首页: which sections the home screen shows, and in what order. Select on a row turns it on or off;
/// the arrows beside it move it up or down, and focus stays on the arrow as the row moves.
struct SettingsHomePage: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        let entries = store.homeLayout.entries
        SettingsPageLayout(name: "settingsHome", title: "首页",
                           summary: "首页从上到下显示哪些内容。\n排在最前面、又有内容的一栏在大图下面；\n为你推荐放在最后，可以一直往下翻。") {
            SettingsSection(footer: "按确认键打开或关闭；在右边的箭头上按确认键调整顺序。\n未登录时只显示为你推荐。") {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 8) {
                        Button {
                            if !store.homeLayout.toggle(entry.section) {
                                ToastCenter.shared.show("至少保留一栏", systemImage: "exclamationmark.circle")
                            }
                        } label: {
                            SettingsRowLabel(title: entry.section.title, value: entry.isOn ? "开" : "关")
                        }
                        .settingsRow()
                        .accessibilityIdentifier("settings.home.\(entry.section.rawValue)")
                        arrow("chevron.up", enabled: index > 0) { move(entry.section, by: -1, in: $store.homeLayout) }
                            .accessibilityLabel("上移")
                            .accessibilityIdentifier("settings.home.\(entry.section.rawValue).up")
                        arrow("chevron.down", enabled: index < entries.count - 1) { move(entry.section, by: 1, in: $store.homeLayout) }
                            .accessibilityLabel("下移")
                            .accessibilityIdentifier("settings.home.\(entry.section.rawValue).down")
                    }
                }
            }
            SettingsSection {
                SettingsActionRow(title: "恢复默认") {
                    withAnimation(Theme.Motion.snap) { store.homeLayout = .standard }
                }
                .accessibilityIdentifier("settings.home.reset")
            }
        }
    }

    /// An arrow that moves its row. At the end of the list it stays focusable and does nothing: a
    /// disabled button would hand focus to the row beside it.
    private func arrow(_ systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsArrowLabel(systemImage: systemImage, enabled: enabled)
        }
        .settingsRow()
        .frame(width: 96)
    }

    private func move(_ section: HomeSection, by offset: Int, in layout: Binding<HomeLayout>) {
        withAnimation(Theme.Motion.snap) { _ = layout.wrappedValue.move(section, by: offset) }
    }
}

/// An arrow on a settings row, dark on the focus platter, quiet when it has nowhere to go.
private struct SettingsArrowLabel: View {
    let systemImage: String
    let enabled: Bool

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Image(systemName: systemImage)
            .font(.callout.weight(.semibold))
            .foregroundStyle(isFocused ? SettingsMetrics.ink.opacity(enabled ? 1 : 0.3)
                                       : Theme.Palette.secondaryText.opacity(enabled ? 1 : 0.4))
            .frame(maxWidth: .infinity)
            .reportsFocus()
    }
}

// MARK: - 播放

/// 播放: where a video starts (quality, codec, audio) and what happens around it.
struct SettingsPlaybackPage: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        SettingsPageLayout(name: "settingsPlayback", title: "播放",
                           summary: "视频从哪一档画质、用哪种编码和音轨开始，\n播完和再次打开时又怎么做。") {
            SettingsSection(footer: "视频没有这一档画质时，播放比它低的最好一档。") {
                SettingsChoiceRow(title: "默认画质", selection: $store.preferredQuality,
                                  choices: VideoQuality.allCases.map { ($0, $0.label) },
                                  summary: "播放不高于这一档的最好画质。\n杜比视界和 HDR 需要电视支持。")
                    .accessibilityIdentifier("settings.quality")
                SettingsChoiceRow(title: "编码偏好", selection: $store.codecPreference,
                                  choices: SettingsCodecPreference.allCases.map { ($0, $0.label) },
                                  summary: "同一档画质有几种编码时，用哪一种。\nHEVC 更省流量，杜比视界和 HDR 都用它。\n画面卡顿时，可以试试 AVC。")
                    .accessibilityIdentifier("settings.codec")
                SettingsChoiceRow(title: "音轨", selection: $store.audioMode,
                                  choices: AudioMode.allCases.map { ($0, $0.label) },
                                  summary: "杜比全景声和 Hi-Res 无损只在视频提供、\n设备也支持时使用，否则用普通音轨。")
                    .accessibilityIdentifier("settings.audio")
            }
            SettingsSection(footer: "继续观看、播放全部和播放器里的推荐仍然直接播放。") {
                SettingsChoiceRow(title: "选择视频后", selection: $store.videoOpening,
                                  choices: VideoOpening.allCases.map { ($0, $0.label) },
                                  summary: "在列表里按下一个视频时，\n直接开始播放，还是先打开它的详情页。\n详情页会先把视频加载好，\n按播放就能马上开始。")
                    .accessibilityIdentifier("settings.videoOpening")
            }
            SettingsSection(footer: "自动连播：快播完时显示下一个，倒数 5 秒后接着播放。\n续播提示：从上次的位置继续时，开头 8 秒提供“从头播放”。") {
                SwitchRow(title: "自动连播", isOn: $store.autoplayNext)
                    .accessibilityIdentifier("settings.autoplay")
                SwitchRow(title: "续播提示", isOn: $store.resumeHint)
                    .accessibilityIdentifier("settings.resumeHint")
            }
        }
    }
}

// MARK: - 弹幕

/// 弹幕: every default of SPEC 6.14, the same choices as the player's 弹幕 menu.
struct SettingsDanmakuPage: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        SettingsPageLayout(name: "settingsDanmaku", title: "弹幕",
                           summary: "播放时弹幕的默认样子。\n播放中按控制栏的「弹幕」，可以临时调整。") {
            SettingsSection {
                SwitchRow(title: "显示弹幕", isOn: $store.danmaku.enabled)
                    .accessibilityIdentifier("settings.danmaku.enabled")
            }
            SettingsSection(header: "样式") {
                SettingsChoiceRow(title: "显示区域", selection: $store.danmaku.area,
                                  choices: DanmakuSettings.Area.allCases.map { ($0, $0.label) },
                                  summary: "弹幕从画面顶部往下最多占多少。\n字幕和人物多在画面下方，\n所以默认只用上半屏。")
                SettingsChoiceRow(title: "字号", selection: $store.danmaku.fontScale, choices: DanmakuSettings.fontScales,
                                  summary: "相对于标准字号。\n离电视三米远，默认大一号。")
                SettingsChoiceRow(title: "不透明度", selection: $store.danmaku.opacity, choices: DanmakuSettings.opacities,
                                  summary: "越低越透明，画面看得越清楚。")
                SettingsChoiceRow(title: "速度", selection: $store.danmaku.scrollDuration, choices: DanmakuSettings.speeds,
                                  summary: "滚动弹幕从屏幕一边走到另一边的快慢。")
                SettingsChoiceRow(title: "密度", selection: $store.danmaku.maxOnScreen, choices: DanmakuSettings.densities,
                                  summary: "屏幕上同时最多出现多少条弹幕。")
            }
            SettingsSection(header: "屏蔽", footer: "同步账号屏蔽词：使用你在哔哩哔哩设置的屏蔽词和用户，需要登录。") {
                SettingsChoiceRow(title: "智能屏蔽", selection: $store.danmaku.smartLevel, choices: DanmakuSettings.smartLevels,
                                  summary: "按社区评分隐藏低质量的弹幕。\n等级越高，隐藏越多；关闭时显示全部。")
                SwitchRow(title: "屏蔽滚动弹幕", isOn: $store.danmaku.blockScroll)
                SwitchRow(title: "屏蔽顶部和底部弹幕", isOn: $store.danmaku.blockFixed)
                SwitchRow(title: "屏蔽彩色弹幕", isOn: $store.danmaku.blockColored)
                SwitchRow(title: "同步账号屏蔽词", isOn: $store.danmaku.syncBlocklist)
            }
            SettingsSection(header: "防挡",
                            footer: "防挡字幕：字幕出现时，弹幕让出字幕的位置。\n人像防挡：视频带有人像数据时，弹幕从人物身后经过。") {
                SwitchRow(title: "防挡字幕", isOn: $store.danmaku.avoidSubtitles)
                DanmakuMaskSettingsRow()
            }
        }
    }
}

// MARK: - 字幕

/// 字幕: whether subtitles start on, and in which language.
struct SettingsSubtitlesPage: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        SettingsPageLayout(name: "settingsSubtitles", title: "字幕",
                           summary: "有的视频画面里自带字幕，所以默认不显示。\n播放中在控制栏的「更多」里也能打开。") {
            SettingsSection(footer: "同一种语言既有人工字幕又有 AI 字幕时，用人工字幕。") {
                SwitchRow(title: "默认显示字幕", isOn: $store.subtitlesOn)
                    .accessibilityIdentifier("settings.subtitles.enabled")
                SettingsChoiceRow(title: "首选语言", selection: $store.subtitleLanguage,
                                  choices: SettingsSubtitleLanguage.allCases.map { ($0, $0.label) },
                                  summary: "视频有多种字幕时，先显示这一种。")
            }
        }
    }
}

// MARK: - 网络加速

/// 网络加速: the multi-connection downloader and its tuning.
struct SettingsNetworkPage: View {
    private static let threadChoices: [(Int, String)] = [(0, "自动（8–64）")] + [4, 8, 16, 32, 64, 128].map { ($0, "\($0)") }
    private static let bufferChoices: [(Double, String)] = [30, 45, 90, 180].map { ($0, "\(Int($0)) 秒") }

    var body: some View {
        @Bindable var store = SettingsStore.shared
        SettingsPageLayout(name: "settingsNetwork", title: "网络加速",
                           summary: "从多个节点分块并行下载，起播和拖动更快。\n关闭后和普通播放器一样，只用一条连接。") {
            SettingsSection {
                SwitchRow(title: "多线程加速", isOn: $store.proxy.btrEnabled)
                    .accessibilityIdentifier("settings.network.enabled")
            }
            SettingsSection(footer: "大陆线路使用多个大陆节点；海外线路再加上哔哩哔哩返回的海外地址。") {
                SettingsChoiceRow(title: "线路", selection: $store.proxy.cdnMode, choices: CDNMode.allCases.map { ($0, $0.label) },
                                  summary: "从哪些节点下载。\n在海外看，海外线路通常更快。")
                if store.proxy.cdnMode == .custom {
                    SettingsTextField(prompt: "自定义节点，例如 upos-sz-mirrorali.bilivideo.com", text: $store.proxy.customHost)
                }
                SettingsChoiceRow(title: "每路线程数", selection: $store.proxy.threadCount, choices: Self.threadChoices,
                                  summary: "每个节点同时开几条连接。\n自动会按网络情况在 8 到 64 之间调整。")
                SettingsChoiceRow(title: "预缓冲时长", selection: $store.proxy.bufferAheadSeconds, choices: Self.bufferChoices,
                                  summary: "提前下载多少秒的视频。\n越长越不容易卡，但占用的网络也越多。")
                SwitchRow(title: "音频也加速", isOn: $store.proxy.audioAcceleration)
            }
        }
    }
}

// MARK: - 关于

/// 关于: the version, the licences, and the tools for checking playback.
struct SettingsAboutPage: View {
    /// "0.1.0".
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    private static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    var body: some View {
        @Bindable var store = SettingsStore.shared
        SettingsPageLayout(name: "settingsAbout", title: "关于",
                           summary: "在客厅，好好看 B 站。\nBiliTV 是开源的第三方客户端，\n与哔哩哔哩官方无关。") {
            SettingsSection {
                SettingsInfoRow(title: "版本", value: "\(Self.version) (\(Self.build))")
                    .accessibilityIdentifier("settings.version")
                SettingsInfoRow(title: "服务", value: LaunchOptions.useMocks ? "模拟数据" : "哔哩哔哩")
            }
            SettingsSection(footer: "以 GPL-3.0 开源，并使用了 MIT 和 GPL-3.0 许可的代码。") {
                SettingsLinkRow(title: "开源许可", page: .licenses)
                    .accessibilityIdentifier("settings.licenses")
            }
            SettingsSection(header: "调试", footer: "统计叠层在播放时显示分辨率、编码、码率、缓冲和丢帧，用来查卡顿。") {
                SwitchRow(title: "播放统计叠层", isOn: $store.showStats)
                    .accessibilityIdentifier("settings.stats")
                SettingsLinkRow(title: "调试播放", page: .debugPlay)
                    .accessibilityIdentifier("settings.debugPlay")
            }
        }
    }
}

// MARK: - 开源许可

/// The app's licence and the notices of the code it is built on. Each block takes focus in turn,
/// so the remote scrolls through the text; the one being read is brighter.
struct SettingsLicensesPage: View {
    var body: some View {
        SettingsPageLayout(name: "settingsLicenses", title: "开源许可",
                           summary: "BiliTV 以 GPL-3.0 开源。\n它使用的代码和各自的许可如下。") {
            SettingsSection(header: "Bilibili-thread-ripper · MIT") {
                SettingsReadingBlock(text: "BTRCore 的多连接分段下载、CDN 选择、sidx 解析和它们的调优参数移植自 Bilibili-thread-ripper，按 MIT 许可使用。")
                ForEach(Self.mit, id: \.self) { paragraph in
                    SettingsReadingBlock(text: paragraph, isLegal: true)
                }
            }
            SettingsSection(header: "BiliFast · GPL-3.0") {
                SettingsReadingBlock(text: "BTRCore 的节点记忆、封禁观察期、跳转检测、起播预取和音频优先源自 BiliFast。它与 BiliTV 同样以 GPL-3.0 开源。")
            }
        }
    }

    private static let mit = [
        "MIT License\nCopyright (c) 2026 Bilibili-thread-ripper contributors",
        "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:",
        "The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.",
        "THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.",
    ]
}

/// A paragraph that takes focus so the page can be read with the remote. It has no action, so it
/// shows focus only by brightening its text. It is a button that does nothing: its style learns
/// from inside it whether it has focus, with no focus state to read (see `FocusTracker`); the
/// content of a `.focusable()` view does not.
private struct SettingsReadingBlock: View {
    let text: String
    var isLegal = false

    var body: some View {
        Button {} label: {
            Text(text)
                .font(isLegal ? Theme.Typography.meta : .body)
                .lineSpacing(isLegal ? 5 : 6)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.vertical, 22)
        }
        .buttonStyle(SettingsReadingStyle())
        // It reads as text, not as a control.
        .accessibilityRemoveTraits(.isButton)
    }
}

/// The paragraph in its resting colour, brighter while it has focus.
private struct SettingsReadingStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Paragraph(configuration: configuration)
    }

    private struct Paragraph: View {
        let configuration: Configuration

        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
                .animation(Theme.Motion.fade, value: isFocused)
        }
    }
}

// MARK: - 调试播放

/// 关于 › 调试播放: play any BV id, with the recent ones kept. Quality comes from the player's own
/// 画质 menu. The launch arguments `-autoplay BVxxxx [-qn 126] [-page 2]` and `-probe BVxxxx` are
/// handled by `RootView`.
struct SettingsDebugPlayPage: View {
    @AppStorage("debug.bvid") private var bvid = "BV19u8BzREBk"
    @AppStorage("debug.recent") private var recentRaw = "BV19u8BzREBk"
    @Environment(PlayerCoordinator.self) private var player

    private var recent: [String] {
        recentRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        SettingsPageLayout(name: "settingsDebugPlay", title: "调试播放",
                           summary: "按 BV 号播放任意视频，检查画质和加速。\n画质在播放器的「画质」菜单里切换。") {
            SettingsSection {
                SettingsTextField(prompt: "BV 号", text: $bvid)
                    .accessibilityIdentifier("settings.debugPlay.bvid")
                SettingsActionRow(title: "播放", value: bvid.trimmingCharacters(in: .whitespaces)) { play(bvid) }
                    .disabled(bvid.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("settings.debugPlay.play")
            }
            if !recent.isEmpty {
                SettingsSection(header: "最近") {
                    ForEach(recent, id: \.self) { id in
                        SettingsActionRow(title: id) {
                            bvid = id
                            play(id)
                        }
                    }
                }
            }
        }
    }

    private func play(_ raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        recentRaw = ([id] + recent.filter { $0 != id }).prefix(10).joined(separator: ",")
        player.play(PlayRequest(kind: .video(bvid: id, page: nil)))
    }
}
