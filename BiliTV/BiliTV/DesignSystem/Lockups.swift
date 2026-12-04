import SwiftUI
import BiliKit

// A lockup is artwork plus its caption, focusable as one item. Artwork is never boxed or bordered:
// focus is shown by the system lift and highlight on the artwork, plus a glow in the artwork's own
// colour. Every lockup reports to `AmbientLight` when it gains focus.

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
            .focusLight(isFocused, width: width)
            .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
            // Inside the hover effect: a transition source clips to its bounds, which would cut the lift.
            .transitionSource(id: model.id, in: namespace)
            .hoverEffect(.highlight)
            .background { FocusGlow(tint: tint, isOn: isFocused, cornerRadius: Theme.Metrics.coverRadius) }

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
        }
        .frame(width: width, alignment: .leading)
        .animation(Theme.Motion.quick, value: isFocused)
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
            .focusLight(isFocused, width: width)
            .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            .hoverEffect(.highlight)
            .background { FocusGlow(tint: tint, isOn: isFocused, cornerRadius: Theme.Metrics.posterRadius) }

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
        }
        .frame(width: width, alignment: .leading)
        .animation(Theme.Motion.quick, value: isFocused)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tint: Color?

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                if model.isLive {
                    // Turned by the clock (one turn in five seconds), not by a repeat-forever animation:
                    // those leak into neighbouring views that appear in the same update.
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                        Circle()
                            .strokeBorder(AngularGradient(colors: [Theme.Palette.accent, .orange, Theme.Palette.accent], center: .center), lineWidth: 5)
                            .rotationEffect(.degrees(reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) * 72))
                    }
                    // Grows with the lifted avatar, so the ring stays around it.
                    .scaleEffect(isFocused ? 1.28 : 1)
                }
                RemoteImage(url: model.avatarURL, maxPixel: 320) { tint = $0.tint }
                    .frame(width: size - (model.isLive ? 22 : 0), height: size - (model.isLive ? 22 : 0))
                    .clipShape(.circle)
                    .hoverEffect(.highlight)
            }
            .frame(width: size, height: size)
            .overlay(alignment: .bottom) {
                if model.isLive { TagLabel(text: "直播中", prominent: true).offset(y: 12) }
            }
            .background { FocusGlow(tint: model.isLive ? Theme.Palette.accent : tint, isOn: isFocused, cornerRadius: size / 2) }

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
        }
        .frame(width: size + 26)
        .animation(Theme.Motion.quick, value: isFocused)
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

/// The light a focused piece of artwork throws behind itself, in its own colour.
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

// MARK: - Light on artwork

/// SPEC 3.4 on a piece of artwork: without focus it sits at 80 % brightness, and when it takes
/// focus a diagonal highlight crosses it once, left to right, in about a second.
private struct FocusLight: ViewModifier {
    let isFocused: Bool
    /// Width of the artwork, which the highlight travels.
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweeps = 0

    func body(content: Content) -> some View {
        content
            .overlay { Color.black.opacity(isFocused ? 0 : 0.2).allowsHitTesting(false) }
            .overlay {
                FocusSheen().keyframeAnimator(initialValue: -1.3, trigger: sweeps) { sheen, offset in
                    sheen.offset(x: offset * width)
                } keyframes: { _ in
                    KeyframeTrack {
                        MoveKeyframe(-1.3)
                        LinearKeyframe(-1.3, duration: 0.06)
                        LinearKeyframe(1.3, duration: 1.05, timingCurve: .bezier(startControlPoint: UnitPoint(x: 0.16, y: 1),
                                                                                endControlPoint: UnitPoint(x: 0.3, y: 1)))
                    }
                }
            }
            .onChange(of: isFocused) { _, focused in
                if focused, !reduceMotion { sweeps += 1 }
            }
    }
}

/// The diagonal highlight that crosses artwork once when it takes focus.
private struct FocusSheen: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.32),
                               .init(color: .white.opacity(0.36), location: 0.48),
                               .init(color: .white.opacity(0), location: 0.64)],
                       startPoint: UnitPoint(x: 0, y: 0.18), endPoint: UnitPoint(x: 1, y: 0.82))
            .allowsHitTesting(false)
    }
}

extension View {
    /// The light every piece of focusable artwork carries (SPEC 3.4). Apply it before clipping the
    /// artwork to its shape.
    func focusLight(_ isFocused: Bool, width: CGFloat) -> some View {
        modifier(FocusLight(isFocused: isFocused, width: width))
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
    func transitionSource(id: String, in namespace: Namespace.ID?) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            PlayerSourceFrames.shared.set(frame, for: id)
        }
    }
}
