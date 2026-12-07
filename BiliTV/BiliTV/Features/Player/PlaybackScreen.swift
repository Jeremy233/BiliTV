import SwiftUI
import AVKit
import BiliKit

/// The player for videos and episodes: the system player, with the poster while the first frame
/// loads, the error and "cannot play here" states, the sheets and the end of an item.
struct PlaybackScreen: View {
    let request: PlayRequest

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows
    @Environment(PlayerCoordinator.self) private var coordinator
    @Environment(Navigator.self) private var navigator: Navigator?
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
                                coordinator: coordinator, navigator: navigator)
        session = s
        s.start()
    }
}

/// The session's current phase on screen: the system player, with the poster over it until the
/// first frame, and in place of it when the item cannot play.
private struct PlaybackStage: View {
    @Bindable var session: PlaybackSession

    var body: some View {
        ZStack {
            if session.phase.isUnderWay {
                PlayerContainer(session: session)
                    .ignoresSafeArea()
                    .fullScreenCover(isPresented: endingShown) {
                        PlaybackEndView(session: session)
                            .presentationBackground(.clear)
                    }
            }
            // One poster from the way in to the first frame, and on through a failure, so the
            // title stays where it is. It stays in place and only fades: removed with a transition,
            // it vanished in one frame when the picture came (the hard cut of 0.1).
            PlaybackPoster(session: session, shown: posterShown)
                .opacity(posterShown ? 1 : 0)
                .animation(Theme.Motion.fade, value: posterShown)
                .allowsHitTesting(posterShown)
        }
        .fullScreenCover(isPresented: $session.showsLogin) {
            LoginSheet().playerEnvironment(session)
        }
        .onChange(of: session.account.isLoggedIn) { session.accountChanged() }
        // With the system player on screen Back goes to it first (`PlayerContainerController`). In
        // its place (a failure, or an episode that cannot play here) Back leaves, also from the
        // glass button that has focus.
        .background(BackCatcher(isActive: !session.phase.isUnderWay && !session.showsLogin) { session.coordinator.stop() })
    }

    /// Until the first frame plays, and in place of the player when the item cannot play.
    private var posterShown: Bool { !session.showsPicture || !session.phase.isUnderWay }

    /// The end of an item shows over the picture once no sheet is open.
    private var endingShown: Binding<Bool> {
        Binding(get: { session.ending != nil && !session.showsLogin && session.phase == .playing },
                set: { if !$0 { session.endingWentAway() } })
    }
}

private extension PlaybackSession.Phase {
    /// Loading or playing: the system player is on screen.
    var isUnderWay: Bool { self == .preparing || self == .playing }
}

/// The system `AVPlayerViewController`, inside a controller of the app's own.
private struct PlayerContainer: UIViewControllerRepresentable {
    let session: PlaybackSession

    func makeUIViewController(context: Context) -> PlayerContainerController {
        PlayerContainerController(player: session.controller) { [weak session] in session?.coordinator.stop() }
    }

    func updateUIViewController(_ controller: PlayerContainerController, context: Context) {}

    static func dismantleUIViewController(_ controller: PlayerContainerController, coordinator: ()) {
        controller.releasePlayer()
    }
}

/// Holds the system player and takes the Back it passes on. The system player uses Back to close
/// a menu or the info panel, then to hide its controls; a press it does not use comes here and
/// closes the player with its fade (SPEC 3.5), and goes no further, so Back never leaves the app
/// from the player.
final class PlayerContainerController: UIViewController {
    private let player: AVPlayerViewController
    private let onBack: () -> Void

    init(player: AVPlayerViewController, onBack: @escaping () -> Void) {
        self.player = player
        self.onBack = onBack
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // After a retry the player comes back from the container the failure removed.
        if player.parent != nil { releasePlayer(from: player.parent) }
        addChild(player)
        player.view.frame = view.bounds
        player.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(player.view)
        player.didMove(toParent: self)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [player] }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard !presses.contains(where: { $0.type == .menu }) else { return }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.contains(where: { $0.type == .menu }) else { return super.pressesEnded(presses, with: event) }
        onBack()
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard !presses.contains(where: { $0.type == .menu }) else { return }
        super.pressesCancelled(presses, with: event)
    }

    func releasePlayer() { releasePlayer(from: self) }

    private func releasePlayer(from parent: UIViewController?) {
        guard let parent, player.parent === parent else { return }
        player.willMove(toParent: nil)
        player.view.removeFromSuperview()
        player.removeFromParent()
    }
}

