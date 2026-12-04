import SwiftUI

/// The way into and out of the player (SPEC 3.5). In: the page dims to black and the player, whose
/// loading curtain shows the cover large with its title, fades in over it in a quarter of a second.
/// Out: the player fades away over the page (`PlayerCoordinator.stop()`), and focus is back on the
/// card it came from.
///
/// Nothing scales. A cover growing from a 410-pt card to the whole screen in about half a second was
/// too much movement for a large screen, its picture went soft on the way, and it stuttered while
/// the player loaded underneath.
struct PlayerEntrance<Content: View>: View {
    let request: PlayRequest
    @ViewBuilder let content: () -> Content

    @Environment(PlayerCoordinator.self) private var coordinator
    @State private var shown = false

    var body: some View {
        let visible = shown && !coordinator.isLeaving
        ZStack {
            Color.black.opacity(visible ? 1 : 0)
            content().opacity(visible ? 1 : 0)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { shown = true } }
    }
}
