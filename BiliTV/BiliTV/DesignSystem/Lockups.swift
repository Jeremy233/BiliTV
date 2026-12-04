import SwiftUI
import BiliKit

// A lockup is artwork plus its caption, focusable as one item. Artwork is never boxed or bordered:
// focus is the system's lift, tilt and highlight on the artwork and nothing else, drawn by the system
// at full frame rate and following the thumb on the remote. The caption steps down out of the way
// with the same timing. Every lockup reports to `AmbientLight` when it gains focus.

// MARK: - Models

/// What a 16:9 video lockup shows.
struct LockupModel: Identifiable, Hashable {
    var id: String
    var title: String
    var coverURL: URL?
    /// Bottom-right chip, for example "12:48".
    var durationText: String? = nil
    /// Watched fraction, 0…1. Shows the progress bar.
    var progress: Double? = nil
    var ownerName: String? = nil
    var ownerFace: URL? = nil
    /// After the uploader's name: "12.3 万播放", "2 小时前".
    var meta: String? = nil
    /// Top-left tag, for example "第 3 名" or "直播中".
    var badge: String? = nil
    /// Draws the badge in the accent colour. For "直播中" only: every other badge stays neutral.
    var badgeIsLive = false
    /// Marks the uploader as one the user follows.
    var isFollowed = false
    /// Accessibility identifier for tests. Defaults to `video.<id>`; set `live.<roomid>` for a live card.
    var identifier: String? = nil

    var accessibilityID: String { identifier ?? "video.\(id)" }
}

extension LockupModel {
    /// The usual mapping from a `VideoCard`. `meta` defaults to the play count.
    init(_ card: VideoCard, meta: String? = nil, isFollowed: Bool = false) {
        var fraction: Double?
        if let p = card.progress {
            if p < 0 { fraction = 1 } else if let d = card.durationSeconds, d > 0, p > 0 { fraction = min(1, Double(p) / Double(d)) }
        }
        self.init(id: card.bvid, title: card.title, coverURL: card.coverURL(width: 672, height: 378),
                  durationText: card.durationText, progress: fraction, ownerName: card.ownerName.isEmpty ? nil : card.ownerName,
                  ownerFace: card.ownerFace.flatMap { URL(string: "\($0.absoluteString)@96w_96h_1c.webp") },
                  meta: meta ?? card.viewsText.map { "\($0) 播放" }, isFollowed: isFollowed)
    }
}

/// What a 2:3 poster lockup shows (anime, film, TV).
struct PosterModel: Identifiable, Hashable {
    var id: String
    var title: String
    var posterURL: URL?
    /// Under the title: "更新至第 12 话", "看到第 3 话".
    var subtitle: String? = nil
    /// Top-right tag: a score such as "9.8", or "会员".
    var badge: String? = nil
    var progress: Double? = nil

    /// Accessibility identifier for tests: `season.<id>`.
    var accessibilityID: String { "season.\(id)" }
}

/// What a round avatar lockup shows (an uploader or a live streamer).
struct AvatarModel: Identifiable, Hashable {
    var id: String
    var name: String
    var avatarURL: URL?
    /// Under the name: "493 万粉丝", a live area.
    var subtitle: String? = nil
    /// Draws the live ring and the "直播中" tag.
    var isLive = false

    /// Accessibility identifier for tests: `live.<id>` when live, otherwise `user.<id>`.
    var accessibilityID: String { isLive ? "live.\(id)" : "user.\(id)" }
}

// MARK: - Video

/// A 16:9 video with its caption.
///
///     VideoLockup(model: LockupModel(card)) { player.play(.video(card)) }
///         .videoContextMenu(card)
struct VideoLockup: View {
    let model: LockupModel
    /// Column width; height follows 16:9. Use `Theme.Metrics.columnWidth(_:)`.
    var width: CGFloat = Theme.Metrics.columnWidth(4)
    let action: () -> Void

    var body: some View {
        Button(action: action) { VideoLockupLabel(model: model, width: width) }
            .buttonStyle(.borderless)
            // The shape of the lift.
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.coverRadius))
            .accessibilityIdentifier(model.accessibilityID)
    }
}

