import SwiftUI
import BiliKit

// Shared by 动态, 热门 and 分区: a list's states around its content, a grid of videos, the title of a
// pushed page, and the cross-fade between segments.

enum DiscoverLayout {
    /// Between the control bar and the content under it.
    static let belowControlBar: CGFloat = 48
    /// The id of the first view of a top-level page's scroll content, for `discoverScrollToTop`.
    static let topID = "discover.top"
}

/// Scrolls the page to its top, gliding, then calls `then`, which puts focus on the first item. Focus
/// cannot be put there at once: the lazy grids have let go of the lockups that scrolled far out of
/// view, and focus does not go to a view that is not there.
@MainActor func discoverScrollToTop(_ proxy: ScrollViewProxy, then: @escaping () -> Void) {
    withAnimation(Theme.Motion.glide, completionCriteria: .logicallyComplete) {
        proxy.scrollTo(DiscoverLayout.topID, anchor: .top)
    } completion: {
        then()
    }
}

/// Content that changes with `key` (a segment, an issue, a ranking): the old fades out as the new
/// fades in, in place, over 0.35 s. Nothing slides (SPEC 3.5).
struct DiscoverCrossFade<Key: Hashable, Content: View>: View {
    let key: Key
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            content()
                .id(key)
                .transition(.opacity)
        }
        .animation(Theme.Motion.fade, value: key)
    }
}

/// What a top-level page knows about where focus has been, written by its `FocusTracker`'s `onMove`.
/// The page never reads its focus state: a read in a view (its body, a modifier, a small view) runs the
/// body of the view that declares it again on every move, with every lockup on the page, and a read in
/// a closure is stale once no view reads it. Where focus is, is `tracker.current`. The observed parts
/// here change only now and then, and only the small modifiers below read them.
@MainActor @Observable
final class DiscoverFocusMemory {
    /// Per list (a segment, an issue, a ranking): the item focus was last on.
    @ObservationIgnored var last: [String: String] = [:]
    /// True while focus has not moved since it came into the page. If it came in before the content
    /// did, it waits on the control bar (the only thing there was to focus), and the page hands it
    /// to its first item when the content arrives; once the user has moved, the page leaves it alone.
    @ObservationIgnored var isWaiting = true
    /// Focus is on a lockup below the page's first row: Back takes it to the top first.
    private(set) var isBelowTheTop = false
    /// Counts the times focus left the content (up to the control bar, or out of the page), so where
    /// Down goes back in is worked out again from `last`.
    private(set) var exits = 0

    func setBelowTheTop(_ below: Bool) {
        if below != isBelowTheTop { isBelowTheTop = below }
    }

    func leftTheContent() { exits += 1 }
}

/// Back on a top-level page (SPEC 4, rule 3): while focus is below the page's first row, Back brings
/// it to the first item at the top (`toTop`, usually `discoverScrollToTop`). From the first row or the
/// control bar it goes on to the system, which opens the sidebar. (Left alone, the system scrolls to
/// the top but leaves focus on the control bar.)
struct DiscoverBackToTop: ViewModifier {
    let memory: DiscoverFocusMemory
    let toTop: () -> Void

    func body(content: Content) -> some View {
        content.onExitCommand(perform: memory.isBelowTheTop ? toTop : nil)
    }
}

/// Where focus goes when it comes into the content: into the page from the sidebar, or Down from the
/// control bar. `entry` is worked out again each time focus has left the content.
struct DiscoverDefaultFocus: ViewModifier {
    let memory: DiscoverFocusMemory
    let focus: FocusState<String?>.Binding
    let entry: () -> String?

    func body(content: Content) -> some View {
        let _ = memory.exits
        content.defaultFocus(focus, entry(), priority: .userInitiated)
    }
}

/// Reports the focus of a control that cannot carry `.reportsFocus()` inside it (the system's
/// segmented picker, the shared `FilterMenuButton`) to `.tracksFocus(_:in:)` put on this view. The
/// focus state is this small view's own and nothing else reads it, so a change of it redraws this
/// view and the control in it, never the page.
struct DiscoverFocusProbe<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @FocusState private var isFocused: Bool
    @Environment(\.focusReport) private var report

    var body: some View {
        content()
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in report?.changed(focused) }
    }
}

