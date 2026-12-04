import UIKit

/// The player's 弹幕 transport-bar menu: on/off plus the web player's settings as submenus.
/// Every change is applied live and saved; `changed` asks the player to rebuild the menu so
/// the check marks follow.
extension DanmakuController {
    func transportMenu(changed: @escaping @MainActor () -> Void) -> UIMenu {
        let s = settings
        func update(_ body: @escaping (inout DanmakuSettings) -> Void) -> (UIAction) -> Void {
            { [weak self] _ in
                guard let self else { return }
                var n = self.settings
                body(&n)
                self.apply(n)
                changed()
            }
        }
        func choice<V: Equatable>(_ title: String, _ icon: String, _ options: [V], _ current: V,
                                  _ label: (V) -> String, _ set: @escaping (inout DanmakuSettings, V) -> Void) -> UIMenu {
            UIMenu(title: title, image: UIImage(systemName: icon), children: options.map { v in
                UIAction(title: label(v), state: v == current ? .on : .off, handler: update { set(&$0, v) })
            })
        }

        let toggle = UIAction(title: s.enabled ? "关闭弹幕" : "开启弹幕",
                              image: UIImage(systemName: s.enabled ? "text.bubble.fill" : "text.bubble"),
                              handler: update { $0.enabled.toggle() })

        let types = UIMenu(title: "屏蔽类型", image: UIImage(systemName: "eye.slash"), children:
            DanmakuSettings.BlockType.allCases.map { t in
                UIAction(title: "屏蔽\(t.label)", state: s.isBlocked(t) ? .on : .off,
                         handler: update { $0.setBlocked(t, !$0.isBlocked(t)) })
            })
        let cloud = choice("智能云屏蔽", "cloud", DanmakuSettings.cloudLevelOptions, s.cloudLevel,
                           DanmakuSettings.cloudLabel) { $0.cloudLevel = $1 }
        let opacity = choice("不透明度", "circle.lefthalf.filled", DanmakuSettings.opacityOptions, s.opacity,
                             DanmakuSettings.percent) { $0.opacity = $1 }
        let areaOptions = UIMenu(title: "", options: .displayInline, children: DanmakuSettings.Area.allCases.map { a in
            UIAction(title: a.label, state: a == s.area ? .on : .off, handler: update { $0.area = a })
        })
        let overlap = UIAction(title: "防重叠", state: s.preventOverlap ? .on : .off,
                               handler: update { $0.preventOverlap.toggle() })
        let area = UIMenu(title: "显示区域", image: UIImage(systemName: "rectangle.tophalf.inset.filled"),
                          children: [areaOptions, UIMenu(title: "", options: .displayInline, children: [overlap])])
        let size = choice("字体大小", "textformat.size", DanmakuSettings.fontScaleOptions, s.fontScale,
                          DanmakuSettings.percent) { $0.fontScale = $1 }
        let speed = choice("弹幕速度", "gauge.with.dots.needle.67percent", DanmakuSettings.speedOptions, s.scrollDuration,
                           DanmakuSettings.speedLabel) { $0.scrollDuration = $1 }
        let density = choice("同屏数量", "square.stack.3d.up", DanmakuSettings.maxOnScreenOptions, s.maxOnScreen,
                             DanmakuSettings.countLabel) { $0.maxOnScreen = $1 }
        let outlines = UIMenu(title: "", options: .displayInline, children: DanmakuSettings.Outline.allCases.map { o in
            UIAction(title: o.label, state: o == s.outline ? .on : .off, handler: update { $0.outline = o })
        })
        let bold = UIAction(title: "粗体", state: s.bold ? .on : .off, handler: update { $0.bold.toggle() })
        let style = UIMenu(title: "描边与字体", image: UIImage(systemName: "bold"),
                           children: [outlines, UIMenu(title: "", options: .displayInline, children: [bold])])
        let reset = UIAction(title: "恢复默认", image: UIImage(systemName: "arrow.counterclockwise"),
                             handler: update { $0 = $0.resetToDefaults() })

        return UIMenu(title: "弹幕", image: UIImage(systemName: s.enabled ? "text.bubble.fill" : "text.bubble"), children: [
            UIMenu(title: "", options: .displayInline, children: [toggle]),
            UIMenu(title: "", options: .displayInline, children: [types, cloud]),
            UIMenu(title: "", options: .displayInline, children: [opacity, area, size, speed, density, style]),
            UIMenu(title: "", options: .displayInline, children: [reset]),
        ])
    }
}
