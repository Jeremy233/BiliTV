import SwiftUI
import BiliKit

// The surfaces and controls of the player's info panel, its sheets and the detail page. A tab of
// the panel is one glass card; nothing on it is glass again (SPEC 2), so its buttons and rows are
// translucent fills. Focus is the system's own look: the fill turns white with dark text and the
// control lifts, on the snap curve, never bouncing.

enum PlayerPanelPalette {
    /// Text on a focused, white control.
    static let ink = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)
    /// The fill of a button or a row at rest, on the panel's glass. A little brighter than
    /// `Theme.Palette.surface`, which is drawn on black.
    static let fill = Color.white.opacity(0.12)
    /// The fill of a focused row, which keeps its white text.
    static let fillFocused = Color.white.opacity(0.22)
    /// A sheet over the panel (a comment with its replies, the folder picker, the share code):
    /// solid, as glass never sits on glass.
    static let sheet = Color(white: 0.11)
}

enum PlayerPanelMetrics {
    /// Width of a tab's card: the width the system gives a tab under its tab row.
    static let width: CGFloat = 1760
    /// The area the system leaves under its tab row (tvOS 26: y 213 to 1030). Smaller content
    /// would be centred in it, so a tab fills it and draws its card at the top, as the system's own
    /// tabs sit right under the tab row.
    static let areaHeight: CGFloat = 817
    static let top: CGFloat = 213
    /// The tallest a card gets: 简介 and 评论 scroll inside it beyond this.
    static let listHeight: CGFloat = 760
    /// Inset of the content from the card's edges.
    static let inset: CGFloat = 60
    /// Width of a video in a row: four fit in the card.
    static let lockupWidth: CGFloat = 380
    /// Width of text to read (a description, a column of comments): about forty characters a line,
    /// easy to follow from the sofa.
    static let readingWidth: CGFloat = 1320
    static let radius: CGFloat = 28
    /// How dark the picture gets while one of the app's tabs is open.
    static let dim: CGFloat = 0.5
}

/// The card a tab of the info panel draws: one glass surface right under the system's tab row,
/// as tall as its content.
struct PlayerPanelCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: PlayerPanelMetrics.width, alignment: .topLeading)
            // At its own height: a lazy row (选集 past two dozen episodes) takes all the height it is
            // offered, and the glass took the whole area with it.
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(.rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
            .glassEffect(.regular, in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
            .frame(width: PlayerPanelMetrics.width, height: PlayerPanelMetrics.areaHeight, alignment: .top)
    }
}

/// The content of a card that scrolls once it is taller than `PlayerPanelMetrics.listHeight`:
/// shorter, the card keeps to the content (the scroll view takes its ideal height, its content's,
/// up to the limit).
struct PlayerPanelScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Some of the content lies below the card's edge: the last lines fade into the edge instead of
    /// being cut across (signed out, 评论's 扫码登录 line was cut in half).
    @State private var moreBelow = false

    var body: some View {
        ScrollView { content() }
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height > 4
            } action: { _, more in
                moreBelow = more
            }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(moreBelow ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 72)
                }
                // Lifted items reach past the scroll view on the other three sides; the card clips them.
                .padding(EdgeInsets(top: -60, leading: -60, bottom: 0, trailing: -60))
            }
            .animation(Theme.Motion.fade, value: moreBelow)
            .frame(maxHeight: PlayerPanelMetrics.listHeight)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A capsule button with a translucent fill: 点赞, 投币, 收藏, 关注, 重试 inside the player.
struct PlayerPanelButtonStyle: ButtonStyle {
    var height: CGFloat = 72
    /// When the 一键三连 ring started: it closes clockwise from the top over `PlayerTripleRing.duration`.
    var ringStart: Date? = nil
    /// Called as the remote's Select goes down and up, for press-and-hold gestures.
    var onPress: ((Bool) -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        PanelButtonBody(configuration: configuration, height: height, ringStart: ringStart, onPress: onPress)
    }

    private struct PanelButtonBody: View {
        let configuration: Configuration
        let height: CGFloat
        let ringStart: Date?
        let onPress: ((Bool) -> Void)?
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .font(Theme.Typography.button)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(focused ? PlayerPanelPalette.ink : Theme.Palette.primaryText)
                .padding(.horizontal, 32)
                .frame(height: height)
                .background(Capsule().fill(focused ? Color.white : PlayerPanelPalette.fill))
                .overlay { if let ringStart { PlayerTripleRing(start: ringStart) } }
                .scaleEffect(focused ? (configuration.isPressed ? 1.03 : 1.07) : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 18, y: 12)
                .animation(Theme.Motion.snap, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in onPress?(pressed) }
        }
    }
}

/// The ring of 一键三连 around a button: an accent arc (progress, SPEC 3.1) closing clockwise from
/// the top, at an even pace.
struct PlayerTripleRing: View {
    let start: Date
    static let duration = 1.2
    @State private var progress = 0.0

    var body: some View {
        RingPath()
            .trim(from: 0, to: progress)
            .stroke(Theme.Palette.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .padding(-8)
            .allowsHitTesting(false)
            .onAppear {
                // Already part-way when the button is redrawn during the hold.
                let elapsed = Date().timeIntervalSince(start)
                progress = min(1, elapsed / Self.duration)
                withAnimation(.linear(duration: max(0, Self.duration - elapsed))) { progress = 1 }
            }
    }

    /// A capsule's outline from the middle of its top edge, clockwise.
    private struct RingPath: Shape {
        func path(in rect: CGRect) -> Path {
            let r = min(rect.width, rect.height) / 2
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.midY), radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.midY), radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()
            return p
        }
    }
}

/// A row of a list in the panel: comments, the description, the points of the AI summary, the
/// folders of the picker. Quiet at rest, so a list reads as text; focused, it gets a translucent
/// fill and lifts a little, keeping its white text.
struct PlayerPanelCardStyle: ButtonStyle {
    var cornerRadius: CGFloat = 24
    var focusedScale: CGFloat = 1.015

    func makeBody(configuration: Configuration) -> some View {
        PanelCardBody(configuration: configuration, cornerRadius: cornerRadius, focusedScale: focusedScale)
    }

    private struct PanelCardBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let focusedScale: CGFloat
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(focused ? PlayerPanelPalette.fillFocused : .clear))
                .scaleEffect(focused ? (configuration.isPressed ? focusedScale - 0.01 : focusedScale) : 1)
                .animation(Theme.Motion.snap, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// A position in the video, as comments and the AI summary show it: a neutral chip.
struct PlayerTimeMark: View {
    let seconds: Int

    var body: some View {
        Text(BiliFormat.playerClockText(seconds))
            .font(Theme.Typography.meta.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.Palette.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(PlayerPanelPalette.fill, in: .capsule)
    }
}

extension BiliFormat {
    /// 245 → "04:05", as time marks are written.
    fileprivate static func playerClockText(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

extension View {
    /// The QR login over the control that asked for it: when it closes, focus is back on that
    /// control. A login that succeeds reloads what depends on the account (`PlaybackSession`).
    func playerLogin(isPresented: Binding<Bool>) -> some View {
        fullScreenCover(isPresented: isPresented) { LoginSheet() }
    }
}
