import SwiftUI

/// The way into the player (SPEC 3.5): the player grows out of the artwork that was selected, from
/// where it sits to the whole screen, in about 0.64 s. Without a known source, or with Reduce
/// Motion, it fades in.
///
/// It is the player itself that is scaled, not a copy of the artwork: its loading curtain shows the
/// same artwork edge to edge, so at the size of the card it is the card, and nothing has to be
/// swapped when the growth ends.
struct PlayerEntrance<Content: View>: View {
    let request: PlayRequest
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var source: CGRect?
    /// 0 at the artwork, 1 filling the screen.
    @State private var progress = 1.0
    @State private var started = false

    private static var screen: CGSize { CGSize(width: Theme.Metrics.screenWidth, height: Theme.Metrics.screenWidth * 9 / 16) }
    /// How much larger than its resting frame the system draws artwork that has focus.
    private static var lift: CGFloat { 1.08 }

    var body: some View {
        let frame = currentFrame
        ZStack(alignment: .topLeading) {
            // The room goes dark as the picture takes it over.
            Color.black.opacity(source == nil ? opacityWithoutSource : progress)
            content()
                .frame(width: Self.screen.width, height: Self.screen.height)
                .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius * (1 - progress) / max(frame.width / Self.screen.width, 0.01),
                                 style: .continuous))
                .scaleEffect(x: frame.width / Self.screen.width, y: frame.height / Self.screen.height, anchor: .topLeading)
                .offset(x: frame.minX, y: frame.minY)
                .opacity(source == nil ? opacityWithoutSource : 1)
        }
        .frame(width: Self.screen.width, height: Self.screen.height, alignment: .topLeading)
        .ignoresSafeArea()
        .onAppear(perform: start)
    }

    /// With no artwork to grow from, everything fades in together.
    private var opacityWithoutSource: Double { started ? 1 : 0 }

    /// Where the player is drawn now.
    private var currentFrame: CGRect {
        guard let source else { return CGRect(origin: .zero, size: Self.screen) }
        let full = CGRect(origin: .zero, size: Self.screen)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        return CGRect(x: mix(source.minX, full.minX), y: mix(source.minY, full.minY),
                      width: mix(source.width, full.width), height: mix(source.height, full.height))
    }

    private func start() {
        guard !started else { return }
        let found = request.sourceID.flatMap { PlayerSourceFrames.shared.frame(for: $0) }
        if let found, !reduceMotion, abs(found.width / found.height - 16.0 / 9) < 0.05 {
            // Artwork with focus is drawn lifted: start from there, so the card does not seem to shrink first.
            let grow = (Self.lift - 1) / 2
            source = found.insetBy(dx: -found.width * grow, dy: -found.height * grow)
            progress = 0
            started = true
            withAnimation(.smooth(duration: 0.64)) { progress = 1 }
        } else {
            source = nil
            progress = 1
            withAnimation(.easeOut(duration: 0.3)) { started = true }
        }
    }
}
