import SwiftUI
import BiliKit

// Controls inside the player's info panel and on the detail page. The panel itself is the system's
// glass, and glass never sits on glass (SPEC 2), so these use translucent fills. Focus is the
// prototype's lens: the fill turns white with dark text and the control grows on a spring.

enum PlayerPanelPalette {
    /// Text on the focus lens.
    static let lensInk = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)
    /// An action that is on (liked, favourited): pink on the dark fill, deeper pink on the lens.
    static let on = Color(red: 1, green: 143 / 255, blue: 176 / 255)
    static let onLens = Color(red: 197 / 255, green: 36 / 255, blue: 92 / 255)
    /// Time marks in comments and summaries.
    static let timeMark = Color(red: 1, green: 169 / 255, blue: 193 / 255)
}

/// The card a tab of the info panel draws. On tvOS 26 the panel hangs from the top of the screen:
/// the system draws the tab row and leaves the area below it (the content's width, down to the
/// bottom margin) to the tab, centring smaller content in it. So a tab fills that area and draws
/// its glass card at the top, right under the tabs, as the system's own tabs do.
struct PlayerPanelCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: PlayerPanelMetrics.width, height: PlayerPanelMetrics.height, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: 34, style: .continuous))
            .glassEffect(.regular, in: .rect(cornerRadius: 34, style: .continuous))
            .frame(width: PlayerPanelMetrics.width, height: PlayerPanelMetrics.areaHeight, alignment: .top)
    }
}

enum PlayerPanelMetrics {
    static let width: CGFloat = 1760
    /// The area the system leaves under its tab row (measured on tvOS 26: y 213 to 1030).
    static let areaHeight: CGFloat = 817
    static let height: CGFloat = 560
    /// Inset of the content from the card's edges.
    static let inset: CGFloat = 56
}

/// A capsule button with a translucent fill: 点赞, 投币, 收藏, 关注 …
struct PlayerPanelButtonStyle: ButtonStyle {
    var isOn = false
    var height: CGFloat = 76
    /// When the 一键三连 ring started: it fills clockwise from the top over `PlayerTripleRing.duration`.
    var ringStart: Date? = nil
    /// Called as the remote's Select goes down and up, for press-and-hold gestures.
    var onPress: ((Bool) -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        PanelButtonBody(configuration: configuration, isOn: isOn, height: height, ringStart: ringStart, onPress: onPress)
    }

    private struct PanelButtonBody: View {
        let configuration: Configuration
        let isOn: Bool
        let height: CGFloat
        let ringStart: Date?
        let onPress: ((Bool) -> Void)?
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(isOn ? (focused ? PlayerPanelPalette.onLens : PlayerPanelPalette.on) : (focused ? PlayerPanelPalette.lensInk : .white))
                .padding(.horizontal, 30)
                .frame(height: height)
                .background(Capsule().fill(focused ? Color.white.opacity(0.93) : Color.white.opacity(0.12)))
                .overlay { if let ringStart { PlayerTripleRing(start: ringStart) } }
                .scaleEffect(focused ? (configuration.isPressed ? 1.02 : 1.07) : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 20, y: 16)
                .animation(Theme.Motion.spring, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in onPress?(pressed) }
        }
    }
}

/// The ring of 一键三连 around a button: an accent arc filling clockwise from the top, driven by the
/// clock from `start`.
struct PlayerTripleRing: View {
    let start: Date
    static let duration = 1.2

    var body: some View {
        TimelineView(.animation) { timeline in
            let p = min(1, max(0, timeline.date.timeIntervalSince(start) / Self.duration))
            Capsule()
                .inset(by: -8)
                .stroke(AngularGradient(stops: [.init(color: Theme.Palette.accent, location: 0),
                                                .init(color: Theme.Palette.accent, location: p),
                                                .init(color: .clear, location: p)],
                                        center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                        lineWidth: 4)
        }
        .allowsHitTesting(false)
    }
}

/// A rounded card that lifts a little when focused: comments, the uploader, summary points.
struct PlayerPanelCardStyle: ButtonStyle {
    var cornerRadius: CGFloat = 28
    var focusedScale: CGFloat = 1.025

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
                    .fill(Color.white.opacity(focused ? 0.2 : 0.07)))
                .scaleEffect(focused ? (configuration.isPressed ? focusedScale - 0.01 : focusedScale) : 1)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 22, y: 18)
                .animation(Theme.Motion.spring, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// A position in the video, as the accent-tinted pill comments and summaries show it.
struct PlayerTimeMark: View {
    let seconds: Int

    var body: some View {
        Text(BiliFormat.playerClockText(seconds))
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(PlayerPanelPalette.timeMark)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Theme.Palette.accent.opacity(0.24), in: .capsule)
    }
}

/// The animated equaliser on "正在播放", driven by the clock (never a repeat-forever animation).
struct PlayerNowPlayingBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(alignment: .center, spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .frame(width: 4, height: 14 * (reduceMotion ? 0.7 : 0.35 + 0.65 * abs(sin(t * 3.4 + Double(i) * 1.05))))
                    }
                }
                .frame(height: 14)
            }
            Text("正在播放").font(.system(size: 21, weight: .bold))
        }
        .foregroundStyle(Theme.Palette.onAccent)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Theme.Palette.accent, in: .capsule)
    }
}

extension BiliFormat {
    /// 245 → "04:05", as time marks are written.
    fileprivate static func playerClockText(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
