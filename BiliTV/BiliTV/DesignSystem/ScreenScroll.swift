import SwiftUI

/// The root of every screen in a tab: a vertical scroll view whose content spans the screen.
///
///     ScreenScroll {
///         VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) { … }
///             .padding(.vertical, Theme.Metrics.safeV)
///     }
///     .ambientBackground()
///     .screenID("home")
///
/// tvOS keeps a tab's content clear of the sidebar by insetting it 160pt on the leading side. Only
/// content exactly as wide as the screen spills over that inset and reaches both edges, so this
/// gives its content that width; narrower or flexible content ends up shifted to the right.
/// Backgrounds and overlays are modifiers on the `ScreenScroll`: a view beside it in a stack is
/// inset again. The horizontal safe area is zero, so content brings its own `Theme.Metrics.safeH`.
struct ScreenScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .frame(width: Theme.Metrics.screenWidth, alignment: .leading)
        }
        // Lifted lockups and their glow reach past the scroll view's edges.
        .scrollClipDisabled()
    }
}
