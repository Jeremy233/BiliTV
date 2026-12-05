import SwiftUI

/// What `RootView` presents full screen for a `PlayRequest`: the right player for its kind.
struct PlayerHost: View {
    let request: PlayRequest

    var body: some View {
        Group {
            switch request.kind {
            case .video, .episode:
                PlaybackScreen(request: request)
            case let .live(roomID):
                LiveRoomScreen(roomID: roomID)
            }
        }
        .background(CoveredPageFence())
    }
}

/// While the player is up, the page it was opened from takes no focus and VoiceOver does not read it.
/// The player's background is clear, so it can fade in over the page, and the page stays in the
/// window: its lockups could take focus. Down from the info panel's tab row found one of 首页's below
/// it, focus went under the player, and the panel closed.
private struct CoveredPageFence: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Fence { Fence() }
    func updateUIViewController(_ fence: Fence, context: Context) {}

    final class Fence: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setPage(enabled: false)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // A cover over the player (a comment's replies, the login) leaves the page as it is; only
            // the player going away gives it back.
            var root: UIViewController = self
            while let parent = root.parent { root = parent }
            if root.isBeingDismissed { setPage(enabled: true) }
        }

        private func setPage(enabled: Bool) {
            guard let page = presentingViewController?.view else { return }
            page.isUserInteractionEnabled = enabled
            page.accessibilityElementsHidden = !enabled
        }
    }
}
