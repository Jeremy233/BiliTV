import SwiftUI

/// The sharp artwork of a hero area (SPEC 6.1, 6.12, 6.15). Place it at the top right of a page,
/// behind the hero's text. Its left and bottom edges fade into the ambient light; it drifts very
/// slowly on the same clock as the ambient light; a new URL cross-fades in over 0.8 s, on top of
/// the old picture, which goes once it is covered (the same layering as `AmbientBackdrop`, so it
/// never blinks).
///
///     HeroBackdrop(url: item.cover)
///         .frame(maxWidth: .infinity, alignment: .topTrailing)
struct HeroBackdrop: View {
    let url: URL?
    var size = CGSize(width: 1340, height: 754)

    private struct Layer: Identifiable {
        let id: Int
        let url: URL
    }

    @State private var layers: [Layer] = []
    @State private var serial = 0

    var body: some View {
        ZStack {
            ForEach(layers) { layer in
                HeroLayer(url: layer.url) { layers.removeAll { $0.id < layer.id } }
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: url, initial: true) { _, url in
            guard let url, layers.last?.url != url else { return }
            serial += 1
            layers.append(Layer(id: serial, url: url))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct HeroLayer: View {
    let url: URL
    /// Called when the picture has fully faded in.
    let onArrival: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var isIn = false

    var body: some View {
        ZStack {
            if let image {
                DriftingImage(image: image, drifts: !reduceMotion, scale: 1.04, shift: CGSize(width: -16, height: 6))
            }
        }
        .opacity(isIn ? 1 : 0)
        .task {
            image = await ImagePipeline.shared.hero(for: url)
            withAnimation(.easeInOut(duration: 0.8), completionCriteria: .removed) { isIn = true } completion: { onArrival() }
        }
    }
}
