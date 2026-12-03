import SwiftUI

// Every screen designs four states besides "loaded": loading, empty, error, and login required.
// Loading uses skeletons in the shape of what is coming, never a lone spinner on a black screen.

/// Placeholder for one lockup while a row or grid loads.
struct SkeletonLockup: View {
    var width: CGFloat = Theme.Metrics.columnWidth(4)
    /// Height of the artwork divided by its width: 9/16 for video, 1.5 for posters.
    var aspect: CGFloat = 9 / 16

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The pulse is a function of the clock, not a repeat-forever animation started in onAppear:
        // that kind leaks into the views that replace the skeleton, and they then never show focus.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            VStack(alignment: .leading, spacing: 18) {
                RoundedRectangle(cornerRadius: Theme.Metrics.coverRadius, style: .continuous)
                    .fill(Theme.Palette.placeholder)
                    .frame(width: width, height: (width * aspect).rounded())
                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: width * 0.86, height: 26)
                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: width * 0.5, height: 22)
            }
            .opacity(reduceMotion ? 1 : Self.pulse(at: timeline.date))
        }
        .accessibilityHidden(true)
    }

    /// 1 → 0.45 → 1 every 1.8 seconds.
    private static func pulse(at date: Date) -> Double {
        0.725 + 0.275 * cos(date.timeIntervalSinceReferenceDate * .pi / 0.9)
    }
}

/// A shelf-shaped skeleton: a title and one row.
struct ShelfSkeleton: View {
    let title: String
    var columns = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(0..<columns, id: \.self) { _ in SkeletonLockup(width: Theme.Metrics.columnWidth(columns)) }
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

/// A grid-shaped skeleton.
struct GridSkeleton: View {
    var columns = 4
    var rows = 2
    var aspect: CGFloat = 9 / 16

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                    ForEach(0..<columns, id: \.self) { _ in SkeletonLockup(width: Theme.Metrics.columnWidth(columns), aspect: aspect) }
                }
            }
        }
    }
}

/// Nothing here yet.
struct EmptyStateView: View {
    let title: String
    var message: String? = nil
    var systemImage = "tray"

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        }
        .frame(maxWidth: .infinity, minHeight: 420)
    }
}

/// Something failed. Says what, and offers to try again.
struct ErrorStateView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("加载失败", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("重试", action: retry)
        }
        .frame(maxWidth: .infinity, minHeight: 420)
    }
}

/// This content needs an account. The button opens the QR login.
struct LoginRequiredView: View {
    var message = "扫码登录后，这里会显示你的内容。"

    @Environment(AccountStore.self) private var account: AccountStore?

    var body: some View {
        ContentUnavailableView {
            Label("需要登录", systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(message)
        } actions: {
            Button("扫码登录") { account?.requireLogin() }.primaryAction()
        }
        .frame(maxWidth: .infinity, minHeight: 420)
    }
}

/// A screen that is not built yet. Feature agents replace every use of this.
struct PlaceholderScreen: View {
    let title: String
    /// Screen name for the accessibility identifier `screen.<name>`. Nil inside the player, where
    /// the identifier is `player`.
    let name: String?
    var systemImage = "hammer"
    var note = "这个页面还在建设中。"

    var body: some View {
        if let name { content.screenID(name) } else { content }
    }

    private var content: some View {
        ScreenScroll {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(note)
            } actions: {
                // tvOS needs something focusable on screen, or Back cannot leave the page.
                Button("好") {}
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        }
        .ambientBackground(intensity: 0.2)
    }
}
