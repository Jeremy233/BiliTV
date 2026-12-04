import SwiftUI
import BiliKit

/// AI 总结 under the hero, as the player's 简介 has it (SPEC 6.14): the summary on the left, the
/// outline on the right, one button a section with its time and its points; Select plays from
/// there. Shown only when the service has a summary for the video, which needs an account.
struct VideoDetailSummary: View {
    let summary: AISummary
    let focus: FocusState<VideoDetailFocus?>.Binding
    let play: (_ seconds: Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "AI 总结")
            HStack(alignment: .top, spacing: 80) {
                Text(summary.summary)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineSpacing(6)
                    .frame(width: 720, alignment: .leading)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(summary.outline.enumerated()), id: \.offset) { index, section in
                        Button { play(section.start) } label: { VideoDetailOutlineLabel(section: section) }
                            .focused(focus, equals: .summary(index))
                            .accessibilityIdentifier("videoDetail.summary.\(index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The whole width, so Down from 播放 on the left comes into the outline on the right.
            .focusSection()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videoDetail.summary")
    }
}

/// One section of the outline: its time and title, its points on a second line. Inside a system
/// button, so the colours are hierarchical and follow the button into its focused look.
private struct VideoDetailOutlineLabel: View {
    let section: AISummary.Section

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(BiliFormat.duration(section.start))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(section.title).lineLimit(1)
                if !section.points.isEmpty {
                    Text(section.points.map(\.text).joined(separator: " · "))
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
