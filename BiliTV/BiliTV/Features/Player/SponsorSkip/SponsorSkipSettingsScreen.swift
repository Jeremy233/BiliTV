import SwiftUI
import BiliKit

/// The 空降助手 row of 设置: what it does now; Select opens its page.
struct SponsorSkipSettingsRow: View {
    private let settings = SponsorSkipSettings.shared

    var body: some View {
        SettingsLinkRow(title: "空降助手", value: settings.isOn ? settings.mode.label : "关", page: .sponsorSkip)
            .accessibilityIdentifier("settings.sponsorSkip")
    }
}

/// 空降助手 (SPEC 6.20): skipping the stretches viewers marked in a video. Turning it on first says
/// where the marks come from and what is sent; once on, how to handle a segment and which kinds.
struct SponsorSkipSettingsScreen: View {
    private let settings = SponsorSkipSettings.shared
    @State private var confirmsTurningOn = false

    static let disclosure = "片段数据来自第三方社区数据库，开启后会把正在播放的视频编号发送给该服务。"

    var body: some View {
        SettingsPageLayout(name: "sponsorSkip") {
            SettingsIntro(title: "空降助手", summary: "跳过观众在视频里标记的片段，\n比如赞助广告、片头和片尾。默认关闭。")
        } sections: {
            SettingsSection(footer: Self.disclosure) {
                Button {
                    if settings.isOn { withAnimation(Theme.Motion.fade) { settings.isOn = false } } else { confirmsTurningOn = true }
                } label: {
                    SettingsRowLabel(title: "空降助手", value: settings.isOn ? "开" : "关")
                }
                .settingsRow()
                .accessibilityIdentifier("sponsorSkip.enabled")
            }
            if settings.isOn {
                SettingsSection(header: "处理方式", footer: "自动跳过时会提示，5 秒内可以撤销。") {
                    ForEach(SponsorSkipSettings.Mode.allCases, id: \.self) { mode in
                        Button {
                            withAnimation(Theme.Motion.snap) { settings.mode = mode }
                        } label: {
                            SettingsRowLabel(title: mode.label, accessory: settings.mode == mode ? .checkmark : .none)
                        }
                        .settingsRow()
                        .accessibilityIdentifier("sponsorSkip.mode.\(mode.rawValue)")
                    }
                }
                .transition(.opacity)
                SettingsSection(header: "片段类型", footer: "默认只跳过赞助广告。一种都不选时，播放时不会查询片段。") {
                    ForEach(SponsorSkipCategory.allCases, id: \.self) { category in
                        SwitchRow(title: category.label, isOn: picks(category))
                            .accessibilityIdentifier("sponsorSkip.category.\(category.rawValue)")
                    }
                }
                .transition(.opacity)
            }
        }
        .confirmationDialog("开启空降助手？", isPresented: $confirmsTurningOn, titleVisibility: .visible) {
            Button("开启") { withAnimation(Theme.Motion.fade) { settings.isOn = true } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(Self.disclosure)
        }
    }

    private func picks(_ category: SponsorSkipCategory) -> Binding<Bool> {
        Binding {
            settings.categories.contains(category)
        } set: { on in
            if on { settings.categories.insert(category) } else { settings.categories.remove(category) }
        }
    }
}
