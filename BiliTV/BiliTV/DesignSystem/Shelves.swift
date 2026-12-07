import SwiftUI

/// Title of a shelf or a grid section, with an optional quiet note after it ("8 个新视频").
struct SectionHeader: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(title).font(Theme.Typography.section)
            if let note { Text(note).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.tertiaryText) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled horizontal row of lockups that scrolls edge to edge.
///
///     Shelf("关注更新", name: "following", note: "8 个新视频", items: cards, onShowAll: { tab = .following }) { card in
///         VideoLockup(model: LockupModel(card)) { player.play(.video(card)) }
///     }
///
/// Place shelves in a `ScreenScroll` without horizontal padding: the shelf insets its own
/// title and content by the safe area, so lockups can scroll under the screen edge.
struct Shelf<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    let title: String
    /// Short ASCII name for the accessibility identifier `shelf.<name>`.
    let name: String
    var note: String? = nil
    let items: Data
    /// Adds a trailing "全部" item that calls this.
    var onShowAll: (() -> Void)? = nil
    /// Height of the trailing "全部" item; match the artwork height of the row.
    var showAllHeight: CGFloat = (Theme.Metrics.columnWidth(4) * 9 / 16).rounded()
    /// The picture an item shows, at the size its lockup asks for. Given, the row is lazy and every
    /// picture of it loads as the row appears (see `body`).
    var prefetch: ((Data.Element) -> URL?)? = nil
    /// The size `prefetch` decodes to: the lockup's `maxPixel`.
    var prefetchPixels = 840
    @ViewBuilder let content: (Data.Element) -> Content

    init(_ title: String, name: String, note: String? = nil, items: Data, onShowAll: (() -> Void)? = nil,
         showAllHeight: CGFloat = (Theme.Metrics.columnWidth(4) * 9 / 16).rounded(),
         prefetch: ((Data.Element) -> URL?)? = nil, prefetchPixels: Int = 840,
         @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.title = title
        self.name = name
        self.note = note
        self.items = items
        self.onShowAll = onShowAll
        self.showAllHeight = showAllHeight
        self.prefetch = prefetch
        self.prefetchPixels = prefetchPixels
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title, note: note)
                .padding(.horizontal, Theme.Metrics.safeH)
            ScrollView(.horizontal) {
                // Every card alive on a page costs each move of focus (ARCHITECTURE, "Focus"): a lazy
                // row builds the few in view. Its pictures load as the row appears (`prefetch`), so a
                // card built as focus moves along shows its cover at once (`CoverArtwork` draws a
                // picture in memory in its first frame), not a grey box. Without `prefetch` a shelf of
                // a dozen or so is built whole, which loads its covers the same way.
                if prefetch == nil, items.count <= 24 {
                    HStack(alignment: .top, spacing: Theme.Metrics.gutter) { cells }
                        .padding(.horizontal, Theme.Metrics.safeH)
                        .padding(.vertical, 30)
                } else {
                    LazyHStack(alignment: .top, spacing: Theme.Metrics.gutter) { cells }
                        .padding(.horizontal, Theme.Metrics.safeH)
                        .padding(.vertical, 30)
                }
            }
            .scrollClipDisabled()
            .padding(.vertical, -30)
        }
        .focusSection()
        .task(id: prefetchURLs) { ImagePipeline.shared.prefetch(prefetchURLs, maxPixel: prefetchPixels) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shelf.\(name)")
    }

    private var prefetchURLs: [URL] { prefetch.map { items.compactMap($0) } ?? [] }

    @ViewBuilder private var cells: some View {
        ForEach(items) { content($0) }
        if let onShowAll {
            Button(action: onShowAll) {
                Label("全部", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon)
                    .font(.callout)
                    .frame(width: 220, height: showAllHeight)
            }
        }
    }
}

/// What goes under a grid while its next page loads. A view of its own reads the flag: it turns on
/// in the middle of a scroll, and read by the view that owns the grid it built the whole grid again.
///
///     LoadingMoreRow(isLoading: { feed.isLoadingMore }) { GridSkeleton(rows: 1) }
struct LoadingMoreRow<Placeholder: View>: View {
    let isLoading: () -> Bool
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        if isLoading() { placeholder() }
    }
}

/// A lazy grid of lockups with 4, 5 or 6 columns.
///
///     LockupGrid(items: feed.cards) { card in
///         VideoLockup(model: LockupModel(card)) { player.play(.video(card)) }
///             .onAppear { Task { await feed.loadMore(after: card) } }
///     }
///
/// Place it in a `ScreenScroll` with `Theme.Metrics.safeH` horizontal padding.
struct LockupGrid<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    let items: Data
    var columns: Int = 4
    /// Called when one of the last two rows appears. Use it to load the next page.
    var onNearEnd: (() -> Void)? = nil
    /// The cover an item shows, at the size its lockup asks for. When given, the covers of the two
    /// rows after one that appears load ahead, so rows scroll in with their pictures already there.
    var prefetch: ((Data.Element) -> URL?)? = nil
    /// The size `prefetch` decodes to: the lockup's `RemoteImage.maxPixel`.
    var prefetchPixels = 840
    @ViewBuilder let content: (Data.Element) -> Content

    var body: some View {
        let width = Theme.Metrics.columnWidth(columns)
        let all = Array(items)
        let tail = Set(all.suffix(columns * 2).map(\.id))
        let index = prefetch == nil ? [:] : Dictionary(all.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: Theme.Metrics.gutter, alignment: .top), count: columns),
                  alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(items) { item in
                content(item)
                    .onAppear {
                        if tail.contains(item.id) { onNearEnd?() }
                        // Once per row, from its first cell: every cell of a row asked for nearly the
                        // same two rows.
                        if let prefetch, let i = index[item.id], i % columns == 0 {
                            let ahead = all[min(i + columns, all.count)..<min(i + columns * 3, all.count)].compactMap(prefetch)
                            ImagePipeline.shared.prefetch(ahead, maxPixel: prefetchPixels)
                        }
                    }
            }
        }
        .focusSection()
    }
}
