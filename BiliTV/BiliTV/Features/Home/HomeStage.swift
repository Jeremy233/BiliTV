import SwiftUI
import BiliKit

/// The rows of the home screen, top to bottom.
enum HomeRow: Hashable {
    case stage, following, watchLater, live, grid
}

/// Where focus is on the home screen.
enum HomeFocus: Hashable {
    case stage(String)
    case login
    case shelf(HomeRow, String)
    case grid(String)

    var row: HomeRow {
        switch self {
        case .stage, .login: .stage
        case let .shelf(row, _): row
        case .grid: .grid
        }
    }
}

/// The top of the home screen: a typographic block on the left that follows the front cover, the
/// deck of covers on the right, page dots under the deck.
struct HomeStage: View {
    enum Kind: Equatable {
        /// 继续观看: unfinished videos and episodes.
        case resume
        /// 为你推荐: nothing to resume, or nobody signed in.
        case recommended
    }

    let items: [HomeStageItem]
    let kind: Kind
    let details: [String: HomeStageDetails]
    let front: String?
    /// Signed out: a 扫码登录 button under the text.
    let showsLogin: Bool
    /// Focus is on the stage. Otherwise the text and the dots fade and the deck dims, so the row that
    /// has focus below leads; the deck stays in place, so focus can come back to it.
    let isLit: Bool
    var focus: FocusState<HomeFocus?>.Binding
    let play: (HomeStageItem) -> Void
    let menu: (HomeStageItem) -> [MenuAction]
    let login: () -> Void

    var body: some View {
        let current = items.first { $0.id == front } ?? items[0]
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 34) {
                StageText(item: current, kind: kind, details: details[current.id])
                if showsLogin {
                    Button("扫码登录", systemImage: "qrcode", action: login)
                        .primaryAction()
                        .focused(focus, equals: .login)
                        .accessibilityIdentifier("home.login")
                }
            }
            .padding(.leading, Theme.Metrics.safeH)
            .padding(.top, HomeStageMetrics.textTop)
            .opacity(isLit ? 1 : 0)
            // Left from the first cover reaches the login button under the text. Only then: an empty
            // section above the shelves would swallow Up.
            .modifier(FocusSectionIf(showsLogin))

            HomeStageDeck(items: items, front: current.id, isLit: isLit, focus: focus, play: play, menu: menu)
                // Coming into the deck lands on the front cover, not on whatever cover is straight
                // ahead: the ones already passed sit invisibly to its left.
                .defaultFocus(focus, .stage(current.id), priority: .userInitiated)
                .focusSection()
                .padding(.leading, HomeStageMetrics.deckLeading)
                .padding(.top, HomeStageMetrics.deckTop)

            if items.count > 1 {
                PageDots(count: items.count, current: items.firstIndex(of: current) ?? 0)
                    .padding(.leading, HomeStageMetrics.deckLeading)
                    .padding(.top, HomeStageMetrics.dotsTop)
                    .opacity(isLit ? 1 : 0)
            }
        }
        .frame(width: Theme.Metrics.screenWidth, alignment: .topLeading)
        // The whole width, so Up from anywhere in the row below finds the stage, not only under the deck.
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.stage")
    }
}

/// `.focusSection()` when `isOn`.
private struct FocusSectionIf: ViewModifier {
    let isOn: Bool

    init(_ isOn: Bool) { self.isOn = isOn }

    func body(content: Content) -> some View {
        if isOn { content.focusSection() } else { content }
    }
}

/// The text block of the stage. When the front cover changes, the old text lifts away quickly and the
/// new lines rise in one after another.
private struct StageText: View {
    let item: HomeStageItem
    let kind: HomeStage.Kind
    let details: HomeStageDetails?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            StageLines(item: item, kind: kind, details: details)
                .id(item.id)
                .transition(.asymmetric(insertion: .identity,
                                        removal: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -14))))
        }
        .frame(width: HomeStageMetrics.textWidth, height: kind == .resume ? 430 : 372, alignment: .topLeading)
        .animation(.easeOut(duration: 0.13), value: item.id)
    }
}

