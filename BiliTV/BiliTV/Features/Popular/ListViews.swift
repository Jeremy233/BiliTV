import SwiftUI
import BiliKit

// Shared by 动态, 热门 and 分区: a list's states around its content, and a grid of videos.

/// What a list shows besides its items (SPEC 5.3): skeletons in the shape of what is coming while
/// the first page loads, one line and 刷新 when there is nothing, the reason and its code with 重试
/// when loading failed, and the login prompt when the list needs an account.
struct ListStateView<Item: Identifiable, Token, Content: View>: View {
    let list: PagedList<Item, Token>
    let emptyTitle: String
    var emptyMessage: String? = nil
    var loginMessage = "扫码登录后，这里会显示你的内容。"
    var skeletonColumns = 4
    var skeletonAspect: CGFloat = 9 / 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !list.items.isEmpty {
            content()
        } else {
            Group {
                switch list.phase {
                case .idle, .loading:
                    GridSkeleton(columns: skeletonColumns, aspect: skeletonAspect)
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
        }
    }
}

/// A four-column grid of videos. Select and Play/Pause play the focused one, with the videos after
/// it queued; holding Select opens the video menu. Each lockup binds `focus` to its bvid.
struct VideoGrid<Item: Identifiable>: View {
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
struct ScreenTitle: View {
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

extension View {
    /// The prototype's top edge: once the content has scrolled up, a shade fades in along the top
    /// of the screen, so a row cut by the edge reads as passing under it. Put it on the
    /// `ScreenScroll`, and `tracksScroll` on its content.
    func topEdgeShade(_ isVisible: Bool) -> some View {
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
    func tracksScroll(_ scrolled: Binding<Bool>) -> some View {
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
    func settledTask(_ action: @escaping () async -> Void) -> some View {
        task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await action()
        }
    }
}
