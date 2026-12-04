import SwiftUI
import UIKit

/// 人像防挡 in the player's 弹幕 menu: a switch of its own under 显示弹幕.
enum DanmakuMaskMenu {
    @MainActor static func section(_ session: PlaybackSession) -> UIMenu {
        let toggle = UIAction(title: "人像防挡", image: UIImage(systemName: "person.and.background.dotted"),
                              state: session.settings.danmaku.avoidPeople ? .on : .off) { _ in
            session.setDanmaku { $0.avoidPeople.toggle() }
        }
        return UIMenu(title: "", options: .displayInline, children: [toggle])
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