private struct StageLines: View {
    let item: HomeStageItem
    let kind: HomeStage.Kind
    let details: HomeStageDetails?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kicker.modifier(Rise(line: 0, shown: shown, reduceMotion: reduceMotion))
            Text(HomeFormat.stageTitle(item.title))
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .padding(.top, 18)
                .modifier(Rise(line: 1, shown: shown, reduceMotion: reduceMotion))
            // Kept in place while the detail page loads, so the lines under it do not jump.
            if let series = item.subtitle ?? details?.series ?? details?.published.map(HomeFormat.publishedLine)
                ?? (kind == .resume ? " " : nil) {
                Text(series)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 14)
                    .modifier(Rise(line: 2, shown: shown, reduceMotion: reduceMotion))
            }
            owner
                .padding(.top, 22)
                .modifier(Rise(line: 3, shown: shown, reduceMotion: reduceMotion))
            position
                .padding(.top, 24)
                .modifier(Rise(line: 4, shown: shown, reduceMotion: reduceMotion))
            hint
                .padding(.top, 28)
                .modifier(Rise(line: 5, shown: shown, reduceMotion: reduceMotion))
        }
        .animation(.easeOut(duration: 0.3), value: details)
        .onAppear { shown = true }
    }

    private var kicker: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Theme.Palette.accent)
                .frame(width: 10, height: 10)
                .shadow(color: Theme.Palette.accent, radius: 9)
            Text(kind == .resume ? "继续观看" : "为你推荐")
                .fontWeight(.semibold)
                .tracking(4)
            if kind == .resume, let line = HomeFormat.resumeLine(device: item.device, viewedAt: item.viewedAt, progress: item.progress) {
                Text(line).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
    }

    @ViewBuilder private var owner: some View {
        let views = details?.views ?? item.card?.viewsText.map { "\($0) 播放" }
        HStack(spacing: 16) {
            if let name = item.ownerName {
                if item.ownerFace != nil { AvatarImage(url: item.ownerFace.flatMap(Self.face), size: 46) }
                Text(name).fontWeight(.semibold)
            } else if let badge = item.badge {
                Label(badge, systemImage: "tv").fontWeight(.semibold)
            }
            if let views { Text(views).foregroundStyle(.secondary) }
        }
        .font(.body)
        .lineLimit(1)
    }

    @ViewBuilder private var position: some View {
        if kind == .resume, let progress = item.progress, let duration = item.duration, let fraction = item.fraction {
            HStack(spacing: 20) {
                ProgressBar(value: fraction).frame(width: 440)
                Text(HomeFormat.remaining(progress: progress, duration: duration)).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.caption)
        } else if let duration = item.duration {
            Label(BiliFormat.duration(duration), systemImage: "clock")
                .monospacedDigit()
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var hint: some View {
        HStack(spacing: 12) {
            Image(systemName: "return")
            Text(kind == .resume ? "按下继续播放" : "按下开始播放")
            Text(kind == .resume ? "长按查看更多操作" : "按播放键换一批")
                .foregroundStyle(.tertiary)
                .padding(.leading, 18)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// Avatars from Bilibili's image service at the size they are shown.
    private static func face(_ url: URL) -> URL? {
        URL(string: "\(url.absoluteString)@96w_96h_1c.webp")
    }
}

/// One line of the stage text rising into place: up 24pt and in, 0.62 s each, 40 ms apart.
private struct Rise: ViewModifier {
    let line: Int
    let shown: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 24)
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.62).delay(0.12 + Double(line) * 0.04), value: shown)
    }
}

/// The watched part of the front item, as a rounded bar.
private struct ProgressBar: View {
    let value: Double

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.2))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(Theme.Palette.accent).frame(width: proxy.size.width * min(1, max(0, value)))
                }
            }
            .frame(height: 5)
    }
}

/// Which cover of the deck is in front: the current dot is a longer white bar.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Color.white : Color.white.opacity(0.28))
                    .frame(width: index == current ? 36 : 10, height: 10)
            }
        }
        .animation(Theme.Motion.spring, value: current)
        .accessibilityHidden(true)
    }
}

/// The stage while it loads: the text block and the deck as placeholders, pulsing with the clock.
struct HomeStageSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    bar(width: 230, height: 26)
                    bar(width: 660, height: 62).padding(.top, 28)
                    bar(width: 430, height: 62).padding(.top, 18)
                    bar(width: 320, height: 30).padding(.top, 30)
                    bar(width: 380, height: 40).padding(.top, 24)
                    bar(width: 440, height: 8).padding(.top, 36)
                }
                .padding(.leading, Theme.Metrics.safeH)
                .padding(.top, HomeStageMetrics.textTop)

                ZStack {
                    ForEach([2, 1, 0], id: \.self) { place in
                        let pose = HomeDeckPose(place: CGFloat(place))
                        RoundedRectangle(cornerRadius: HomeStageMetrics.cardRadius, style: .continuous)
                            .fill(Color.white.opacity(0.07 * pose.brightness))
                            .frame(width: HomeStageMetrics.card.width, height: HomeStageMetrics.card.height)
                            .scaleEffect(pose.scale)
                            .offset(x: pose.x)
                    }
                }
                .padding(.leading, HomeStageMetrics.deckLeading)
                .padding(.top, HomeStageMetrics.deckTop)
            }
            .frame(width: Theme.Metrics.screenWidth, height: HomeStageMetrics.dotsTop, alignment: .topLeading)
            .opacity(reduceMotion ? 1 : 0.725 + 0.275 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.9))
        }
        .accessibilityElement()
        .accessibilityIdentifier("home.loading")
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: width, height: height)
    }
}