extension View {
    /// `.tracksFocus(_:in:)` when there is a tracker; nothing when there is none.
    @ViewBuilder func discoverTracksFocus(_ id: String, in tracker: FocusTracker<String>?) -> some View {
        if let tracker { tracksFocus(id, in: tracker) } else { self }
    }
}

/// What a list shows besides its items (SPEC 5.3): still skeletons in the shape of what is coming
/// while the first page loads, one line and 刷新 when there is nothing, the reason and its code with
/// 重试 when loading failed, and the login prompt when the list needs an account. Whatever replaces
/// what fades over 0.35 s (SPEC 3.5).
struct DiscoverListState<Item: Identifiable, Token, Content: View>: View {
    let list: DiscoverPagedList<Item, Token>
    let emptyTitle: String
    var emptyMessage: String? = nil
    var loginMessage = "扫码登录后，这里会显示你的内容。"
    /// The shape of what is coming.
    var skeleton = DiscoverLoadingGrid.Shape.videos
    /// For a pushed screen with nothing else to focus: see `DiscoverLoadingGrid`.
    var holdsFocusWhileLoading = false
    @ViewBuilder let content: () -> Content

    private enum Shown: Hashable { case items, loading, empty, login, failed }

    private var shown: Shown {
        if !list.items.isEmpty { return .items }
        switch list.phase {
        case .idle, .loading: return .loading
        case .loaded: return .empty
        case .needsLogin: return .login
        case .failed: return .failed
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            switch shown {
            case .items:
                content().transition(.opacity)
            case .loading:
                DiscoverLoadingGrid(shape: skeleton, holdsFocus: holdsFocusWhileLoading)
                    .padding(.horizontal, Theme.Metrics.safeH)
                    .transition(.opacity)
            case .empty:
                DiscoverStateFrame {
                    // EmptyStateView has no action; SPEC 5.3 asks for one.
                    ContentUnavailableView {
                        Label(emptyTitle, systemImage: "tray")
                    } description: {
                        if let emptyMessage { Text(emptyMessage) }
                    } actions: {
                        Button("刷新") { Task { await list.reload() } }
                    }
                }
            case .login:
                DiscoverStateFrame { LoginRequiredView(message: loginMessage) }
            case .failed:
                DiscoverStateFrame {
                    if case let .failed(failure) = list.phase {
                        ErrorStateView(message: failure.message) { Task { await list.reload() } }
                    }
                }
            }
        }
        .animation(Theme.Motion.fade, value: shown)
    }
}

/// Places an empty, failed or login state in the space below a page's controls: centred, and as
/// wide as the screen, so Down reaches its button from any column above.
struct DiscoverStateFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(maxWidth: .infinity, minHeight: 600)
            .focusSection()
            .transition(.opacity)
    }
}

/// The still skeleton of a grid: one row, so a page that is loading is no taller than the screen.
/// (A taller page scrolls when focus lands on its control bar, the only thing to focus while it
/// loads, and the bar would sit 60 pt too high until the user moved.) On a pushed screen whose only
/// content is the grid, it can hold focus while it loads: with nothing focused, Menu does not leave
/// a pushed screen, and a slow network would trap the user.
struct DiscoverLoadingGrid: View {
    /// `none` draws nothing: for a list under another skeleton that already fills the screen.
    enum Shape { case videos, posters, avatars, rankedVideos, rankedPosters, none }

    var shape = Shape.videos
    var holdsFocus = false

    var body: some View {
        if holdsFocus {
            // A control, because a plain view made `.focusable()` is not given focus here. It does
            // nothing and, being borderless, shows no focus effect.
            Button {} label: { skeleton }
                .buttonStyle(.borderless)
                .accessibilityLabel("正在加载")
        } else {
            skeleton
        }
    }

    @ViewBuilder private var skeleton: some View {
        switch shape {
        case .videos: GridSkeleton(rows: 1)
        case .posters: GridSkeleton(columns: 6, rows: 1, aspect: 1.5)
        case .avatars: DiscoverAvatarSkeleton(columns: 6, rows: 2, size: FollowingListScreen.avatarSize, cellWidth: Theme.Metrics.columnWidth(6))
        case .rankedVideos: RankedSkeleton(layout: .videos)
        case .rankedPosters: RankedSkeleton(layout: .posters)
        case .none: EmptyView()
        }
    }
}

