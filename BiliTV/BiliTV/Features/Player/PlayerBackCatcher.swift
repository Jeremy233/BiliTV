import SwiftUI
import UIKit

/// Takes Back (the Menu press) for a cover of the player while `isActive`, before the focused
/// control sees it, and calls `action` instead.
///
/// System glass buttons (`.primaryAction()`, `.buttonStyle(.glass)`) and menus are UIKit underneath:
/// Back pressed on one of them skips SwiftUI's `onExitCommand` and dismisses the cover they are in,
/// without the player's fade and without what Back means there (播放结束 leaves the player; the
/// "接下来播放" card is turned down). This recognizer sits on the view of the view controller it is
/// in and takes only presses whose focus is in that view: a menu or a sheet opened over it keeps its
/// own Back. (The live room has the same need: `LiveBackCatcher`.)
struct PlayerBackCatcher: UIViewRepresentable {
    var isActive = true
    var action: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var action: () -> Void = {}
        let recognizer = UITapGestureRecognizer()

        override init() {
            super.init()
            recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            recognizer.addTarget(self, action: #selector(fire))
            recognizer.delegate = self
        }

        @objc private func fire() { action() }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard let root = recognizer.view, let item = UIFocusSystem.focusSystem(for: root)?.focusedItem as? UIView else { return true }
            return item.isDescendant(of: root)
        }
    }

    /// Hangs the recognizer on the view of the view controller it is in, once it is in a window.
    final class Anchor: UIView {
        var recognizer: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let recognizer else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let next = responder, !(next is UIViewController) { responder = next.next }
            ((responder as? UIViewController)?.view ?? superview)?.addGestureRecognizer(recognizer)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.recognizer = context.coordinator.recognizer
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        context.coordinator.action = action
        context.coordinator.recognizer.isEnabled = isActive
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: Coordinator) {
        coordinator.recognizer.view?.removeGestureRecognizer(coordinator.recognizer)
    }
}
