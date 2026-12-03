import SwiftUI

/// The uploader's banner behind the header: blurred, darkened toward the text, and faded out at the
/// bottom into the page's ambient light. It reaches up to the top edge of the screen.
struct BannerBackdrop: View {
    let url: URL?
    /// The banner's colour, once it has loaded.
    var onTint: (Color) -> Void = { _ in }

    private static let height: CGFloat = 720

    var body: some View {
        RemoteImage(url: url, maxPixel: 960) { onTint($0.tint) }
            .frame(width: Theme.Metrics.screenWidth, height: Self.height)
            .blur(radius: 28, opaque: true)
            .overlay {
                // Text sits on the left: darker there, and darker toward the bottom.
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            // The scroll content starts below the 60pt top safe area.
            .offset(y: -Theme.Metrics.safeV)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The pulsing dot of the "直播中" button. Driven by the clock, never by a repeat-forever animation.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 1 : 0.5 + 0.5 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.8)
            Circle()
                .fill(Theme.Palette.accent)
                .frame(width: 14, height: 14)
                .shadow(color: Theme.Palette.accent.opacity(0.4 + 0.5 * phase), radius: 4 + 6 * phase)
        }
    }
}

/// The header while the profile loads: the avatar, the name if the caller knew it, and lines.
struct UploaderHeaderSkeleton: View {
    let name: String

    var body: some View {
        HStack(alignment: .top, spacing: 48) {
            Circle().fill(Theme.Palette.placeholder).frame(width: 160, height: 160)
            VStack(alignment: .leading, spacing: 22) {
                if name.isEmpty {
                    RoundedRectangle(cornerRadius: 10).fill(Theme.Palette.placeholder).frame(width: 360, height: 52)
                } else {
                    Text(name).font(.title2.weight(.semibold)).lineLimit(1)
                }
                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 620, height: 30)
                RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 460, height: 30)
                Capsule().fill(Theme.Palette.placeholder).frame(width: 190, height: 66).padding(.top, 24)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.top, 50)
        .accessibilityHidden(true)
    }
}
