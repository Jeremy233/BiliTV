import SwiftUI

/// Title of a shelf or a grid section, with an optional quiet note after it ("8 个新视频").
struct SectionHeader: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(title).font(.headline)
            if let note { Text(note).font(.caption).foregroundStyle(.tertiary) }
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
    @ViewBuilder let content: (Data.Element) -> Content

    init(_ title: String, name: String, note: String? = nil, items: Data, onShowAll: (() -> Void)? = nil,
         showAllHeight: CGFloat = (Theme.Metrics.columnWidth(4) * 9 / 16).rounded(),
         @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.title = title
        self.name = name
        self.note = note
        self.items = items
        self.onShowAll = onShowAll
        self.showAllHeight = showAllHeight
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title, note: note)
                .padding(.horizontal, Theme.Metrics.safeH)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.Metrics.gutter) {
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
                .padding(.horizontal, Theme.Metrics.safeH)
                // Room for the focused lockup to lift and for its glow.
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
            .padding(.vertical, -30)
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shelf.\(name)")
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
    @ViewBuilder let content: (Data.Element) -> Content

    var body: some View {
        let width = Theme.Metrics.columnWidth(columns)
        let tail = Set(items.suffix(columns * 2).map(\.id))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: Theme.Metrics.gutter, alignment: .top), count: columns),
                  alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            ForEach(items) { item in
                content(item)
                    .onAppear { if tail.contains(item.id) { onNearEnd?() } }
            }
        }
        .focusSection()
    }
}