/// Round placeholders, each with a bar for the name, in rows. SkeletonLockup only draws 16:9 and
/// 2:3 artwork. Still, like every skeleton (SPEC 3.5).
struct DiscoverAvatarSkeleton: View {
    var columns = 8
    var rows = 1
    var size: CGFloat = 150
    /// Width of one cell: an avatar lockup is 26pt wider than its avatar; a grid column may be wider.
    var cellWidth: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: Theme.Metrics.gutter) {
                    ForEach(0..<columns, id: \.self) { _ in
                        VStack(spacing: 22) {
                            Circle().fill(Theme.Palette.placeholder).frame(width: size, height: size)
                            RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: size * 0.62, height: 26)
                        }
                        .frame(width: cellWidth ?? size + 26)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A four-column grid of videos whose covers load two rows ahead. Select and Play/Pause play the
/// focused one, with the videos after it queued; holding Select opens the video menu. Each lockup
/// binds `focus` to its bvid and reports to `tracker` under it.
struct DiscoverVideoGrid<Item: Identifiable>: View {
    let items: [Item]
    let card: (Item) -> VideoCard
    var focus: FocusState<String?>.Binding
    var tracker: FocusTracker<String>? = nil
    var onNearEnd: (() -> Void)? = nil
    let model: (Item) -> LockupModel
    let play: (VideoCard, [VideoCard]) -> Void

    var body: some View {
        let cards = items.map(card)
        LockupGrid(items: items, onNearEnd: onNearEnd, prefetch: { model($0).coverURL }) { item in
            let video = card(item)
            VideoLockup(model: model(item)) { play(video, cards) }
                .videoContextMenu(video)
                .onPlayPauseCommand { play(video, cards) }
                .focused(focus, equals: video.bvid)
                .discoverTracksFocus(video.bvid, in: tracker)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

/// The name of a pushed page in the control bar's leading place (SPEC 3.6: a pushed page has no
/// sidebar pill to name it): `.title3` bold, 48 pt, with an optional quiet note after it.
///
///     ControlBar(leading: { DiscoverPageTitle(title: "关注列表", note: "共 128 位") })
struct DiscoverPageTitle: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(title)
                .font(Theme.Typography.pageTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(note)
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .transition(.opacity)
            }
        }
        // A note that arrives with the content ("共 128 位") fades in with it.
        .animation(Theme.Motion.fade, value: note)
    }
}

extension String {
    var discoverNonEmpty: String? { isEmpty ? nil : self }

    /// With a space between digits and Chinese characters ("8分钟前" → "8 分钟前"), the way the rest
    /// of the interface sets numbers.
    @MainActor var discoverSpacedNumbers: String {
        replacing(DiscoverPatterns.digitThenHan) { "\($0.1) \($0.2)" }
            .replacing(DiscoverPatterns.hanThenDigit) { "\($0.1) \($0.2)" }
    }
}

/// Made once: a regex literal is parsed and compiled every time it is evaluated, and these run for
/// every cell of a list.
@MainActor enum DiscoverPatterns {
    static let digitThenHan = #/(\d)(\p{Han})/#
    static let hanThenDigit = #/(\p{Han})(\d)/#
    /// "第12话 归途": the number, the counter, the name.
    static let episodeTitle = #/^\s*第\s*([0-9.]+)\s*([话集期])\s*[:：·-]?\s*(.*)$/#
}

/// An image URL with Bilibili's resize suffix, so a list asks for what it shows. `mock://` art
/// ignores the suffix.
func discoverSizedImage(_ url: URL?, _ width: Int, _ height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}

extension View {
    /// A `.task` that starts once the view has stayed on screen for a moment, so a segment passed
    /// over while focus runs along a picker does not start loading.
    func discoverSettledTask(_ action: @escaping () async -> Void) -> some View {
        discoverSettledTask(id: 0, action)
    }

    /// `discoverSettledTask` that starts again whenever `id` changes.
    func discoverSettledTask<ID: Equatable>(id: ID, _ action: @escaping () async -> Void) -> some View {
        task(id: id) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await action()
        }
    }
}
