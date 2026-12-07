import SwiftUI
import BiliKit

// A lockup is artwork plus its caption, focusable as one item. Artwork is never boxed or bordered:
// focus is the system's lift, tilt and highlight on the artwork and nothing else, drawn by the system
// at full frame rate and following the thumb on the remote. The caption steps down out of the way
// with the same timing. Every lockup reports to `AmbientLight` when it gains focus.
//
// The button's label holds the artwork and nothing else. The caption is drawn over the lower part
// of the button, not in its label: on every move of focus SwiftUI marks everything inside every
// focusable button on the page as possibly changed and checks it again, whether or not that button
// is the one focus left or reached, and with the title, the uploader and the numbers in the label
// that was most of what a move of focus cost (ARCHITECTURE, "Focus"). The button is still as large
// as the whole lockup, so focus moves and the page scrolls as if the caption were in it.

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

// MARK: - The frame of a lockup

/// Whether a lockup's button has focus, for the caption drawn over it. The button reports it
/// (`onFocusReport`) and only the caption reads it, so a move of focus redraws two captions and
/// nothing else of the lockups.
@MainActor @Observable
final class LockupFocus {
    var isFocused = false
    /// The colour of the loaded artwork, for the ambient light. Nothing on screen reads it.
    @ObservationIgnored var tint: Color?
}

/// What every lockup is built on: a borderless button as large as the whole lockup, whose label is
/// the artwork alone, and the caption drawn over the button's lower part. Give the artwork
/// `.hoverEffect(.highlight)` and `.reportsFocus()`; the caption reads `focus.isFocused` in a view
/// of its own.
///
///     Lockup(artwork: CGSize(width: 410, height: 231), shape: .roundedRectangle(radius: 16),
///            spokenText: card.title, identifier: "video.\(card.bvid)", action: play) {
///         Cover(card).hoverEffect(.highlight).reportsFocus()
///     } caption: { focus in
///         Caption(card, focus: focus)
///     }
struct Lockup<Artwork: View, Caption: View>: View {
    /// The size of the artwork; the caption starts `spacing` under it.
    let artwork: CGSize
    var spacing: CGFloat = 18
    /// The lockup's width when it is wider than its artwork (an avatar with its name).
    var width: CGFloat? = nil
    var alignment: HorizontalAlignment = .leading
    let shape: ButtonBorderShape
    /// What the button says for the whole lockup: the caption is not in its label.
    let spokenText: String
    let identifier: String
    let action: () -> Void
    /// Called as the lockup gains (true) or loses focus, outside the button's label.
    var onFocusChange: ((Bool, LockupFocus) -> Void)? = nil
    @ViewBuilder let content: (LockupFocus) -> Artwork
    @ViewBuilder let caption: (LockupFocus) -> Caption

    @State private var focus = LockupFocus()

    var body: some View {
        VStack(alignment: alignment, spacing: spacing) {
            // Where the artwork is: the button behind draws it.
            Color.clear.frame(width: artwork.width, height: artwork.height)
            caption(focus)
        }
        .frame(width: width ?? artwork.width, alignment: Alignment(horizontal: alignment, vertical: .center))
        .background {
            Button(action: action) {
                content(focus).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
            }
            .buttonStyle(.borderless)
            // The shape of the lift.
            .buttonBorderShape(shape)
            .onFocusReport { focused in
                focus.isFocused = focused
                onFocusChange?(focused, focus)
            }
            .accessibilityLabel(spokenText)
            .accessibilityIdentifier(identifier)
        }
    }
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

    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @Environment(PlayerCoordinator.self) private var player: PlayerCoordinator?

    var body: some View {
        let height = (width * 9 / 16).rounded()
        Lockup(artwork: CGSize(width: width, height: height), shape: .roundedRectangle(radius: Theme.Metrics.coverRadius),
               spokenText: [model.badge, model.title, model.ownerName, model.meta, model.durationText].compactMap { $0 }.joined(separator: "，"),
               identifier: model.accessibilityID, action: action, onFocusChange: focusChanged) { focus in
            CoverArtwork(url: model.coverURL, size: CGSize(width: width, height: height), topLeading: model.badge,
                         topLeadingIsLive: model.badgeIsLive, bottomTrailing: model.durationText, progress: model.progress) { loaded in
                focus.tint = loaded.tint
                if focus.isFocused { ambient?.focus(imageURL: model.coverURL, tint: loaded.tint) }
            }
            .frame(width: width, height: height)
            .hoverEffect(.highlight)
            .reportsFocus()
        } caption: { focus in
            VideoLockupCaption(model: model, lift: Theme.Metrics.liftOffset(width * 9 / 16), focus: focus)
        }
    }

    /// The room takes the cover's light, and while focus rests on a video its play information is
    /// fetched, so Select starts it sooner (SPEC 6.18). A lockup with an identifier of its own is a
    /// live room or an episode, not a video.
    private func focusChanged(_ focused: Bool, _ focus: LockupFocus) {
        if focused { ambient?.focus(imageURL: model.coverURL, tint: focus.tint) }
        guard model.identifier == nil else { return }
        let request = PlayRequest(kind: .video(bvid: model.id, page: nil))
        if focused { player?.prewarm(request) } else { player?.cancelPrewarm(request) }
    }
}

/// Title, uploader and numbers under the cover.
private struct VideoLockupCaption: View {
    let model: LockupModel
    /// How far the caption steps down while the cover is lifted.
    let lift: CGFloat
    let focus: LockupFocus

