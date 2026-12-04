import SwiftUI
import UIKit

/// Takes Back (the Menu press) for a full-screen cover while `isActive`, before the focused control
/// sees it, and calls `action` instead (SPEC 4: Back goes up one level at a time).
///
/// System glass buttons (`.primaryAction()`, `.buttonStyle(.glass)`) and menus are UIKit underneath:
/// Back pressed on one of them skips SwiftUI's `onExitCommand` and dismisses the cover it is in. Where
/// Back must mean something else there (the live room's controls hide first; 播放结束 leaves the player
/// with its fade; the "接下来播放" card is turned down), put this behind the cover's content. It sits on
/// the view of the view controller it is in and takes only presses whose focus is in that view: a menu
/// or a sheet presented over it keeps Back to close itself. Keep it inactive whenever Back belongs to
/// someone else, such as a login sheet.
///
///     .background(BackCatcher(isActive: controlsShown, action: hideControls))
struct BackCatcher: UIViewRepresentable {
    var isActive: Bool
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

        /// Only Back pressed in the cover: on a view of it, or on a focus item SwiftUI draws in it. The
        /// items of an open menu are views outside it.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard let root = recognizer.view, let item = UIFocusSystem.focusSystem(for: root)?.focusedItem else { return true }
            guard let view = item as? UIView else { return true }
            return view.isDescendant(of: root)
        }
    }

    /// Puts the recognizer on the view of the view controller it is in: the cover, without the menus
    /// it presents.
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
