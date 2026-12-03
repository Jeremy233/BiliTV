import SwiftUI

// Accessibility identifiers are how the end-to-end tests find things (see "End-to-end tests" in
// docs/design/ARCHITECTURE.md). They are stable API: do not rename them without updating the tests.
//
//   screen.<name>     the root of a screen               (this file)
//   tab.<case>        a sidebar tab                      (RootView)
//   shelf.<name>      a Shelf                            (Shelf)
//   video.<bvid>      a video lockup                     (LockupModel)
//   season.<id>       a poster lockup                    (PosterModel)
//   user.<mid>        an avatar lockup, not live         (AvatarModel)
//   live.<roomid>     a live room lockup                 (AvatarModel, or LockupModel.identifier)
//   toast             the toast                          (ToastOverlay)
//   player            whatever PlayerHost presents       (RootView)
//   menu.<item>       an item of the video menu          (VideoMenu)
//
// Other controls a test needs get `<screen>.<control>`, for example `search.sort`.

extension View {
    /// Names a screen for end-to-end tests: `screen.<name>`. Put it on the screen's root view,
    /// which is a `ScreenScroll`. Pass `fullBleed: false` for a screen that is not: one the system
    /// lays out itself (a `Form`, a `.searchable` screen), or one shown in a full-screen cover.
    func screenID(_ name: String, fullBleed: Bool = true) -> some View {
        accessibilityElement(children: .contain)
            .accessibilityIdentifier("screen.\(name)")
            #if DEBUG
            .background { if fullBleed { ScreenLayoutCheck() } }
            #endif
    }
}

#if DEBUG
/// tvOS insets a tab's content to clear the sidebar unless the content is as wide as the screen
/// (see `ScreenScroll`). In debug builds a screen that does not span the screen carries a
/// `layout.inset` element, and the end-to-end tests fail on it (`BiliTVTestCase.waitFor`).
private struct ScreenLayoutCheck: View {
    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            if frame.minX > 1 || frame.maxX < Theme.Metrics.screenWidth - 1 {
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel("x \(Int(frame.minX)), width \(Int(frame.width))")
                    .accessibilityIdentifier("layout.inset")
            }
        }
    }
}
#endif
