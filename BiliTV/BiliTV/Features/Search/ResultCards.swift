import SwiftUI
import BiliKit

// How each kind of result is drawn: the shared lockups, fed from the search and space models.

/// Asks Bilibili's image service for the size shown on screen (`…jpg@240w_240h_1c.webp`).
/// `mock://` artwork ignores the suffix.
func resized(_ url: URL?, width: Int, height: Int) -> URL? {
    url.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
}

extension LockupModel {
    /// A live room: "直播中" in the accent colour, the streamer, audience and area under the title
    /// (the area goes last: when the line is too long, it is the one cut).
    init(room: LiveRoomCard) {
        let meta = [room.viewersText, room.area].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        self.init(id: "\(room.roomID)", title: room.title, coverURL: room.coverURL(width: 672, height: 378),
                  ownerName: room.streamerName.isEmpty ? nil : room.streamerName,
                  ownerFace: resized(room.streamerFace, width: 96, height: 96), meta: meta.isEmpty ? nil : meta,
                  badge: room.isLive ? "直播中" : "未开播", badgeIsLive: room.isLive, identifier: "live.\(room.roomID)")
    }
}

extension PosterModel {
    /// A season: its score on the poster, area and episodes under the title.
    init(season: SeasonResult) {
        let detail = season.episodesText.isEmpty ? season.typeName : season.episodesText
        let subtitle = [season.areas, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        self.init(id: "\(season.seasonID)", title: season.title, posterURL: resized(season.cover, width: 520, height: 780),
                  subtitle: subtitle.isEmpty ? nil : subtitle, badge: season.score.map { String(format: "%.1f", $0) } ?? season.badge)
    }
}

/// An uploader found by search: the avatar lockup with followers, and the signature under it.
/// Focus is reported through `focus` as `user.<mid>`, the lockup's accessibility identifier.
struct UploaderResultCard: View {
    let user: SearchUser
    var focus: FocusState<String?>.Binding
    let action: () -> Void

    private static let avatarSize: CGFloat = 150

    var body: some View {
        let id = "user.\(user.mid)"
        let isFocused = focus.wrappedValue == id
        VStack(spacing: 14) {
            AvatarLockup(model: AvatarModel(id: "\(user.mid)", name: user.name, avatarURL: resized(user.face, width: 240, height: 240),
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
