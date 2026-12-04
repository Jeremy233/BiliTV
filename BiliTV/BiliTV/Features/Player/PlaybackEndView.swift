import SwiftUI
import BiliKit

/// The end of an item, over the picture: the "接下来播放" card in its last seconds, or 播放结束 when
/// nothing follows, autoplay is off, or the card was turned down.
struct PlaybackEndView: View {
    let session: PlaybackSession

    var body: some View {
        Group {
            switch session.ending {
            case let .nextUp(next, countdown)?:
                NextUpCard(next: next, countdown: countdown, play: session.playUpNext)
            case .finished?:
                FinishedView(session: session)
            case nil:
                Color.clear
            }
        }
        // Back on the card turns it down; on 播放结束 it leaves the player. Also from 重播, a glass
        // button, which would otherwise take Back to close this cover alone.
        .background(PlayerBackCatcher(action: back))
        // Leaving from here, this cover fades out with the player under it.
        .opacity(session.coordinator.isLeaving ? 0 : 1)
        .animation(.easeIn(duration: 0.22), value: session.coordinator.isLeaving)
    }

    private func back() {
        switch session.ending {
        case .nextUp?: session.cancelUpNext()
        case .finished?: session.coordinator.stop()
        case nil: break
        }
    }
}

/// Bottom right: the thumbnail, the title and a ring that closes as the item ends (SPEC 6.14). It
/// comes in from 24 pt to the right (glide). Select plays it now; Back turns it down.
private struct NextUpCard: View {
    let next: PlayerNextUp
    /// Seconds until the next item starts: the ring closes at an even pace over them.
    let countdown: Double
    let play: () -> Void

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: play) {
            HStack(spacing: 28) {
                RemoteImage(url: next.cover, maxPixel: 512)
                    .frame(width: 256, height: 144)
                    .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text("接下来播放")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.secondaryText)
                    Text(next.title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CountdownRing(seconds: countdown)
                    .frame(width: 72, height: 72)
            }
            .padding(20)
            .padding(.trailing, 12)
            .frame(width: 780)
        }
        .buttonStyle(NextUpButtonStyle())
        .accessibilityIdentifier("player.nextUp")
        .offset(x: shown || reduceMotion ? 0 : 24)
        .opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, Theme.Metrics.safeH)
        .padding(.bottom, Theme.Metrics.safeV + 36)
        .ignoresSafeArea()
        .onAppear { withAnimation(Theme.Motion.glide) { shown = true } }
    }
}

/// The card is a control over the picture, so it is glass (SPEC 2). It always has focus; pressing
/// sinks it a little.
private struct NextUpButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A white arc that closes over `seconds`, at an even pace, around the play symbol.
private struct CountdownRing: View {
    let seconds: Double
    @State private var progress = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.22), lineWidth: 5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "play.fill")
                .font(.body.weight(.bold))
                .foregroundStyle(Theme.Palette.primaryText)
        }
        .onAppear { withAnimation(.linear(duration: seconds)) { progress = 1 } }
    }
}

/// 播放结束: the title, 重播 (the screen's primary button) and 返回, and a row of recommendations
/// under them, over the last frame dimmed almost to black.
private struct FinishedView: View {
    let session: PlaybackSession
    @State private var shown = false
    @FocusState private var replayFocused: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Dark enough at the bottom that nothing of the system's transport bar shows through.
            LinearGradient(stops: [.init(color: .black.opacity(0.8), location: 0), .init(color: .black.opacity(0.985), location: 0.45)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 64) {
                VStack(alignment: .leading, spacing: 36) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("播放结束")
                            .font(Theme.Typography.heroTitle)
                            .foregroundStyle(Theme.Palette.primaryText)
                        Text(session.title)
                            .font(.body)
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .lineLimit(1)
                    }
                    HStack(spacing: 24) {
                        Button { session.replay() } label: { Label("重播", systemImage: "arrow.counterclockwise") }
                            .primaryAction()
                            .focused($replayFocused)
                            .accessibilityIdentifier("player.replay")
                        Button { session.coordinator.stop() } label: { Label("返回", systemImage: "chevron.backward") }
                            .accessibilityIdentifier("player.exit")
                    }
                    .focusSection()
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                recommendations
            }
            .padding(.bottom, Theme.Metrics.safeV)
            .opacity(shown ? 1 : 0)
        }
        .defaultFocus($replayFocused, true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.finished")
        .onAppear { withAnimation(Theme.Motion.fade) { shown = true } }
    }

    /// For a video, its related videos; for an episode, the season's episodes.
    @ViewBuilder private var recommendations: some View {
        if case .episode = session.target, let list = session.episodeList {
            PlayerEpisodeRow(title: list.title, note: list.note, items: list.items) {
                session.play($0.target, title: $0.title, cover: $0.cover)
            }
        } else if let related = session.detail?.related, !related.isEmpty {
            Shelf("推荐", name: "playerRelated", items: Array(related.prefix(12))) { card in
                VideoLockup(model: LockupModel(card)) {
                    session.play(.video(bvid: card.bvid, page: 1), title: card.title, cover: card.cover)
                }
            }
        }
    }
}
