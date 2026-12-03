import SwiftUI
import Observation

/// The light the focused artwork casts on the screen.
///
/// The interface itself has no colour: everything on screen is lit by the item in focus. Lockups
/// report themselves here when they gain focus, and ``AmbientBackdrop`` cross-fades to their
/// artwork and tint. One instance per app, in the environment.
@MainActor @Observable
final class AmbientLight {
    struct Source: Equatable {
        var imageURL: URL?
        var tint: Color
    }

    private(set) var source: Source?
    @ObservationIgnored private var pending: Task<Void, Never>?

    /// Called by a lockup when it gains focus. Fast focus travel is debounced so the room does not flicker.
    func focus(imageURL: URL?, tint: Color?) {
        let next = Source(imageURL: imageURL, tint: tint ?? Theme.Palette.accent)
        guard next != source else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Theme.Motion.ambientDelay)
            guard !Task.isCancelled else { return }
            self?.source = next
        }
    }

    /// Back to darkness, for screens without artwork.
    func clear() {
        pending?.cancel()
        source = nil
    }
}

/// Full-screen backdrop that shows the ambient light. Put it behind a screen's content with
/// ``SwiftUICore/View/ambientBackground(intensity:)``.
struct AmbientBackdrop: View {
    /// 0…1. Use about 0.6 behind a hero and 0.35 behind dense grids.
    var intensity: Double = 0.45

    @Environment(AmbientLight.self) private var light: AmbientLight?

    var body: some View {
        ZStack {
            Theme.Palette.background
            if let source = light?.source {
                layer(source)
                    .id(source.imageURL?.absoluteString ?? "tint")
                    .transition(.opacity)
            }
            // Fade to black toward the bottom so lower rows sit on darkness, as in the prototype.
            LinearGradient(stops: [.init(color: .black.opacity(0.2), location: 0),
                                   .init(color: .black.opacity(0.52), location: 0.42),
                                   .init(color: .black.opacity(0.9), location: 0.78),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(Theme.Motion.ambient, value: light?.source)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func layer(_ source: AmbientLight.Source) -> some View {
        ZStack {
            // A tiny decode scaled up is already a blur; the blur on top only smooths the blocks.
            RemoteImage(url: source.imageURL, maxPixel: 64)
                .scaleEffect(1.25)
                .blur(radius: 70, opaque: true)
                .saturation(1.7)
            RadialGradient(colors: [source.tint.opacity(0.42), source.tint.opacity(0)],
                           center: UnitPoint(x: 0.68, y: 0.3), startRadius: 0, endRadius: 760)
        }
        .opacity(intensity)
    }
}

extension View {
    /// Draws the ambient light behind this screen, edge to edge.
    func ambientBackground(intensity: Double = 0.45) -> some View {
        background { AmbientBackdrop(intensity: intensity) }
    }
}
