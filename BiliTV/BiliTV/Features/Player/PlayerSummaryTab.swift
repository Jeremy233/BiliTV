import SwiftUI
import BiliKit

/// AI 总结, a section of 简介 (SPEC 6.14): the summary, then the outline with its time points.
/// Select on a point jumps there. Shown only when the video has a summary (it needs login).
struct PlayerSummarySection: View {
    let summary: AISummary
    let seek: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "AI 总结")
            Text(summary.summary)
                .font(.body)
                .lineSpacing(8)
                .foregroundStyle(Theme.Palette.primaryText)
                .frame(maxWidth: PlayerPanelMetrics.readingWidth, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("player.summary")
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(summary.outline.enumerated()), id: \.offset) { _, section in
                    OutlineRow(start: section.start, text: section.title, isSection: true) { seek(section.start) }
                        .padding(.top, 12)
                    ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                        OutlineRow(start: point.start, text: point.text, isSection: false) { seek(point.start) }
                    }
                }
            }
            .focusSection()
        }
    }
}

/// One line of the outline: its time and its text. A section's title is semibold; its points sit
/// under it, indented.
private struct OutlineRow: View {
    let start: Int
    let text: String
    let isSection: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                PlayerTimeMark(seconds: start)
                Text(text)
                    .font(isSection ? .body.weight(.semibold) : .body)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .buttonStyle(PlayerPanelCardStyle(cornerRadius: 20, focusedScale: 1.01))
        // The time marks line up with the text above; the fill reaches out past them when focused.
        .padding(.leading, isSection ? -24 : 24)
        .accessibilityIdentifier("player.summary.\(start)")
    }
}
