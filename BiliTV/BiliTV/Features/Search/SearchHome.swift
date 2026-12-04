import SwiftUI

/// What search shows before anything is typed: 热搜 on the left, ranked 1 to 10 in two columns,
/// and 搜索历史 on the right. Selecting a word searches for it.
struct SearchHome: View {
    let trending: SearchPagedList<SearchTrendingWord, Int>
    let history: SearchHistory
    let onPick: (String) -> Void

    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: "热搜")
                trendingList
            }
            .frame(width: 1060, alignment: .topLeading)
            .focusSection()

            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: "搜索历史")
                historyList
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .focusSection()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 44)
        // Down from the keyboard goes to 热搜 #1, not to whatever sits highest (the 清除 button).
        .defaultFocus($focused, entryPoint, priority: .userInitiated)
    }

    private var entryPoint: String? {
        if !trending.items.isEmpty { return "search.trending.0" }
        return history.words.isEmpty ? nil : "search.history.0"
    }

    @ViewBuilder private var trendingList: some View {
        switch trending.phase {
        case .idle, .loading:
            columns(of: Array(0..<10)) { _ in SearchTrendingRowSkeleton() }
        case .failed(let message):
            ErrorStateView(message: message) { Task { await trending.reload() } }
                .frame(maxWidth: .infinity, minHeight: 0)
        case .loaded where trending.items.isEmpty:
            Text("暂时没有热搜").font(.callout).foregroundStyle(.tertiary).padding(.vertical, 24)
        case .loaded:
            columns(of: Array(trending.items.prefix(10).enumerated())) { index, word in
                Button { onPick(word.keyword) } label: { SearchTrendingRow(word: word) }
                    .focused($focused, equals: "search.trending.\(index)")
                    .accessibilityIdentifier("search.trending.\(index)")
            }
        }
    }

    /// Two columns read top to bottom, so the ranks run down the left column first.
    private func columns<Item, Row: View>(of items: [Item], @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        let half = (items.count + 1) / 2
        let halves = [Array(items.prefix(half)), Array(items.dropFirst(half))]
        return HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
            ForEach(0..<2, id: \.self) { column in
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(halves[column].indices, id: \.self) { row(halves[column][$0]) }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder private var historyList: some View {
        if history.words.isEmpty {
            Text("搜索过的内容会出现在这里")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(.vertical, 24)
        } else {
            VStack(alignment: .leading, spacing: 40) {
                SearchFlowLayout(spacing: 20, lineSpacing: 22) {
                    ForEach(Array(history.words.enumerated()), id: \.element) { index, word in
                        Button(word) { onPick(word) }
                            .lineLimit(1)
                            .focused($focused, equals: "search.history.\(index)")
                            .accessibilityIdentifier("search.history.\(index)")
                    }
                }
                // Last: clearing is rare and should not be the first thing focus reaches.
                Button {
                    history.clear()
                    ToastCenter.shared.show("已清除搜索历史")
                } label: {
                    Label("清除搜索历史", systemImage: "trash").font(.callout)
                }
                .accessibilityIdentifier("search.clearHistory")
            }
        }
    }
}

/// One 热搜 entry: rank, word, and the site's badge (热, 新, 首发, 直播).
private struct SearchTrendingRow: View {
    let word: SearchTrendingWord

    var body: some View {
        HStack(spacing: 18) {
            Group {
                if let rank = word.rank {
                    Text("\(rank)")
                        .foregroundStyle(rank <= 3 ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                } else {
                    Image(systemName: "pin.fill").foregroundStyle(.secondary)
                }
            }
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .frame(width: 58, alignment: .leading)

            Text(word.title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let mark = word.mark { SearchMarkChip(mark: mark) }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The small badge after a trending word. Neutral, except "直播", which is the accent like every live marker.
private struct SearchMarkChip: View {
    let mark: SearchTrendingWord.Mark

    var body: some View {
        Text(mark.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .foregroundStyle(mark == .live ? AnyShapeStyle(Theme.Palette.onAccent) : AnyShapeStyle(.secondary))
            .background {
                if mark == .live {
                    Capsule().fill(Theme.Palette.accent)
                } else {
                    Capsule().strokeBorder(.secondary, lineWidth: 1.5)
                }
            }
    }
}

/// Placeholder for a trending row while the list loads.
private struct SearchTrendingRowSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            RoundedRectangle(cornerRadius: 33, style: .continuous)
                .fill(Theme.Palette.placeholder)
                .frame(height: 66)
                .opacity(reduceMotion ? 1 : 0.725 + 0.275 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.9))
        }
        .accessibilityHidden(true)
    }
}

/// Lays views out left to right and wraps them onto new lines, like words in a paragraph.
private struct SearchFlowLayout: Layout {
    var spacing: CGFloat = 20
    var lineSpacing: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = proposal.width ?? .infinity
        let frames = frames(for: subviews, width: available)
        let used = frames.map(\.maxX).max() ?? 0
        // Never report an infinite width: asked for its ideal size, the flow is one line long.
        return CGSize(width: available.isFinite ? available : used, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
