import SwiftUI
import UIKit

/// Catches Back (the Menu press) over the whole live room while `isActive`, before any control sees
/// it, and calls `action` instead.
///
/// The room's controls are system glass buttons and system menus, which are UIKit underneath: Back
/// pressed on one of them skips SwiftUI's `onExitCommand` and reaches the cover, which closes the
/// room. While the controls are up, Back must only hide them (SPEC 5.1), so this recognizer, on the
/// root of the room's view tree, takes the press first. Keep it inactive whenever Back belongs to
/// someone else: an open menu, the login sheet, and the controls being hidden.
struct LiveBackCatcher: UIViewRepresentable {
    var isActive: Bool
    var action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void = {}
        let recognizer = UITapGestureRecognizer()

        override init() {
            super.init()
            recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            recognizer.addTarget(self, action: #selector(fire))
        }

        @objc private func fire() { action() }
    }

    /// Puts the recognizer on the top of the view tree it is in: every control of the room is below.
    final class Anchor: UIView {
        var recognizer: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let recognizer else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            guard window != nil else { return }
            var root: UIView = self
            while let parent = root.superview, !(parent is UIWindow) { root = parent }
            root.addGestureRecognizer(recognizer)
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
