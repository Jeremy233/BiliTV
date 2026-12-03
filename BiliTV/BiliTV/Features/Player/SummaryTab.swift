import SwiftUI
import BiliKit

/// AI 总结: the summary on the left, the outline with its time points on the right. Select jumps
/// there. Shown only when the video has a summary (it needs login).
struct SummaryTab: View {
    let session: PlaybackSession

    var body: some View {
        PanelCard {
            if let summary = session.summary { content(summary) }
        }
    }

    private func content(_ summary: AISummary) -> some View {
            HStack(alignment: .top, spacing: 60) {
                VStack(alignment: .leading, spacing: 16) {
                    Label("AI 总结", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(summary.summary)
                        .font(.body)
                        .lineSpacing(8)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .frame(width: 600, alignment: .leading)
                .focusable()
                .accessibilityIdentifier("player.summary")
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(summary.outline.enumerated()), id: \.offset) { _, section in
                            OutlineRow(start: section.start, text: section.title, isSection: true) { session.seek(to: Double(section.start)) }
                            ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                                OutlineRow(start: point.start, text: point.text, isSection: false) { session.seek(to: Double(point.start)) }
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                .focusSection()
            }
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.top, 44)
    }
}

private struct OutlineRow: View {
    let start: Int
    let text: String
    let isSection: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                TimeMark(seconds: start)
                Text(text)
                    .font(isSection ? .body.weight(.semibold) : .callout)
                    .foregroundStyle(isSection ? .white : .white.opacity(0.82))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .buttonStyle(PanelCardStyle(cornerRadius: 24, focusedScale: 1.015))
        .padding(.leading, isSection ? 0 : 36)
        .accessibilityIdentifier("player.summary.\(start)")
    }
}