private struct VideoLockupLabel: View {
    let model: LockupModel
    let width: CGFloat

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @Environment(PlayerCoordinator.self) private var player: PlayerCoordinator?
    @Environment(\.playerSourceNamespace) private var namespace
    @State private var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RemoteImage(url: model.coverURL) { loaded in
                tint = loaded.tint
                if isFocused { ambient?.focus(imageURL: model.coverURL, tint: loaded.tint) }
            }
            .frame(width: width, height: (width * 9 / 16).rounded())
            .overlay(alignment: .topLeading) { if let badge = model.badge { TagLabel(text: badge, prominent: model.badgeIsLive).padding(12) } }
            .overlay(alignment: .bottomTrailing) { if let text = model.durationText { TagLabel(text: text).padding(12) } }
            .overlay(alignment: .bottom) { if let progress = model.progress { ProgressLine(value: progress) } }
            .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
            // Inside the hover effect: a transition source clips to its bounds, which would cut the lift.
            .transitionSource(id: model.id, in: namespace, while: isFocused)
            .hoverEffect(.highlight)

            VStack(alignment: .leading, spacing: 10) {
                Text(model.title)
                    .font(.body)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                if model.ownerName != nil || model.meta != nil {
                    HStack(spacing: 10) {
                        if let name = model.ownerName {
                            if model.ownerFace != nil { AvatarImage(url: model.ownerFace, size: 30) }
                            if model.isFollowed { Circle().fill(Theme.Palette.accent).frame(width: 8, height: 8) }
                            Text(name).foregroundStyle(.secondary)
                        }
                        if let meta = model.meta {
                            Text(model.ownerName == nil ? meta : "· \(meta)").foregroundStyle(.tertiary)
                        }
                    }
                    .font(.caption2)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .offset(y: isFocused ? Theme.Metrics.liftOffset(width * 9 / 16) : 0)
            .animation(Theme.Motion.focus, value: isFocused)
        }
        .frame(width: width, alignment: .leading)
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: model.coverURL, tint: tint) }
            prewarm(focused)
        }
    }

    /// While focus rests on a video its play information is fetched, so Select starts it sooner
    /// (SPEC 6.18). A lockup with an identifier of its own is a live room or an episode, not a video.
    private func prewarm(_ focused: Bool) {
        guard model.identifier == nil else { return }
        let request = PlayRequest(kind: .video(bvid: model.id, page: nil))
        if focused { player?.prewarm(request) } else { player?.cancelPrewarm(request) }
    }
}

// MARK: - Poster

/// A 2:3 poster with its caption, for anime, film and TV.
struct PosterLockup: View {
    let model: PosterModel
    var width: CGFloat = Theme.Metrics.columnWidth(6)
    let action: () -> Void

    var body: some View {
        Button(action: action) { PosterLockupLabel(model: model, width: width) }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.posterRadius))
            .accessibilityIdentifier(model.accessibilityID)
    }
}

private struct PosterLockupLabel: View {
    let model: PosterModel
    let width: CGFloat

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @State private var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RemoteImage(url: model.posterURL, maxPixel: 780) { loaded in
                tint = loaded.tint
                if isFocused { ambient?.focus(imageURL: model.posterURL, tint: loaded.tint) }
            }
            .frame(width: width, height: (width * 1.5).rounded())
            .overlay(alignment: .topTrailing) { if let badge = model.badge { TagLabel(text: badge).padding(10) } }
            .overlay(alignment: .bottom) { if let progress = model.progress { ProgressLine(value: progress) } }
            .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            .hoverEffect(.highlight)

            VStack(alignment: .leading, spacing: 6) {
                Text(model.title)
                    .font(.caption)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                    .lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, 4)
            .offset(y: isFocused ? Theme.Metrics.liftOffset(width * 1.5) : 0)
            .animation(Theme.Motion.focus, value: isFocused)
        }
        .frame(width: width, alignment: .leading)
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: model.posterURL, tint: tint) }
        }
    }
}

// MARK: - Avatar

/// A round avatar with a name, for uploaders and live streamers.
struct AvatarLockup: View {
    let model: AvatarModel
    var size: CGFloat = 150
    let action: () -> Void

    var body: some View {
        Button(action: action) { AvatarLockupLabel(model: model, size: size) }
            .buttonStyle(.borderless)
            // Without this the lift is a rounded square.
            .buttonBorderShape(.circle)
            .accessibilityIdentifier(model.accessibilityID)
    }
}

