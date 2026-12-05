import SwiftUI
import BiliKit

// Shared by the search, uploader and detail screens: sized artwork, and the uploader card of search results.

/// Asks Bilibili's image service for the size shown on screen (`…jpg@240w_240h_1c.webp`).
/// `mock://` artwork ignores the suffix.
func searchImageURL(_ url: URL?, width: Int, height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}

/// An uploader found by search: the avatar lockup with their followers, and their signature under it.
/// Focus moves to it as `user.<mid>`, the lockup's accessibility identifier, and is reported to
/// `tracker` under the same name.
struct SearchUploaderCard: View {
    let user: SearchUser
    var focus: FocusState<String?>.Binding
    let tracker: FocusTracker<String>
    let action: () -> Void

    /// The avatar is lifted: the signature steps down with the caption above it. Told by the lockup,
    /// so the card never reads the page's focus state.
    @State private var isLifted = false

    private static let avatarSize: CGFloat = 150

    var body: some View {
        let id = "user.\(user.mid)"
        VStack(spacing: 14) {
            AvatarLockup(model: AvatarModel(id: "\(user.mid)", name: user.name, avatarURL: searchImageURL(user.face, width: 240, height: 240),
                                            subtitle: "\(BiliFormat.count(user.fans)) 粉丝"),
                         size: Self.avatarSize, action: action)
                .focused(focus, equals: id)
                .tracksFocus(id, in: tracker)
                .onFocusReport { isLifted = $0 }
            Text(user.sign)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.tertiaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                // Steps down with the caption above it while the avatar is lifted.
                .offset(y: isLifted ? Theme.Metrics.liftOffset(Self.avatarSize) : 0)
                .animation(Theme.Motion.focus, value: isLifted)
                .accessibilityHidden(true)
        }
        .frame(width: Theme.Metrics.columnWidth(6))
    }
}
