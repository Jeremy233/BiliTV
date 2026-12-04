import SwiftUI
import BiliKit

/// The end of an item, over its last frame: the "接下来播放" card with its countdown, or, when
/// nothing follows or autoplay is off, the related row with 重播.
struct PlaybackEndView: View {
    let session: PlaybackSession

    var body: some View {
        switch session.ending {
        case let .nextUp(next, deadline)?:
            NextUpCard(next: next, deadline: deadline, play: session.playUpNext)
                .onExitCommand { session.cancelUpNext() }
        case .finished?:
            FinishedView(session: session)
                .onExitCommand { session.coordinator.stop() }
        case nil:
            Color.clear
        }
    }
}

/// Bottom right, above where the transport bar sits: thumbnail, title and the five-second ring.
/// Select plays it now; Back cancels.
private struct NextUpCard: View {
    let next: PlayerNextUp
    let deadline: Date
    let play: () -> Void

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()
            Button(action: play) {
                HStack(spacing: 22) {
                    RemoteImage(url: next.cover, maxPixel: 448)
                        .frame(width: 224, height: 126)
                        .clipShape(.rect(cornerRadius: 20, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("接下来播放")
                            .font(.caption2.weight(.semibold))
                            .tracking(2.5)
                            .foregroundStyle(.white.opacity(0.64))
                        Text(next.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("按确认立即播放，按返回取消")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.64))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    CountdownRing(deadline: deadline, duration: 5)
                        .frame(width: 64, height: 64)
                }
                .padding(.leading, 20)
                .padding(.trailing, 26)
                .padding(.vertical, 20)
                .frame(width: 720)
            }
            .buttonStyle(NextUpButtonStyle())
            .accessibilityIdentifier("player.nextUp")
            .padding(.trailing, Theme.Metrics.safeH)
            .padding(.bottom, 262)
            // With Reduce Motion the card only fades in.
            .offset(y: shown || reduceMotion ? 0 : 40)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96, anchor: .bottomTrailing)
            .opacity(shown ? 1 : 0)
        }
        .onAppear { withAnimation(Theme.Motion.spring) { shown = true } }
    }
}

/// The card is glass over the picture; focus lifts it a little, as a system control.
private struct NextUpButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration)
    }

    private struct CardBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 38, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.98 : (focused ? 1.04 : 1))
                .shadow(color: .black.opacity(focused ? 0.45 : 0.2), radius: 30, y: 18)
                .animation(Theme.Motion.spring, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// A white arc that closes over `duration` seconds before `deadline`, driven by the clock.
private struct CountdownRing: View {
    let deadline: Date
    let duration: Double

    var body: some View {
        TimelineView(.animation) { timeline in
            let progress = min(1, max(0, 1 - deadline.timeIntervalSince(timeline.date) / duration))
            ZStack {
                Circle().stroke(Color.white.opacity(0.22), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "play.fill").font(.caption.weight(.bold))
            }
        }
    }
}

/// Nothing follows: 重播 and, for a video, its related row.
private struct FinishedView: View {
    let session: PlaybackSession

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Dark enough to put the system's transport bar out of the way.
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .black.opacity(0.94), location: 0.5)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("播放结束").font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(0.64))
                    Text(session.title).font(.title3.weight(.semibold)).lineLimit(1)
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                HStack(spacing: 24) {
                    Button { session.replay() } label: { Label("重播", systemImage: "arrow.counterclockwise") }
                        .primaryAction()
                        .accessibilityIdentifier("player.replay")
                    Button { session.coordinator.stop() } label: { Label("退出播放", systemImage: "xmark") }
                        .accessibilityIdentifier("player.exit")
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                .focusSection()
                if case .episode = session.target, let list = session.episodeList {
                    PlayerEpisodeRow(title: list.title, note: list.note, items: list.items, cardWidth: 360) {
                        session.play($0.target, title: $0.title, cover: $0.cover)
                    }
                } else if let related = session.detail?.related, !related.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("相关推荐").font(.headline).padding(.horizontal, Theme.Metrics.safeH)
                        PlayerVideoRow(cards: Array(related.prefix(12)), width: 360) {
                            session.play(.video(bvid: $0.bvid, page: 1), title: $0.title, cover: $0.cover)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.finished")
    }
}
