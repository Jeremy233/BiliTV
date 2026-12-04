import SwiftUI
import BiliKit

// Shared by 动态, 热门 and 分区: a list's states around its content, and a grid of videos.

/// What a list shows besides its items (SPEC 5.3): skeletons in the shape of what is coming while
/// the first page loads, one line and 刷新 when there is nothing, the reason and its code with 重试
/// when loading failed, and the login prompt when the list needs an account.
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

    var body: some View {
        if !list.items.isEmpty {
            content()
        } else {
            Group {
                switch list.phase {
                case .idle, .loading:
                    DiscoverLoadingGrid(shape: skeleton, holdsFocus: holdsFocusWhileLoading)
                case .loaded:
                    // EmptyStateView has no action; SPEC 5.3 asks for one.
                    ContentUnavailableView {
                        Label(emptyTitle, systemImage: "tray")
                    } description: {
                        if let emptyMessage { Text(emptyMessage) }
                    } actions: {
                        Button("刷新") { Task { await list.reload() } }
                    }
                    .frame(maxWidth: .infinity, minHeight: 420)
                case .needsLogin:
                    LoginRequiredView(message: loginMessage)
                case let .failed(failure):
                    ErrorStateView(message: failure.message) { Task { await list.reload() } }
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            // The state's button sits in the middle; a full-width section lets Down reach it from
            // any column above.
            .frame(maxWidth: .infinity)
            .focusSection()
        }
    }
}

/// The skeleton of a grid. On a pushed screen whose only content is the grid, it can hold focus
/// while it loads: with nothing focused, Menu does not leave a pushed screen, and a slow network
/// would trap the user.
struct DiscoverLoadingGrid: View {
    enum Shape { case videos, posters, avatars }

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
        case .videos: GridSkeleton()
        case .posters: GridSkeleton(columns: 6, aspect: 1.5)
        case .avatars: DiscoverAvatarSkeleton(columns: 6, rows: 2, size: 160, cellWidth: Theme.Metrics.columnWidth(6))
        }
    }
}

/// A four-column grid of videos. Select and Play/Pause play the focused one, with the videos after
/// it queued; holding Select opens the video menu. Each lockup binds `focus` to its bvid.
struct DiscoverVideoGrid<Item: Identifiable>: View {
    let items: [Item]
    let card: (Item) -> VideoCard
    var focus: FocusState<String?>.Binding
    var onNearEnd: (() -> Void)? = nil
    let model: (Item) -> LockupModel
    let play: (VideoCard, [VideoCard]) -> Void

    var body: some View {
        let cards = items.map(card)
        LockupGrid(items: items, onNearEnd: onNearEnd) { item in
            let video = card(item)
            VideoLockup(model: model(item)) { play(video, cards) }
                .videoContextMenu(video)
                .onPlayPauseCommand { play(video, cards) }
                .focused(focus, equals: video.bvid)
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

/// The title of a pushed screen, drawn as the first item of its scroll content (a navigation
/// title would let content pass under it), with an optional symbol before it and a note after.
struct DiscoverScreenTitle: View {
    let title: String
    var systemImage: String? = nil
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            if let systemImage { Image(systemName: systemImage).font(.title3).foregroundStyle(.secondary) }
            Text(title).font(.title2.weight(.semibold))
            if let note { Text(note).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String {
    var discoverNonEmpty: String? { isEmpty ? nil : self }

    /// With a space between digits and Chinese characters ("8分钟前" → "8 分钟前"), the way the rest
    /// of the interface sets numbers.
    var discoverSpacedNumbers: String {
        replacing(#/(\d)(\p{Han})/#) { "\($0.1) \($0.2)" }
            .replacing(#/(\p{Han})(\d)/#) { "\($0.1) \($0.2)" }
    }
}

/// An image URL with Bilibili's resize suffix, so a list asks for what it shows. `mock://` art
/// ignores the suffix.
func discoverSizedImage(_ url: URL?, _ width: Int, _ height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}

extension View {
    /// The prototype's top edge: once the content has scrolled up, a shade fades in along the top
    /// of the screen, so a row cut by the edge reads as passing under it. Put it on the
    /// `ScreenScroll`, and `discoverTracksScroll` on its content.
    func discoverTopEdgeShade(_ isVisible: Bool) -> some View {
        overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.9), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 190)
                .opacity(isVisible ? 1 : 0)
                .animation(.easeOut(duration: 0.5), value: isVisible)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Sets `scrolled` while this view, a screen's scroll content, sits higher than where it rests.
    func discoverTracksScroll(_ scrolled: Binding<Bool>) -> some View {
        modifier(ScrollTracker(scrolled: scrolled))
    }
}

private struct ScrollTracker: ViewModifier {
    @Binding var scrolled: Bool
    @State private var rest: CGFloat?

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
            let resting = max(rest ?? top, top)
            rest = resting
            let isScrolled = top < resting - 24
            if isScrolled != scrolled { scrolled = isScrolled }
        }
    }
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
