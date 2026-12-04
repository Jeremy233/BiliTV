import SwiftUI
import BiliKit

/// The deck of large covers on the right of the stage.
///
/// The cards are ordinary focusable buttons in a horizontal scroll view exactly one card wide, so the
/// system focus engine moves between them. The scroll view does not follow focus by itself (it would
/// stop as soon as the next card is on screen, half way); the deck scrolls the focused card to the
/// front with the stage's spring. The stacked look (the front card full size, the next ones smaller
/// and darker, peeking out to the right) is a visual effect computed from each card's position in
/// the scroll view: nothing moves the cards but the scrolling itself.
struct HomeStageDeck: View {
    let items: [HomeStageItem]
    let front: String?
    var focus: FocusState<HomeFocus?>.Binding
    let play: (HomeStageItem) -> Void
    let menu: (HomeStageItem) -> [MenuAction]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: String?
    /// Counts presses of Right on the last cover, which nudge the deck.
    @State private var bumps = 0
    @State private var frontChanged = Date.distantPast

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HomeStageCard(item: item, isFront: item.id == front) { play(item) }
                        .stageMenu(item, extra: menu(item))
                        .focused(focus, equals: .stage(item.id))
                        .zIndex(zIndex(of: index))
                        .visualEffect { content, proxy in
                            let x = proxy.frame(in: .scrollView(axis: .horizontal)).minX
                            let pose = HomeDeckPose(place: x / HomeStageMetrics.card.width)
                            return content
                                // Multiplies the colours by `brightness`: contrast pivots on mid grey,
                                // the brightness shift moves the pivot back to black.
                                .contrast(pose.brightness)
                                .brightness((pose.brightness - 1) / 2)
                                .scaleEffect(pose.scale)
                                .offset(x: pose.x - x)
                                .opacity(pose.opacity)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollClipDisabled()
        .scrollDisabled(true)
        .scrollPosition(id: $position, anchor: .leading)
        .frame(width: HomeStageMetrics.card.width, height: HomeStageMetrics.card.height)
        // At the end of the deck, Right nudges the covers 14pt and lets them spring back (SPEC 3.5).
        .keyframeAnimator(initialValue: 0.0, trigger: bumps) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(14, duration: 0.12)
                SpringKeyframe(0, duration: 0.2, spring: .snappy)
            }
        }
        .onMoveCommand { direction in
            // A press that has just brought focus to the last cover is not a press against the end.
            guard direction == .right, front == items.last?.id, !reduceMotion,
                  Date.now.timeIntervalSince(frontChanged) > 0.2 else { return }
            bumps += 1
        }
        .onAppear { position = front }
        .onChange(of: front) { _, front in
            frontChanged = .now
            // With Reduce Motion the deck changes in place; the text block fades.
            withAnimation(reduceMotion ? nil : Theme.Motion.spring) { position = front }
        }
    }

    /// The front card on top, then the ones behind it in order; cards already passed go underneath.
    private func zIndex(of index: Int) -> Double {
        guard let frontIndex = items.firstIndex(where: { $0.id == front }), index >= frontIndex else { return -Double(items.count) }
        return -Double(index - frontIndex)
    }
}

/// Sizes of the stage, from the prototype.
enum HomeStageMetrics {
    static let card = CGSize(width: 800, height: 450)
    static let cardRadius: CGFloat = 30
    /// Left edge of the deck.
    static let deckLeading: CGFloat = 900
    /// Top of the deck, from the top of the stage.
    static let deckTop: CGFloat = 4
    /// Top of the text block, from the top of the stage.
    static let textTop: CGFloat = 48
    static let textWidth: CGFloat = 740
    /// Top of the page dots, 32 under the deck.
    static let dotsTop: CGFloat = 486
}

/// Where a card of the deck is drawn, by its place in the deck: 0 is the front card, 1 the one behind
/// it, -1 the one just passed. Places in between interpolate, so the scroll animates the deck.
struct HomeDeckPose {
    /// Horizontal position of the card's centre relative to the front card's.
    var x: CGFloat
    var scale: CGFloat
    /// 1 is the cover as it is; 0.5 halves every colour.
    var brightness: Double
    var opacity: Double

    /// The prototype's deck: (place, x, scale, brightness, opacity).
    private static let keys: [(place: CGFloat, x: CGFloat, scale: CGFloat, brightness: Double, opacity: Double)] = [
        (-1, -300, 0.84, 1, 0),
        (0, 0, 1, 1, 1),
        (1, 236, 0.86, 0.56, 1),
        (2, 436, 0.74, 0.34, 1),
        (3, 600, 0.64, 0.3, 0),
    ]

    init(place: CGFloat) {
        let keys = Self.keys
        let clamped = min(max(place, keys[0].place), keys[keys.count - 1].place)
        let upper = keys.firstIndex { $0.place >= clamped } ?? keys.count - 1
        let a = keys[max(upper - 1, 0)], b = keys[upper]
        let t = b.place > a.place ? (clamped - a.place) / (b.place - a.place) : 0
        x = a.x + (b.x - a.x) * t
        scale = a.scale + (b.scale - a.scale) * t
        brightness = a.brightness + (b.brightness - a.brightness) * Double(t)
        opacity = a.opacity + (b.opacity - a.opacity) * Double(t)
    }
}

