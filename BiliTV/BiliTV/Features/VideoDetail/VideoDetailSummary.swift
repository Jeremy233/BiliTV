import SwiftUI
import BiliKit

/// AI 总结 under the hero, as the player's 简介 has it (SPEC 6.14): the summary, then the outline,
/// one button a section with its time and its points; Select plays from there. The outline starts
/// at the left edge, under 播放, so Down from the hero reaches it. Shown only when the service has
/// a summary for the video, which needs an account.
struct VideoDetailSummary: View {
    let summary: AISummary
    let focus: FocusState<VideoDetailFocus?>.Binding
    let tracker: FocusTracker<VideoDetailFocus>
    let play: (_ seconds: Int) -> Void

    private static let columns = 3

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "AI 总结")
            Text(summary.summary)
                .font(.body)
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineSpacing(6)
                .lineLimit(4)
                .frame(maxWidth: 1400, alignment: .leading)
            // Built whole, not lazy: the outline starts below the screen under the hero, and Down from
            // 播放 found no card of a lazy grid there and went on to the next row.
            Grid(alignment: .topLeading, horizontalSpacing: Theme.Metrics.gutter, verticalSpacing: 24) {
                ForEach(Array(stride(from: 0, to: summary.outline.count, by: Self.columns)), id: \.self) { start in
                    GridRow {
                        ForEach(start..<min(start + Self.columns, summary.outline.count), id: \.self) { index in
                            Button { play(summary.outline[index].start) } label: {
                                VideoDetailOutlineLabel(section: summary.outline[index]).reportsFocus()
                            }
                            .frame(maxWidth: .infinity)
                            .focused(focus, equals: .summary(index))
                            .tracksFocus(.summary(index), in: tracker)
                            .accessibilityIdentifier("videoDetail.summary.\(index)")
                        }
                    }
                }
            }
            .padding(.top, 8)
            .focusSection()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videoDetail.summary")
    }
}

/// One section of the outline: its time and title, its points under them. Inside a system button,
/// so the colours are hierarchical and follow the button into its focused look.
private struct VideoDetailOutlineLabel: View {
    let section: AISummary.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(BiliFormat.duration(section.start))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(section.title).lineLimit(1)
            }
            if !section.points.isEmpty {
                Text(section.points.map(\.text).joined(separator: " · "))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
