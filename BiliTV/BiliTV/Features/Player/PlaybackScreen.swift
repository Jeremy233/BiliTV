import SwiftUI
import AVKit
import BiliKit

/// The player for videos and episodes: the system player, with the cover art while the first
/// frame loads, the error and "cannot play here" states, the sheets and the end of an item.
struct PlaybackScreen: View {
    let request: PlayRequest

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows
    @Environment(PlayerCoordinator.self) private var coordinator
    @State private var session: PlaybackSession?

    var body: some View {
        ZStack {
            Color.black
            if let session { PlaybackStage(session: session) }
        }
        .ignoresSafeArea()
        .task { await open() }
        .onDisappear {
            // In picture in picture the session goes on without its cover.
            guard let session, !session.isInPictureInPicture else { return }
            Task { await session.close() }
        }
    }

    private func open() async {
        guard session == nil, let target = PlaybackTarget(request.kind) else { return }
        if let restoring = PlaybackSessions.restoring, restoring.request.id == request.id {
            PlaybackSessions.restoring = nil
            session = restoring
            try? await Task.sleep(for: .milliseconds(300))
            restoring.didRestore()
            return
        }
        // Another video replaces the one in picture in picture.
        if let parked = PlaybackSessions.parked {
            PlaybackSessions.parked = nil
            await parked.close()
        }
        let s = PlaybackSession(request: request, target: target, services: services, account: account, follows: follows,
                                coordinator: coordinator)
        session = s
        s.start()
    }
}

/// The session's current phase on screen.
private struct PlaybackStage: View {
    @Bindable var session: PlaybackSession

    var body: some View {
        ZStack {
            switch session.phase {
            case let .failed(message):
                PlaybackProblem(session: session, kicker: "播放出错", message: message, canRetry: true)
            case let .unavailable(reason):
                PlaybackProblem(session: session, kicker: "无法在这里播放", message: reason, canRetry: false)
            case .preparing, .playing:
                PlayerContainer(session: session)
                    .ignoresSafeArea()
                    .fullScreenCover(isPresented: endingShown) {
                        PlaybackEndView(session: session)
                            .presentationBackground(.clear)
                    }
                if !session.showsPicture {
                    LoadingCurtain(session: session)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.45), value: session.showsPicture)
        .fullScreenCover(isPresented: $session.showsLogin) {
            LoginSheet().playerEnvironment(session)
        }
        // Before the first frame and in the error states, Back leaves the player. While playing the
        // system player handles it: the first press hides its controls, the next one comes here.
        .onExitCommand(perform: session.phase == .playing && session.showsPicture ? nil : { session.coordinator.stop() })
    }

    /// The end of an item shows once no sheet is open.
    private var endingShown: Binding<Bool> {
        Binding(get: { session.ending != nil && !session.showsLogin && session.phase == .playing },
                set: { if !$0 { session.dismissEnding() } })
    }
}

/// The system `AVPlayerViewController` the session configured.
private struct PlayerContainer: UIViewControllerRepresentable {
    let session: PlaybackSession

    func makeUIViewController(context: Context) -> AVPlayerViewController { session.controller }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

/// The artwork the player zoomed out of, full screen, until the first frame is ready.
private struct LoadingCurtain: View {
    let session: PlaybackSession

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            // What the card was showing, which is in memory: there from the first frame, under the
            // full-size artwork. The request's own cover is preferred to the one that arrives with
            // the details, so the picture is not swapped half-way.
            if let thumbnail = session.request.thumbnail.flatMap({ ImagePipeline.shared.cachedVariant(of: $0) }) {
                Color.clear.overlay { Image(uiImage: thumbnail.image).resizable().scaledToFill() }.clipped()
            }
            RemoteImage(url: session.loading.cover ?? session.cover, maxPixel: 1920, showsPlaceholder: false)
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0.35),
                                           .init(color: .black.opacity(0.85), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: 14) {
                if let subtitle = session.subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.white.opacity(0.64)).lineLimit(1)
                }
                Text(session.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 16) {
                    ProgressView()
                    Text("正在加载").font(.callout).foregroundStyle(.white.opacity(0.64))
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.bottom, 96)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.loading")
    }
}

/// Playback failed, or this episode cannot be played here: the reason over the blurred artwork.
private struct PlaybackProblem: View {
    let session: PlaybackSession
    let kicker: String
    let message: String
    let canRetry: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            RemoteImage(url: session.cover, maxPixel: 480)
                .blur(radius: 40, opaque: true)
                .opacity(0.85)
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0), .init(color: .black.opacity(0.92), location: 0.75)],
                                   startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: 18) {
                Label(kicker, systemImage: canRetry ? "exclamationmark.triangle.fill" : "lock.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.64))
                Text(session.title.isEmpty ? "这个视频" : session.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                if let subtitle = session.subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.white.opacity(0.64)).lineLimit(1)
                }
                Text(message)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.82))
                    .accessibilityIdentifier("player.problem")
                HStack(spacing: 24) {
                    if canRetry {
                        Button("重试") { session.retry() }
                            .primaryAction()
                            .accessibilityIdentifier("player.retry")
                    }
                    Button("关闭") { session.coordinator.stop() }
                        .accessibilityIdentifier("player.close")
                }
                .padding(.top, 18)
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.bottom, 120)
        }
        .ignoresSafeArea()
    }
}

/// The picture's format ("杜比视界 · 4K · 60 帧") at the top left while the controls show; it
/// flashes when the format changes.
struct PlayerFormatTag: View {
    let session: PlaybackSession
    @State private var flashing = false
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = session.prepared?.formatTag
        Text(text ?? "")
            .font(.caption2.weight(.semibold))
            .tracking(1)
            .monospacedDigit()
            .foregroundStyle(lit ? Color(white: 0.04) : .white)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Color.white.opacity(lit ? 0.9 : 0), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.55), lineWidth: 1.5) }
            .scaleEffect(lit && !reduceMotion ? 1.12 : 1, anchor: .leading)
            .opacity(text != nil && (session.transportBarVisible || flashing) && session.showsPicture ? 1 : 0)
            .animation(.easeOut(duration: 0.35), value: session.transportBarVisible)
            .onChange(of: session.formatFlash) { flash() }
    }

    private func flash() {
        flashing = true
        lit = true
        withAnimation(.easeOut(duration: 0.9)) { lit = false }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.easeOut(duration: 0.35)) { flashing = false }
        }
    }
}

/// The statistics overlay (更多 › 统计信息).
struct StatsOverlay: View {
    @ObservedObject var monitor: PlaybackStatsMonitor

    var body: some View {
        let s = monitor.stats
        VStack(alignment: .leading, spacing: 6) {
            row("Requested", s.requested)
            row("BTR", s.btr)
            row("Resolution", s.resolution)
            row("Video range", s.videoRange)
            row("Codec", s.codec)
            row("Audio", s.audio)
            row("Frame rate", s.frameRate)
            row("Indicated", s.indicatedBitrate)
            row("Observed", s.observedBitrate)
            row("Stalls", "\(s.stalls)")
            row("Dropped frames", "\(s.droppedFrames)")
            row("Buffer ahead", s.bufferAhead)
            row("Display criteria", s.displayCriteria)
            row("Status", s.status)
        }
        .font(.system(size: 22, design: .monospaced))
        .padding(20)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(.white)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.white.opacity(0.6)).frame(width: 230, alignment: .leading)
            Text(value)
        }
    }
}
