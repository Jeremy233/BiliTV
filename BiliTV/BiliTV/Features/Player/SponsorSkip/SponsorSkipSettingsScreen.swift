import SwiftUI
import BiliKit

/// The 空降助手 row of 设置 › 播放: what it does now; Select opens its settings.
struct SponsorSkipSettingsRow: View {
    private let settings = SponsorSkipSettings.shared

    var body: some View {
        NavigationLink {
            SponsorSkipSettingsScreen()
        } label: {
            LabeledContent("空降助手", value: settings.isOn ? settings.mode.label : "关")
        }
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
        Form {
            Section {
                Button {
                    if settings.isOn { settings.isOn = false } else { confirmsTurningOn = true }
                } label: {
                    LabeledContent("空降助手", value: settings.isOn ? "开" : "关")
                }
                .accessibilityIdentifier("sponsorSkip.enabled")
            } footer: {
                Text(Self.disclosure)
            }
            if settings.isOn {
                Section {
                    ForEach(SponsorSkipSettings.Mode.allCases, id: \.self) { mode in
                        Button { settings.mode = mode } label: {
                            HStack {
                                Text(mode.label)
                                Spacer()
                                if settings.mode == mode { Image(systemName: "checkmark") }
                            }
                        }
                        .accessibilityIdentifier("sponsorSkip.mode.\(mode.rawValue)")
                    }
                } header: {
                    Text("处理方式")
                } footer: {
                    Text("自动跳过时会提示，5 秒内可以撤销。")
                }
                Section {
                    ForEach(SponsorSkipCategory.allCases, id: \.self) { category in
                        SwitchRow(title: category.label, isOn: picks(category))
                            .accessibilityIdentifier("sponsorSkip.category.\(category.rawValue)")
                    }
                } header: {
                    Text("片段类型")
                }
            }
        }
        .navigationTitle("空降助手")
        .confirmationDialog("开启空降助手？", isPresented: $confirmsTurningOn, titleVisibility: .visible) {
            Button("开启") { settings.isOn = true }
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
