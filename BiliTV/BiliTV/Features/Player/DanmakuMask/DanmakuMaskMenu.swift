import SwiftUI
import UIKit

/// 人像防挡 in the player's 更多 menu: a switch, ticked while it is on.
enum DanmakuMaskMenu {
    @MainActor static func toggle(_ session: PlaybackSession) -> UIAction {
        UIAction(title: "人像防挡", image: UIImage(systemName: "person.and.background.dotted"),
                 state: session.settings.danmaku.avoidPeople ? .on : .off) { _ in
            session.setDanmaku { $0.avoidPeople.toggle() }
        }
    }
}

/// 人像防挡 in 设置's 弹幕 group.
struct DanmakuMaskSettingsRow: View {
    var body: some View {
        @Bindable var store = SettingsStore.shared
        SwitchRow(title: "人像防挡", isOn: $store.danmaku.avoidPeople)
            .accessibilityIdentifier("settings.danmakuMask")
    }
}