/// One cover of the deck: an 800×450 button that plays its item.
struct HomeStageCard: View {
    let item: HomeStageItem
    /// The front card shows its duration and progress; the ones behind are bare artwork.
    let isFront: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { HomeStageCardLabel(item: item, isFront: isFront) }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: HomeStageMetrics.cardRadius))
            .accessibilityIdentifier(item.accessibilityID)
    }
}

private struct HomeStageCardLabel: View {
    let item: HomeStageItem
    let isFront: Bool

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @Environment(\.playerSourceNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tint: Color?
    @State private var sweeps = 0

    var body: some View {
        RemoteImage(url: item.stageCoverURL, maxPixel: 1280) { loaded in
            tint = loaded.tint
            if isFocused || (isFront && ambient?.source == nil) { ambient?.focus(imageURL: item.stageCoverURL, tint: loaded.tint) }
        }
        .frame(width: HomeStageMetrics.card.width, height: HomeStageMetrics.card.height)
        .overlay(alignment: .topLeading) {
            if let badge = item.badge { TagLabel(text: badge).padding(18) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let duration = item.duration { TagLabel(text: BiliFormat.duration(duration)).padding(18).opacity(isFront ? 1 : 0) }
        }
        .overlay(alignment: .bottom) {
            if let fraction = item.fraction { ProgressLine(value: fraction).opacity(isFront ? 1 : 0) }
        }
        .overlay {
            Sheen().keyframeAnimator(initialValue: -1.3, trigger: sweeps) { content, offset in
                content.offset(x: offset * HomeStageMetrics.card.width)
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(-1.3)
                    LinearKeyframe(-1.3, duration: 0.06)
                    LinearKeyframe(1.3, duration: 1.05, timingCurve: .bezier(startControlPoint: UnitPoint(x: 0.16, y: 1),
                                                                            endControlPoint: UnitPoint(x: 0.3, y: 1)))
                }
            }
        }
        .clipShape(.rect(cornerRadius: HomeStageMetrics.cardRadius, style: .continuous))
        // Inside the hover effect: a transition source clips to its bounds, which would cut the lift.
        .transitionSource(id: item.id, in: namespace)
        .hoverEffect(.highlight)
        // A stage cover throws its light further than a lockup: lower and softer, as in the prototype.
        .background {
            FocusGlow(tint: tint, isOn: isFocused, cornerRadius: HomeStageMetrics.cardRadius)
                .offset(y: 40)
                .blur(radius: 40)
        }
        .animation(.easeOut(duration: 0.4), value: isFront)
        .onChange(of: isFocused) { _, focused in
            guard focused else { return }
            ambient?.focus(imageURL: item.stageCoverURL, tint: tint)
            if !reduceMotion { sweeps += 1 }
        }
    }
}

/// The diagonal highlight that crosses a cover once when it takes focus.
private struct Sheen: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.32),
                               .init(color: .white.opacity(0.36), location: 0.48),
                               .init(color: .white.opacity(0), location: 0.64)],
                       startPoint: UnitPoint(x: 0, y: 0.18), endPoint: UnitPoint(x: 1, y: 0.82))
            .allowsHitTesting(false)
    }
}

private extension View {
    /// The long-press menu of a stage card: the video menu with the stage's extras, or, for an
    /// episode, the extras and the way to its season.
    @ViewBuilder func stageMenu(_ item: HomeStageItem, extra: [MenuAction]) -> some View {
        switch item.target {
        case let .video(card):
            videoContextMenu(card, extra: extra)
        case let .episode(epID):
            modifier(EpisodeMenu(epID: epID, extra: extra))
        }
    }
}

private struct EpisodeMenu: ViewModifier {
    let epID: Int
    let extra: [MenuAction]

    @Environment(Navigator.self) private var navigator: Navigator?

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("查看剧集", systemImage: "info.circle") { navigator?.push(.season(.episode(epID))) }
                .accessibilityIdentifier("menu.season")
            ForEach(extra) { action in
                Button(action.title, systemImage: action.systemImage, role: action.isDestructive ? .destructive : nil, action: action.perform)
                    .accessibilityIdentifier("menu.\(action.id)")
            }
        }
    }
}

extension HomeStageItem {
    /// `video.<bvid>` like every video lockup; `episode.<epid>` for an episode.
    var accessibilityID: String {
        switch target {
        case .video: "video.\(id)"
        case let .episode(epID): "episode.\(epID)"
        }
    }

    /// The cover at the stage's size: 800pt wide on a 1080p screen, decoded up to 1280 pixels.
    var stageCoverURL: URL? {
        cover.flatMap { URL(string: "\($0.absoluteString)@1280w_720h_1c.webp") }
    }
}