    var body: some View {
        let isFocused = focus.isFocused
        VStack(alignment: .leading, spacing: 10) {
            Text(model.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Color.white)
                // Opacity, not a colour: a new colour has the text drawn again.
                .opacity(isFocused ? 1 : Theme.Palette.restingTitleOpacity)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            if model.ownerName != nil || model.meta != nil {
                HStack(spacing: 10) {
                    if let name = model.ownerName {
                        if model.ownerFace != nil { AvatarImage(url: model.ownerFace, size: 30) }
                        if model.isFollowed { Circle().fill(Theme.Palette.primaryText).frame(width: 8, height: 8) }
                        Text(name).foregroundStyle(Theme.Palette.secondaryText)
                    }
                    if let meta = model.meta {
                        Text(model.ownerName == nil ? meta : "· \(meta)").foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                .font(Theme.Typography.meta)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .offset(y: isFocused ? lift : 0)
        .animation(Theme.Motion.focus, value: isFocused)
    }
}

// MARK: - Poster

/// A 2:3 poster with its caption, for anime, film and TV.
struct PosterLockup: View {
    let model: PosterModel
    var width: CGFloat = Theme.Metrics.columnWidth(6)
    /// What the button says instead of the badge, title and subtitle ("第 3 名，…").
    var spokenText: String? = nil
    let action: () -> Void

    @Environment(AmbientLight.self) private var ambient: AmbientLight?

    var body: some View {
        let height = (width * 1.5).rounded()
        Lockup(artwork: CGSize(width: width, height: height), spacing: 16, shape: .roundedRectangle(radius: Theme.Metrics.posterRadius),
               spokenText: spokenText ?? [model.badge, model.title, model.subtitle].compactMap { $0 }.joined(separator: "，"),
               identifier: model.accessibilityID, action: action, onFocusChange: { focused, focus in
                   if focused { ambient?.focus(imageURL: model.posterURL, tint: focus.tint) }
               }) { focus in
            CoverArtwork(url: model.posterURL, size: CGSize(width: width, height: height), radius: Theme.Metrics.posterRadius,
                         maxPixel: 780, topTrailing: model.badge, progress: model.progress) { loaded in
                focus.tint = loaded.tint
                if focus.isFocused { ambient?.focus(imageURL: model.posterURL, tint: loaded.tint) }
            }
            .frame(width: width, height: height)
            .hoverEffect(.highlight)
            .reportsFocus()
        } caption: { focus in
            PosterLockupCaption(model: model, lift: Theme.Metrics.liftOffset(width * 1.5), focus: focus)
        }
    }
}

private struct PosterLockupCaption: View {
    let model: PosterModel
    let lift: CGFloat
    let focus: LockupFocus

    var body: some View {
        let isFocused = focus.isFocused
        VStack(alignment: .leading, spacing: 6) {
            Text(model.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Color.white)
                // Opacity, not a colour: a new colour has the text drawn again.
                .opacity(isFocused ? 1 : Theme.Palette.restingTitleOpacity)
                .lineLimit(1)
            if let subtitle = model.subtitle {
                Text(subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.secondaryText).lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
        .offset(y: isFocused ? lift : 0)
        .animation(Theme.Motion.focus, value: isFocused)
    }
}

// MARK: - Avatar

/// A round avatar with a name, for uploaders and live streamers.
struct AvatarLockup: View {
    let model: AvatarModel
    var size: CGFloat = 150
    let action: () -> Void

    @Environment(AmbientLight.self) private var ambient: AmbientLight?

    var body: some View {
        // Without the circle the lift is a rounded square.
        Lockup(artwork: CGSize(width: size, height: size), spacing: 22, width: size + 26, alignment: .center, shape: .circle,
               spokenText: [model.isLive ? "直播中" : nil, model.name, model.subtitle].compactMap { $0 }.joined(separator: "，"),
               identifier: model.accessibilityID, action: action, onFocusChange: { focused, focus in
                   if focused { ambient?.focus(imageURL: model.avatarURL, tint: model.isLive ? Theme.Palette.accent : focus.tint) }
               }) { focus in
            // Still: a turning ring had to be redrawn by the app 30 times a second, and stuttered.
            // One flat accent, as everywhere "直播中" is shown (SPEC 3.1). The ring lifts with the
            // avatar it surrounds.
            CoverArtwork(url: model.avatarURL, size: CGSize(width: size, height: size), radius: size / 2, maxPixel: 320,
                         ring: model.isLive) { focus.tint = $0.tint }
                .frame(width: size, height: size)
                .hoverEffect(.highlight)
                .overlay(alignment: .bottom) {
                    if model.isLive { TagLabel(text: "直播中", prominent: true).offset(y: 12) }
                }
                .reportsFocus()
        } caption: { focus in
            AvatarLockupCaption(model: model, lift: Theme.Metrics.liftOffset(size), focus: focus)
        }
    }
}

private struct AvatarLockupCaption: View {
    let model: AvatarModel
    let lift: CGFloat
    let focus: LockupFocus

    var body: some View {
        let isFocused = focus.isFocused
        VStack(spacing: 4) {
            Text(model.name)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Color.white)
                // Opacity, not a colour: a new colour has the text drawn again.
                .opacity(isFocused ? 1 : Theme.Palette.restingTitleOpacity)
                .lineLimit(1)
            if let subtitle = model.subtitle {
                Text(subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.secondaryText).lineLimit(1)
            }
        }
        .offset(y: isFocused ? lift : 0)
        .animation(Theme.Motion.focus, value: isFocused)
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
            .font(Theme.Typography.chip)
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
