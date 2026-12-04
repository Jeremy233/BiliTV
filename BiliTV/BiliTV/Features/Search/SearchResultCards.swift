import SwiftUI
import BiliKit

// Shared by the search and uploader screens: sized artwork, and the uploader card of search results.

/// Asks Bilibili's image service for the size shown on screen (`…jpg@240w_240h_1c.webp`).
/// `mock://` artwork ignores the suffix.
func searchImageURL(_ url: URL?, width: Int, height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}

/// An uploader found by search: the avatar lockup with followers, and the signature under it.
/// Focus is reported through `focus` as `user.<mid>`, the lockup's accessibility identifier.
struct SearchUploaderCard: View {
    let user: SearchUser
    var focus: FocusState<String?>.Binding
    let action: () -> Void

    private static let avatarSize: CGFloat = 150

    var body: some View {
        let id = "user.\(user.mid)"
        let isFocused = focus.wrappedValue == id
        VStack(spacing: 14) {
            AvatarLockup(model: AvatarModel(id: "\(user.mid)", name: user.name, avatarURL: searchImageURL(user.face, width: 240, height: 240),
                                            subtitle: "\(BiliFormat.count(user.fans)) 粉丝"),
                         size: Self.avatarSize, action: action)
                .focused(focus, equals: id)
            Text(user.sign)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                // Moves with the caption above it, which steps down while the avatar is lifted.
                .offset(y: isFocused ? Theme.Metrics.liftOffset(Self.avatarSize) : 0)
                .animation(Theme.Motion.quick, value: isFocused)
                .accessibilityHidden(true)
        }
        .frame(width: Theme.Metrics.columnWidth(6))
    }
}
