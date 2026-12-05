import SwiftUI

/// The row of a page's controls (SPEC 3.6), under the sidebar pill: a segmented control on the left;
/// filters, sort and the page's actions on the right, on one line. Every top-level page with controls
/// uses it, so they are always in the same place. Put it first in the page's `ScreenScroll`.
///
///     ControlBar {
///         GlassSegmented(selection: $section, choices: sections)
///     } trailing: {
///         FilterMenuButton(title: "排序", selection: $order, choices: orders)
///         Button("播放全部", systemImage: "play.fill", action: playAll).primaryAction()
///     }
struct ControlBar<Leading: View, Trailing: View>: View {
    private let leading: Leading
    private let trailing: Trailing

    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            leading
            Spacer(minLength: 40)
            // The controls are measured first: when the bar is full the leading side gives way, not
            // a menu's label (番剧's index cut "年份：全部" to "年份：全").
            HStack(spacing: 20) { trailing }
                .layoutPriority(1)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, Theme.Metrics.controlBarTop)
        .focusSection()
    }
}

extension ControlBar where Leading == EmptyView {
    /// Only actions on the right.
    init(@ViewBuilder trailing: () -> Trailing) {
        self.init(leading: { EmptyView() }, trailing: trailing)
    }
}

extension ControlBar where Trailing == EmptyView {
    /// Only a segmented control on the left.
    init(@ViewBuilder leading: () -> Leading) {
        self.init(leading: leading, trailing: { EmptyView() })
    }
}
