import SwiftUI
import BiliKit

/// The whole synopsis with the staff and the cast (SPEC 6.12). It takes the season page's place in
/// the page's own light (`SeasonScreen` fades the page out under it). Back closes it.
struct PGCSynopsisSheet: View {
    let season: PGCSeason
    /// False while it closes: it no longer takes focus.
    let isActive: Bool
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 0) {
                Text(season.title)
                    .font(Theme.Typography.heroTitle)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(2)
                PGCSeasonFacts(season: season)
                    .padding(.top, 16)
                Text(season.synopsis)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineSpacing(10)
                    .lineLimit(16)
                    .padding(.top, 44)
            }
            .frame(width: 1000, alignment: .leading)
            // Something has to hold focus, or the remote has nothing to act on.
            .focusable(isActive)
            .focusEffectDisabled()
            VStack(alignment: .leading, spacing: 56) {
                credits("制作", season.staff)
                credits(season.channel == .anime || season.channel == .guochuang ? "声优" : "演员", season.cast)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The page's own margins: the text block opens out where the page's was.
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("season.synopsisSheet")
    }

    /// "导演  星川 遥": the role in the secondary colour, the name in the primary one.
    @ViewBuilder private func credits(_ title: String, _ text: String) -> some View {
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(Theme.Typography.section)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .padding(.bottom, 6)
                ForEach(Array(lines.prefix(9).enumerated()), id: \.offset) { _, line in
                    let parts = line.split(separator: "：", maxSplits: 1).map(String.init)
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        if parts.count == 2 {
                            Text(parts[0]).foregroundStyle(Theme.Palette.secondaryText).frame(width: 180, alignment: .leading)
                            Text(parts[1]).foregroundStyle(Theme.Palette.primaryText)
                        } else {
                            Text(line).foregroundStyle(Theme.Palette.primaryText)
                        }
                    }
                    .font(.body)
                    .lineLimit(1)
                }
            }
        }
    }
}