/// The player's poster (SPEC 3.5): the cover large and a little darkened, with the title where the
/// transport bar will show it. It fades in with the player and gives way to the first frame; if the
/// item cannot play it stays, and says why under the title.
private struct PlaybackPoster: View {
    let session: PlaybackSession
    /// Faded out over the playing picture, it is not there for accessibility either.
    let shown: Bool
    /// "正在加载" shows only when loading takes a while.
    @State private var waiting = false

    var body: some View {
        let problem = session.problem
        ZStack(alignment: .bottomLeading) {
            Color.black
            artwork
                .overlay { Color.black.opacity(problem == nil ? 0.25 : 0.55) }
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.75), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: 0) {
                if let kicker = session.subtitle {
                    Text(kicker)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(1)
                        .padding(.bottom, 14)
                        .transition(.opacity)
                }
                Text(session.title.isEmpty && problem != nil ? "这个视频" : session.title)
                    .font(Theme.Typography.heroTitle)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(2)
                if let problem {
                    PlaybackProblem(session: session, problem: problem)
                        .padding(.top, 36)
                        .transition(.opacity)
                } else {
                    Text("正在加载")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .padding(.top, 28)
                        .opacity(waiting ? 1 : 0)
                }
            }
            .frame(maxWidth: 1240, alignment: .leading)
            .padding(.leading, PlaybackPoster.titleLeading)
            .padding(.bottom, 140)
            .animation(Theme.Motion.glide, value: problem)
            .animation(Theme.Motion.fade, value: session.subtitle)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: shown ? .contain : .ignore)
        .accessibilityIdentifier(shown ? (problem == nil ? "player.loading" : "player.poster") : "")
        .accessibilityHidden(!shown)
        // Each item that loads says so only once it takes a while.
        .task(id: session.target) {
            waiting = false
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.fade) { waiting = true }
        }
    }

    /// Where the system's transport bar starts its title on tvOS 26: the poster's title is there
    /// already when the bar shows over the first frame.
    static let titleLeading: CGFloat = 86

    /// What the card was showing first, which is in memory, under the full-size cover as it loads.
    /// The request's own cover is preferred to the one that arrives with the details, so the picture
    /// is not swapped half-way; the next item brings its own.
    private var artwork: some View {
        let isFirstItem = session.target == PlaybackTarget(session.request.kind)
        return ZStack {
            if isFirstItem, let thumbnail = session.request.thumbnail.flatMap({ ImagePipeline.shared.cachedVariant(of: $0) }) {
                Color.clear.overlay { Image(uiImage: thumbnail.image).resizable().scaledToFill() }.clipped()
            }
            RemoteImage(url: session.loading.cover ?? session.cover, maxPixel: 1920, showsPlaceholder: false)
        }
    }
}

/// Why the item does not play, in the style of the system's unavailable views (SPEC 3.6): what
/// happened, the reason with its code, and one button.
private struct PlaybackProblem: View {
    let session: PlaybackSession
    let problem: PlaybackSession.Problem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(problem.title, systemImage: problem.canRetry ? "exclamationmark.triangle" : "lock")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.Palette.primaryText)
            Text(problem.message)
                .font(.body)
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineLimit(3)
                .accessibilityIdentifier("player.problem")
            Group {
                if problem.canRetry {
                    Button("重试") { session.retry() }
                        .primaryAction()
                        .accessibilityIdentifier("player.retry")
                } else {
                    Button("返回") { session.coordinator.stop() }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("player.close")
                }
            }
            // The only control on screen: focus goes to it by itself.
            .padding(.top, 22)
        }
    }
}

/// The statistics overlay (更多 › 统计信息), for checking a stream: a debugging aid in English.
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
        .font(Theme.Typography.meta.monospaced())
        .padding(24)
        .background(.black.opacity(0.7), in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
        .foregroundStyle(Theme.Palette.primaryText)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(Theme.Palette.secondaryText).frame(width: 230, alignment: .leading)
            Text(value)
        }
    }
}
