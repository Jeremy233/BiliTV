import SwiftUI
import BiliKit

/// The whole synopsis with the staff and the cast (SPEC 6.12), full screen in the season's own light.
/// Its background is the ambient light itself, opaque, so nothing of the page shows through behind
/// the text. Back closes it.
struct PGCSynopsisSheet: View {
    let season: PGCSeason

    @Environment(\.dismiss) private var dismiss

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
            .focusable()
            .focusEffectDisabled()
            VStack(alignment: .leading, spacing: 56) {
                credits("制作", season.staff)
                credits(season.channel == .anime || season.channel == .guochuang ? "声优" : "演员", season.cast)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The cover's safe area gives the page's own side margin: the text starts where the page's did.
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ambientBackground(intensity: 0.62)
        .onExitCommand { dismiss() }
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
