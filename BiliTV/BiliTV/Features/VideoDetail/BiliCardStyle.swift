import SwiftUI

/// Focus / press look for cards: grow a little, white outline and shadow when focused, settle
/// back slightly while pressed. No parallax tilt — the system `.card` style tilts the whole
/// card including its text, which looked odd for these text-heavy cells.
struct BiliCardStyle: ButtonStyle {
    var focusedScale: CGFloat = 1.06
    var cornerRadius: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration, focusedScale: focusedScale, cornerRadius: cornerRadius)
    }

    private struct CardBody: View {
        let configuration: Configuration
        let focusedScale: CGFloat
        let cornerRadius: CGFloat
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .background(shape.fill(Color.white.opacity(focused ? 0.16 : 0.07)))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(focused ? 0.85 : 0), lineWidth: 4))
                .scaleEffect(configuration.isPressed ? (focused ? focusedScale - 0.03 : 0.98) : (focused ? focusedScale : 1))
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: focused ? 22 : 0, y: focused ? 14 : 0)
                .zIndex(focused ? 1 : 0)
                .animation(.easeOut(duration: 0.16), value: focused)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}
