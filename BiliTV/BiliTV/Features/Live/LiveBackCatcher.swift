import SwiftUI
import UIKit

/// Catches Back (the Menu press) on the live room's own controls while `isActive`, before the control
/// sees it, and calls `action` instead.
///
/// The room's controls are system glass buttons and system menus, which are UIKit underneath: Back
/// pressed on one of them skips SwiftUI's `onExitCommand` and reaches the cover, which closes the
/// room. While the controls are up, Back must only hide them (SPEC 5.1), so this recognizer, on the
/// view of the room's view controller, takes the press first. It takes it only from a view of the
/// room: an open menu is presented outside them and keeps Back to close itself. Keep it inactive
/// whenever Back belongs to someone else: the login sheet, and the controls being hidden.
struct LiveBackCatcher: UIViewRepresentable {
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

        /// Only Back pressed in the room: on a view of it, or on a focus item SwiftUI draws in it. The
        /// items of an open menu are views outside it.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard let root = recognizer.view, let item = UIFocusSystem.focusSystem(for: root)?.focusedItem else { return true }
            guard let view = item as? UIView else { return true }
            return view.isDescendant(of: root)
        }
    }

    /// Puts the recognizer on the view of the view controller it is in: the room, without the menus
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
