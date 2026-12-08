import SwiftUI
import UIKit

/// 人像防挡 in 设置's 弹幕 group.
struct DanmakuMaskSettingsRow: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        SwitchRow(title: "人像防挡", isOn: $store.danmaku.avoidPeople)
            .accessibilityIdentifier("settings.danmakuMask")
    }
}
