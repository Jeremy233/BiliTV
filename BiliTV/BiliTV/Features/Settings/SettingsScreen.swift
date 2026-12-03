import SwiftUI
import BiliKit

/// 设置: the account, playback, danmaku, subtitles, the network and about (SPEC 6.17), as the
/// system's grouped list. Every value lives in `SettingsStore` and applies at once.
struct SettingsScreen: View {
    @Environment(AccountStore.self) private var account
    @State private var confirmSignOut = false
    /// The first row of each group, so `-settingsGroup <name>` can start there.
    @FocusState private var focused: SettingsGroup?

    var body: some View {
        @Bindable var store = SettingsStore.shared
        Form {
            Section {
                accountRow
                    .focused($focused, equals: .account)
                if account.isLoggedIn {
                    NavigationLink(value: Route.followingList) {
                        Label("关注列表", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("settings.following")
                }
            } header: {
                Text("账号")
            }

            Section {
                ChoiceRow(title: "默认画质", selection: $store.preferredQuality, choices: VideoQuality.allCases.map { ($0, $0.label) })
                    .focused($focused, equals: .playback)
                    .accessibilityIdentifier("settings.quality")
                ChoiceRow(title: "编码偏好", selection: $store.codecPreference, choices: CodecPreference.allCases.map { ($0, $0.label) })
                ChoiceRow(title: "音轨", selection: $store.audioMode, choices: AudioMode.allCases.map { ($0, $0.label) })
                SwitchRow(title: "自动连播", isOn: $store.autoplayNext)
                    .accessibilityIdentifier("settings.autoplay")
                SwitchRow(title: "续播提示", isOn: $store.resumeHint)
            } header: {
                Text("播放")
            } footer: {
                Text("播放不高于默认画质的最好一档。编码一般选 HEVC；画面卡顿时可以试试 AVC。杜比全景声和 Hi-Res 只在视频提供、设备也支持时使用，否则用普通音轨。续播提示：从上次的位置继续时，前几秒提供“从头播放”。")
            }

            Section {
                SwitchRow(title: "显示弹幕", isOn: $store.danmaku.enabled)
                    .focused($focused, equals: .danmaku)
                    .accessibilityIdentifier("settings.danmaku")
                ChoiceRow(title: "显示区域", selection: $store.danmaku.area, choices: DanmakuSettings.Area.allCases.map { ($0, $0.label) })
                ChoiceRow(title: "字号", selection: $store.danmaku.fontScale, choices: DanmakuSettings.fontScales)
                ChoiceRow(title: "不透明度", selection: $store.danmaku.opacity, choices: DanmakuSettings.opacities)
                ChoiceRow(title: "速度", selection: $store.danmaku.scrollDuration, choices: DanmakuSettings.speeds)
                ChoiceRow(title: "密度", selection: $store.danmaku.maxOnScreen, choices: DanmakuSettings.densities)
                ChoiceRow(title: "智能屏蔽", selection: $store.danmaku.smartLevel, choices: DanmakuSettings.smartLevels)
                SwitchRow(title: "屏蔽滚动弹幕", isOn: $store.danmaku.blockScroll)
                SwitchRow(title: "屏蔽顶部和底部弹幕", isOn: $store.danmaku.blockFixed)
                SwitchRow(title: "屏蔽彩色弹幕", isOn: $store.danmaku.blockColored)
                SwitchRow(title: "同步账号屏蔽词", isOn: $store.danmaku.syncBlocklist)
                SwitchRow(title: "防挡字幕", isOn: $store.danmaku.avoidSubtitles)
            } header: {
                Text("弹幕")
            } footer: {
                Text("客厅里看，默认只占上半屏、字大一号。智能屏蔽按社区评分隐藏低质量弹幕，等级越高隐藏越多。同步账号屏蔽词需要登录，使用你在哔哩哔哩设置的关键词和用户。防挡字幕：字幕出现时弹幕让出字幕所在的位置。播放中在控制栏的「弹幕」里也能调整。")
            }

            Section {
                SwitchRow(title: "默认开启字幕", isOn: $store.subtitlesOn)
                    .focused($focused, equals: .subtitles)
                ChoiceRow(title: "首选语言", selection: $store.subtitleLanguage, choices: SubtitleLanguage.allCases.map { ($0, $0.label) })
            } header: {
                Text("字幕")
            } footer: {
                Text("有的视频画面里已经带了字幕，所以默认关闭。同一种语言有人工字幕时优先于 AI 字幕。")
            }

            Section {
                SwitchRow(title: "多线程加速", isOn: $store.proxy.btrEnabled)
                    .focused($focused, equals: .network)
                ChoiceRow(title: "线路", selection: $store.proxy.cdnMode, choices: CDNMode.allCases.map { ($0, $0.label) })
                if store.proxy.cdnMode == .custom {
                    TextField("自定义节点，例如 upos-sz-mirrorali.bilivideo.com", text: $store.proxy.customHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                ChoiceRow(title: "每路线程数", selection: $store.proxy.threadCount, choices: Self.threadChoices)
                ChoiceRow(title: "预缓冲时长", selection: $store.proxy.bufferAheadSeconds, choices: Self.bufferChoices)
                SwitchRow(title: "音频也加速", isOn: $store.proxy.audioAcceleration)
            } header: {
                Text("网络加速")
            } footer: {
                Text("加速时，视频从多个节点分块并行下载；关闭后和普通播放器一样只用一条连接，适合对比。大陆线路使用多个大陆节点；海外线路加上哔哩哔哩返回的海外地址。")
            }

            Section {
                InfoRow(title: "版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    .focused($focused, equals: .about)
                InfoRow(title: "服务", value: LaunchOptions.useMocks ? "模拟数据" : "哔哩哔哩")
                NavigationLink("开源许可") { LicensesView() }
                SwitchRow(title: "播放统计叠层", isOn: $store.showStats)
                NavigationLink("调试播放") { DebugPlayView() }
            } header: {
                Text("关于")
            }
        }
        .navigationTitle("设置")
        .defaultFocus($focused, LaunchOptions.value("-settingsGroup").flatMap(SettingsGroup.init(rawValue:)))
        .confirmationDialog("退出登录？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { Task { await account.signOut() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后，历史记录、稍后再看和收藏都需要重新扫码登录才能看到。")
        }
        .screenID("settings", fullBleed: false)
    }

    /// The account: avatar, name, level, membership and coins; Select signs in or out.
    private var accountRow: some View {
        Button {
            if account.isLoggedIn { confirmSignOut = true } else { account.requireLogin() }
        } label: {
            HStack(spacing: 28) {
                if let details = account.details {
                    AvatarImage(url: details.face, size: 96)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.secondary)
                        .frame(width: 96, height: 96)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(account.details?.name ?? account.profile?.displayName ?? "未登录")
                        .font(.headline)
                    Text(accountNote).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(account.isLoggedIn ? "退出登录" : "扫码登录").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 14)
        }
        .accessibilityIdentifier("settings.account")
    }

    private var accountNote: String {
        guard account.isLoggedIn else { return "登录后同步历史、收藏、追番和弹幕屏蔽词" }
        guard let d = account.details else { return "正在读取账号信息" }
        var parts = ["Lv\(d.level)", d.vipLabel ?? (d.isVIP ? "大会员" : "未开通大会员")]
        parts.append("硬币 \(d.coins.formatted(.number.precision(.fractionLength(0...1))))")
        return parts.joined(separator: " · ")
    }

    private static let threadChoices: [(Int, String)] = [(0, "自动（8–64）")] + [4, 8, 16, 32, 64, 128].map { ($0, "\($0)") }
    private static let bufferChoices: [(Double, String)] = [30, 45, 90, 180].map { ($0, "\(Int($0)) 秒") }
}

/// The groups `-settingsGroup <name>` puts focus in (screenshots and tests).
enum SettingsGroup: String {
    case account, playback, danmaku, subtitles, network, about
}

/// A row that opens a menu of choices. (A `Picker` pushes a list that renders blank inside this
/// TabView and NavigationStack on tvOS 26.)
struct ChoiceRow<Value: Equatable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]

    var body: some View {
        Menu {
            ForEach(choices.indices, id: \.self) { i in
                Button {
                    selection = choices[i].0
                } label: {
                    if choices[i].0 == selection { Label(choices[i].1, systemImage: "checkmark") } else { Text(choices[i].1) }
                }
            }
        } label: {
            LabeledContent(title, value: current)
        }
    }

    /// The label of the current value; a value from an older version shows its nearest choice.
    private var current: String {
        if let match = choices.first(where: { $0.0 == selection }) { return match.1 }
        if let value = selection as? Double, let options = choices as? [(Double, String)] { return DanmakuSettings.label(value, in: options) }
        if let value = selection as? Int, let options = choices as? [(Int, String)] { return DanmakuSettings.label(value, in: options) }
        return ""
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

/// The app's license and the notices of the code it is built on.
private struct LicensesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("BiliTV 以 GNU 通用公共许可证第 3 版（GPL-3.0）开源。").font(.body)
                Text("BTRCore（多连接分段下载、CDN 选择、sidx 解析和它们的调优参数）移植自 Bilibili-thread-ripper，按 MIT 许可使用：")
                    .font(.body)
                Text(Self.mit)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(32)
                    .background(Color.white.opacity(0.07), in: .rect(cornerRadius: 24, style: .continuous))
                    .focusable()
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, Theme.Metrics.safeV)
            .frame(maxWidth: 1400, alignment: .leading)
        }
        .navigationTitle("开源许可")
    }

    private static let mit = """
    MIT License

    Copyright (c) 2026 Bilibili-thread-ripper contributors

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}