private struct AvatarLockupLabel: View {
    let model: AvatarModel
    let size: CGFloat

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @State private var tint: Color?

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                RemoteImage(url: model.avatarURL, maxPixel: 320) { tint = $0.tint }
                    .frame(width: size - (model.isLive ? 22 : 0), height: size - (model.isLive ? 22 : 0))
                    .clipShape(.circle)
                if model.isLive {
                    // Still: a turning ring had to be redrawn by the app 30 times a second, and stuttered.
                    Circle()
                        .strokeBorder(AngularGradient(colors: [Theme.Palette.accent, .orange, Theme.Palette.accent], center: .center), lineWidth: 5)
                }
            }
            .frame(width: size, height: size)
            // The ring lifts with the avatar it surrounds.
            .hoverEffect(.highlight)
            .overlay(alignment: .bottom) {
                if model.isLive { TagLabel(text: "直播中", prominent: true).offset(y: 12) }
            }

            VStack(spacing: 4) {
                Text(model.name)
                    .font(.caption)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                    .lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .offset(y: isFocused ? Theme.Metrics.liftOffset(size) : 0)
            .animation(Theme.Motion.focus, value: isFocused)
        }
        .frame(width: size + 26)
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: model.avatarURL, tint: model.isLive ? Theme.Palette.accent : tint) }
        }
    }
}

// MARK: - Parts

/// A small round avatar image.
struct AvatarImage: View {
    let url: URL?
    var size: CGFloat = 30

    var body: some View {
        RemoteImage(url: url, maxPixel: Int(size * 3))
            .frame(width: size, height: size)
            .clipShape(.circle)
    }
}

/// A chip drawn on artwork: duration, rank, score, "直播中". `prominent` uses the accent colour and is for "直播中" only.
struct TagLabel: View {
    let text: String
    var prominent = false

    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(prominent ? Theme.Palette.onAccent : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(prominent ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(Color.black.opacity(0.6)), in: .capsule)
    }
}

/// Watched progress along the bottom edge of artwork.
struct ProgressLine: View {
    /// 0…1.
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.24)
                Theme.Palette.accent.frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 5)
    }
}

/// A soft light in a colour behind something, such as the account avatar on the login screen.
/// Not for focus: a blur that animates with every move of focus costs the Apple TV frames.
struct FocusGlow: View {
    let tint: Color?
    let isOn: Bool
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(tint ?? Color.white.opacity(0.4))
            .scaleEffect(0.9)
            .blur(radius: 42)
            .offset(y: 30)
            .opacity(isOn ? 0.75 : 0)
            .animation(.easeOut(duration: 0.5), value: isOn)
    }
}

// MARK: - Player zoom source

private struct PlayerSourceNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Namespace shared by lockups and the player, so the player zooms out of the artwork that started it.
    var playerSourceNamespace: Namespace.ID? {
        get { self[PlayerSourceNamespaceKey.self] }
        set { self[PlayerSourceNamespaceKey.self] = newValue }
    }
}

/// Where each piece of artwork that can open the player sits on screen, by its transition id.
/// `PlayerEntrance` reads it to grow the player out of the artwork that was selected.
@MainActor
final class PlayerSourceFrames {
    static let shared = PlayerSourceFrames()
    private var frames: [String: CGRect] = [:]

    func set(_ frame: CGRect, for id: String) { frames[id] = frame }

    /// The frame of the artwork with this id, if it is on screen.
    func frame(for id: String) -> CGRect? {
        guard let frame = frames[id], frame.width > 0,
              frame.intersects(CGRect(x: 0, y: 0, width: Theme.Metrics.screenWidth, height: Theme.Metrics.screenWidth * 9 / 16))
        else { return nil }
        return frame
    }
}

extension View {
    /// Marks this view as the artwork a `PlayRequest` with the same `sourceID` grows out of. (The
    /// system's zoom transition does nothing for a full-screen cover on tvOS, so the app does the
    /// transition itself and only needs to know where the artwork is. `namespace` is unused.)
    ///
    /// `active` false stops the tracking: a lockup passes its focus, so only the artwork that can be
    /// selected reports where it is, instead of every lockup on every frame of a scroll.
    func transitionSource(id: String, in namespace: Namespace.ID?, while active: Bool = true) -> some View {
        onGeometryChange(for: CGRect?.self) { active ? $0.frame(in: .global) : nil } action: { frame in
            if let frame { PlayerSourceFrames.shared.set(frame, for: id) }
        }
    }
}
