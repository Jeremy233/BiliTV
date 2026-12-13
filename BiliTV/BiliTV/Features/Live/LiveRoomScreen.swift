import SwiftUI
import BiliKit

/// A live room, full screen in the player cover (`PlayerHost` shows it for `.live` requests).
///
/// It behaves like a television channel: it plays on entry, any key brings the controls and five
/// quiet seconds send them away, and with the controls hidden Up and Down surf to the previous and
/// next room of the list it was opened from, under a banner naming the room being tuned to. The
/// first Menu hides the controls, the next one leaves, back to the card the room came from.
///
/// The controls follow the player's rules (SPEC 6.14). The streamer, the title and the room's line
/// sit where the system player puts its title, at the bottom left, out of the way of the danmaku in
/// the upper half; three labelled transport items sit at the bottom right: 弹幕 (a toggle whose
/// symbol shows its state), 画质 and 线路 (system menus titled with the current choice, which is
/// ticked). Until the first picture the room's curtain shows its cover and title, and the picture
/// fades in over it (SPEC 3.5).
struct LiveRoomScreen: View {
    let roomID: Int

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @State private var model: LiveRoomModel?
    /// The room's own light: its states and recommendations do not relight the page under the player.
    @State private var light = AmbientLight()

    var body: some View {
        ZStack {
            Color.black
            if let model { LiveRoomView(model: model) }
        }
        .ignoresSafeArea()
        .environment(light)
        .task {
            guard model == nil else { return }
            let room = LiveRoomModel(roomID: roomID, request: player.current, services: services)
            room.isLoggedIn = account.isLoggedIn
            model = room
            room.start()
        }
        .onDisappear {
            model?.close()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

private struct LiveRoomView: View {
    let model: LiveRoomModel

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows
    @Environment(AmbientLight.self) private var light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hud: HUD = Self.pinnedControls ? .controls : .hidden
    /// The controls' hide timer. In an object of its own: restarting it on every move of focus must
    /// not run the room's body, which rebuilt an open 画质 or 线路 menu under the remote.
    @State private var hideTimer = HideTimer()
    @State private var showingLogin = false
    /// The room's line has been shown once, as the first picture came in.
    @State private var hasGreeted = false
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: Control?
    @State private var tracker = FocusTracker<Control>()
    @FocusState private var recommendation: Int?

    /// Hidden; the room's line alone, shown as the first picture comes in; or the controls, with focus.
    enum HUD { case hidden, info, controls }
    enum Control: Hashable { case surface, follow, danmaku, quality, line }

    /// `-liveControls`: the controls stay up, for screenshots.
    private static let pinnedControls = LaunchOptions.flag("-liveControls")
    private static let hideAfter: Duration = .seconds(5)

    var body: some View {
        ZStack {
            picture
            if showsCurtain { curtain.transition(.opacity) }
            if model.content == .playing, hasPicture {
                LiveDanmakuOverlay(danmaku: model.danmaku)
                    .padding(.top, 26)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if showsHUD { hudLayer.transition(.opacity) }
            if let superChat = model.superChat, model.content == .playing, hasPicture { superChatCapsule(superChat) }
            if let status { statusCapsule(status) }
            if model.isBannerVisible, let entry = model.surfEntry { banner(entry) }
            switch model.content {
            case let .unavailable(reason): unavailablePanel(reason).transition(.opacity)
            case let .failed(message): failedPanel(message).transition(.opacity)
            case .loading, .playing: EmptyView()
            }
            if showsSurface { surface }
        }
        .animation(Theme.Motion.fade, value: model.content)
        // A recovery or a change of quality comes and goes by a fade, as pausing does.
        .animation(Theme.Motion.fade, value: status)
        .onMoveCommand(perform: move)
        .onPlayPauseCommand { model.togglePause() }
        .onExitCommand(perform: exit)
        // Back on a system button or menu would close the room: while the controls are up, it only
        // hides them. An open menu and the login sheet keep Back for themselves.
        .background {
            BackCatcher(isActive: hud == .controls && !Self.pinnedControls && !showingLogin, action: hideControls)
        }
        // Any move of focus keeps the controls up a while longer. From the focus system, not from
        // `focus`: reading that here ran the room's body on every move (see `FocusTracker`).
        .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) { _ in
            if hud == .controls { scheduleHide() }
        }
        .onChange(of: account.isLoggedIn, initial: true) { _, loggedIn in model.isLoggedIn = loggedIn }
        .onChange(of: model.content == .playing && !model.isPaused, initial: true) { _, playing in
            // A playing room keeps the display awake, as video does; a paused or offline room may sleep.
            UIApplication.shared.isIdleTimerDisabled = playing
        }
        .onChange(of: model.isBannerVisible) { _, visible in
            if visible, !Self.pinnedControls { withAnimation(Theme.Motion.fade) { hud = .hidden } }
        }
        .onChange(of: hasPicture) { _, has in if has { pictureArrived() } }
        // Leaving: the sound stops at once, the picture fades out with the player.
        .onChange(of: player.isLeaving) { _, leaving in if leaving { model.stream.mute() } }
        .fullScreenCover(isPresented: $showingLogin) { LoginSheet() }
    }

    /// With Reduce Motion, movement becomes a fade (SPEC 2).
    private func motion(_ transition: AnyTransition) -> AnyTransition { reduceMotion ? .opacity : transition }

    /// The glass of what floats over the picture (a super chat, the surfing banner, a status): darkened,
    /// so its white text keeps its contrast over a bright picture too (SPEC 2).
    private static let pictureGlass = Glass.regular.tint(.black.opacity(0.4))

    // MARK: - Picture

    private var hasPicture: Bool { model.stream.layers.contains { $0.isVisible } }

    /// The room plays, or is on its way to: not offline, missing or failed.
    private var isOn: Bool { model.content == .playing || model.content == .loading }

    /// Switching rooms: the old picture waits, frozen and dimmed, under the banner.
    private var isSwitching: Bool { model.isBannerVisible && hasPicture && model.stream.status == .starting }

    private var picture: some View {
        ZStack {
            ForEach(model.stream.layers) { layer in
                LiveVideoLayer(player: layer.player).opacity(layer.isVisible ? 1 : 0)
            }
            Color.black.opacity(isSwitching ? 0.5 : 0).animation(Theme.Motion.fade, value: isSwitching)
        }
        .accessibilityHidden(true)
    }

    /// The room's poster until its first picture: the cover, darkened, with the streamer and title.
    /// The picture fades in over it as it starts (SPEC 3.5).
    private var showsCurtain: Bool { isOn && !hasPicture }

    private var curtain: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            // The cover as the card showed it is in memory: there from the first frame.
            if let thumbnail = model.entry.thumbnail.flatMap({ ImagePipeline.shared.cachedVariant(of: $0) }) {
                Color.clear.overlay { Image(uiImage: thumbnail.image).resizable().scaledToFill() }.clipped()
            }
            RemoteImage(url: model.cover, maxPixel: 1920, showsPlaceholder: false)
            LinearGradient(stops: [.init(color: .black.opacity(0.2), location: 0.25), .init(color: .black.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 16) {
                if !model.streamerName.isEmpty {
                    HStack(spacing: 14) {
                        AvatarImage(url: model.streamerFace, size: 44)
                        Text(model.streamerName).font(Theme.Typography.cardTitle).lineLimit(1)
                    }
                }
                Text(model.title.isEmpty ? "直播间 \(model.roomID)" : model.title)
                    .font(Theme.Typography.heroTitle)
                    .lineLimit(2)
                Text("正在进入直播间")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .accessibilityIdentifier("player.status")
            }
            .frame(maxWidth: 1240, alignment: .leading)
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.bottom, 96)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.loading")
    }

    // MARK: - Remote

    private var controlsOnScreen: Bool { hud == .controls && showsHUD }

    /// A full-screen, invisible button: it holds focus while no control is on screen, so Select
    /// brings the controls and Up and Down reach `move`.
    private var showsSurface: Bool {
        guard !controlsOnScreen else { return false }
        if case .unavailable = model.content { return model.recommendations.isEmpty && !model.recommendationsLoaded }
        return isOn
    }

    private var surface: some View {
        Button { showControls() } label: { Color.clear.reportsFocus() }
            .buttonStyle(SurfaceStyle())
            .focused($focus, equals: .surface)
            .tracksFocus(.surface, in: tracker)
            .accessibilityLabel(model.title)
            .accessibilityValue(playbackDescription)
            .accessibilityIdentifier("player.surface")
    }

    /// What the picture is doing, for VoiceOver and the tests.
    private var playbackDescription: String {
        guard model.content == .playing else { return "正在进入直播间" }
        switch model.stream.status {
        case .idle, .starting: return "正在进入直播间"
        case let .recovering(text): return text
        case .playing: return model.isPaused ? "已暂停" : "正在播放"
        }
    }

    private struct SurfaceStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label.contentShape(.rect) }
    }

    private func move(_ direction: MoveCommandDirection) {
        if hud == .controls { return scheduleHide() }
        guard isOn else { return }
        switch direction {
        case .up, .down:
            // A room opened from elsewhere has no neighbours: then Up and Down are keys like any other.
            if !model.surf(direction == .up ? -1 : 1) { showControls() }
        default:
            showControls()
        }
    }

    private func exit() {
        if hud == .controls, !Self.pinnedControls { return hideControls() }
        player.stop()
    }

    private func showControls() {
        guard model.content == .playing, hasPicture else { return }
        withAnimation(Theme.Motion.fade) { hud = .controls }
        // After the controls exist, or focus has nowhere to go.
        Task { @MainActor in focus = .danmaku }
        scheduleHide()
    }

    private func hideControls() {
        hideTimer.task?.cancel()
        withAnimation(Theme.Motion.fade) { hud = .hidden }
        Task { @MainActor in focus = .surface }
    }

    /// The first picture of the room: its line shows for a moment, as a channel's does when tuned in.
    private func pictureArrived() {
        if hud == .controls {
            Task { @MainActor in focus = .danmaku }
            return
        }
        guard !hasGreeted, hud == .hidden, !model.isBannerVisible else { return }
        hasGreeted = true
        withAnimation(Theme.Motion.fade) { hud = .info }
        scheduleHide()
    }

    /// Hides the controls after five quiet seconds, but not while one of their menus is open.
    private func scheduleHide() {
        hideTimer.task?.cancel()
        guard !Self.pinnedControls else { return }
        hideTimer.task = Task {
            try? await Task.sleep(for: Self.hideAfter)
            guard !Task.isCancelled else { return }
            switch hud {
            // Focus is in the system menu of 画质 or 线路.
            case .controls where tracker.current == nil: scheduleHide()
            case .controls: hideControls()
            case .info: withAnimation(Theme.Motion.fade) { hud = .hidden }
            case .hidden: break
            }
        }
    }

    // MARK: - Controls

    private var showsHUD: Bool { hud != .hidden && model.content == .playing && hasPicture }

    private var hudLayer: some View {
        VStack(alignment: .leading, spacing: 22) {
            streamerRow
                .frame(maxWidth: .infinity, alignment: .leading)
                // As wide as the screen, so Up from the transport items at the right reaches 关注.
                .focusSection()
            HStack(alignment: .bottom, spacing: 48) {
                titleBlock
                Spacer(minLength: 0)
                if hud == .controls {
                    controlRow
                        // The room's line leads; the controls follow 40 ms later (SPEC 3.5).
                        .transition(motion(.opacity.combined(with: .offset(y: 12))).animation(Theme.Motion.glide.delay(0.04)))
                }
            }
            .focusSection()
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .padding(.bottom, Theme.Metrics.safeV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(alignment: .bottom) {
            // A dark ground under the text, so it reads over any picture (SPEC 2).
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.5), location: 0.45),
                                   .init(color: .black.opacity(0.78), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 520)
                .allowsHitTesting(false)
        }
    }

    /// Avatar, name, followers, and 关注 while the controls are up (SPEC 6.13).
    private var streamerRow: some View {
        HStack(spacing: 16) {
            AvatarImage(url: model.streamerFace, size: 56)
            Text(model.streamerName.isEmpty ? "直播间 \(model.roomID)" : model.streamerName)
                .font(Theme.Typography.cardTitle)
                .lineLimit(1)
                .accessibilityIdentifier("player.streamer")
            if let followers = model.room?.streamer.followers {
                Text("\(BiliFormat.count(followers)) 粉丝")
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            if hud == .controls, model.streamerUID > 0 {
                followButton(model.streamerUID)
                    .padding(.leading, 12)
            }
        }
    }

    private func followButton(_ uid: Int) -> some View {
        let followed = follows.isFollowed(uid)
        return Button { toggleFollow(uid) } label: {
            Label(followed ? "已关注" : "关注", systemImage: followed ? "checkmark" : "plus")
                .font(Theme.Typography.button)
                .reportsFocus()
        }
        .buttonStyle(.glass)
        .focused($focus, equals: .follow)
        .tracksFocus(.follow, in: tracker)
        .accessibilityIdentifier("player.follow")
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title)
                .font(Theme.Typography.section)
                .lineLimit(2)
                .accessibilityIdentifier("player.title")
            HStack(spacing: 14) {
                let isReplay = model.room?.status == .replay
                TagLabel(text: isReplay ? "轮播中" : "直播中", prominent: !isReplay)
                Text(metaText)
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 1180, alignment: .leading)
    }

    private var metaText: String {
        var parts: [String] = []
        if let viewers = model.viewersText { parts.append(viewers) }
        for name in [model.room?.parentAreaName, model.room?.areaName ?? model.entry.area] {
            if let name, !name.isEmpty, !parts.contains(name) { parts.append(name) }
        }
        if let since = model.room?.liveSince {
            let minutes = max(1, Int(Date().timeIntervalSince(since) / 60))
            // A room that never stops said "已播 506 小时 45 分": past a day, days.
            let length = switch minutes {
            case ..<60: "已播 \(minutes) 分钟"
            case ..<(24 * 60): "已播 \(minutes / 60) 小时 \(minutes % 60) 分"
            default: "已播 \(minutes / (24 * 60)) 天"
            }
            parts.append(length)
        }
        return parts.joined(separator: " · ")
    }

    /// The three transport items, each with its name (SPEC 6.14). 画质 and 线路 are system menus,
    /// which carry no identifier on tvOS: tests find them by their titles.
    private var controlRow: some View {
        HStack(spacing: 24) {
            Button { model.toggleDanmaku(); scheduleHide() } label: {
                Label("弹幕", systemImage: model.isDanmakuOn ? "text.bubble.fill" : "text.bubble")
                    .reportsFocus()
            }
            .focused($focus, equals: .danmaku)
            .tracksFocus(.danmaku, in: tracker)
            .accessibilityIdentifier("player.danmaku")
            .accessibilityValue(model.isDanmakuOn ? "开" : "关")

            if let info = model.stream.info {
                Menu {
                    Section("画质") { qualityItems(info) }
                } label: {
                    Label(info.current?.label ?? "画质", systemImage: "sparkles.tv")
                        .reportsFocus()
                }
                .focused($focus, equals: .quality)
                .tracksFocus(.quality, in: tracker)

                if model.lineCount > 0 {
                    Menu {
                        Section("线路") { lineItems }
                    } label: {
                        Label(lineLabel, systemImage: "point.3.connected.trianglepath.dotted")
                            .reportsFocus()
                    }
                    .focused($focus, equals: .line)
                    .tracksFocus(.line, in: tracker)
                }
            }
        }
        .font(Theme.Typography.button)
        .buttonStyle(.glass)
    }

    /// Qualities: the one playing is ticked; those the service keeps for logged-in viewers are
    /// listed, marked "登录后可用", and cannot be picked.
    @ViewBuilder private func qualityItems(_ info: LivePlayInfo) -> some View {
        ForEach(info.qualities) { quality in
            let locked = model.isLockedForLogin(quality)
            Button { model.selectQuality(quality) } label: {
                if quality.qn == info.current?.qn {
                    Label(quality.label, systemImage: "checkmark")
                } else {
                    Text(quality.label)
                }
                if locked { Text("登录后可用") }
            }
            .disabled(locked)
        }
    }

    @ViewBuilder private var lineItems: some View {
        ForEach(0..<model.lineCount, id: \.self) { line in
            Button { model.selectLine(line) } label: {
                if line == model.stream.source?.line {
                    Label("线路 \(line + 1)", systemImage: "checkmark")
                } else {
                    Text("线路 \(line + 1)")
                }
            }
        }
    }

    private var lineLabel: String { "线路 \((model.stream.source?.line ?? 0) + 1)" }

    private func toggleFollow(_ uid: Int) {
        scheduleHide()
        guard account.isLoggedIn else { return showingLogin = true }
        let followed = follows.isFollowed(uid)
        Task {
            do {
                try await services.interact.setFollow(mid: uid, !followed)
                follows.set(uid, followed: !followed)
                ToastCenter.shared.show(followed ? "已取消关注" : "已关注")
            } catch let error as BiliError where error.isNotLoggedIn {
                showingLogin = true
            } catch {
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }

    // MARK: - Status

    private struct Status: Equatable {
        let text: String
        let systemImage: String
        let identifier: String
    }

    /// Paused, recovering, or changing quality or line, over a picture that is on screen.
    private var status: Status? {
        guard model.content == .playing, hasPicture else { return nil }
        if model.isPaused { return Status(text: "已暂停 · 按播放键回到直播", systemImage: "pause.fill", identifier: "player.paused") }
        switch model.stream.status {
        case let .recovering(text):
            return Status(text: text, systemImage: "arrow.triangle.2.circlepath", identifier: "player.status")
        case .starting:
            return model.isBannerVisible ? nil : Status(text: "正在进入直播间", systemImage: "dot.radiowaves.left.and.right", identifier: "player.status")
        case .playing, .idle:
            guard let change = model.stream.pendingChange else { return nil }
            if change.info.current?.qn != model.stream.info?.current?.qn, let label = change.info.current?.label {
                return Status(text: "正在切换到\(label)", systemImage: "sparkles.tv", identifier: "player.status")
            }
            return Status(text: "正在切换到线路 \(change.source.line + 1)", systemImage: "point.3.connected.trianglepath.dotted",
                          identifier: "player.status")
        }
    }

    private func statusCapsule(_ status: Status) -> some View {
        Label(status.text, systemImage: status.systemImage)
            .font(Theme.Typography.button)
            .padding(.horizontal, 34)
            .frame(height: 76)
            .glassEffect(Self.pictureGlass, in: .capsule)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(status.identifier)
            .transition(.opacity)
            .id(status.identifier)
    }

    // MARK: - Super chat

    /// 醒目留言: pinned at the top right for five seconds, on the glass of things that float over the
    /// picture. The price is a neutral chip, as every tag on a picture is (SPEC 3.1).
    private func superChatCapsule(_ item: LiveSuperChat) -> some View {
        HStack(alignment: .top, spacing: 18) {
            AvatarImage(url: item.senderFace, size: 56)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text(item.senderName)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(1)
                    TagLabel(text: "¥\(item.price)")
                }
                Text(item.text)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 24)
        .frame(maxWidth: 720, alignment: .leading)
        .glassEffect(Self.pictureGlass, in: .rect(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.superChat")
        .padding(.trailing, Theme.Metrics.safeH)
        .padding(.top, Theme.Metrics.safeV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .transition(motion(.opacity.combined(with: .offset(y: -12))))
        .id(item.id)
    }

    // MARK: - Channel surfing

    /// The banner naming the room being tuned to (SPEC 6.13). A new target fades in over the last.
    private func banner(_ entry: LiveEntry) -> some View {
        HStack(spacing: 28) {
            RemoteImage(url: entry.thumbnail ?? entry.cover, maxPixel: 480)
                .frame(width: 224, height: 126)
                .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(bannerKicker)
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
                HStack(spacing: 12) {
                    if entry.streamerFace != nil { AvatarImage(url: entry.streamerFace, size: 36) }
                    Text(entry.streamerName ?? "直播间 \(entry.roomID)")
                        .font(Theme.Typography.cardTitle)
                        .lineLimit(1)
                }
                Text(entry.title)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(entry.roomID)
        .transition(motion(.opacity.combined(with: .offset(y: model.surfStep < 0 ? -12 : 12))))
        .padding(20)
        .padding(.trailing, 16)
        .frame(width: 1000)
        .glassEffect(Self.pictureGlass, in: .rect(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.banner")
        .padding(.bottom, Theme.Metrics.safeV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .transition(motion(.opacity.combined(with: .offset(y: 16))))
    }

    private var bannerKicker: String {
        let way = model.surfStep < 0 ? "上一个直播间" : "下一个直播间"
        return "\(way) · \((model.surfTarget ?? 0) + 1) / \(model.lineup.count)"
    }

    // MARK: - Nothing to play

    /// Offline, missing or restricted: who and why at the top left, in the room's light, and rooms
    /// to watch instead along the bottom, where focus starts.
    private func unavailablePanel(_ reason: LiveRoomModel.Unavailable) -> some View {
        let (headline, note): (String, String?) = switch reason {
        case .offline: ("主播不在", model.room?.announcement ?? (model.title.isEmpty ? nil : "上次直播：\(model.title)"))
        case .missing: ("直播间不存在", "直播间 \(model.roomID) 可能已经关闭，或者房间号有误。")
        case let .restricted(message): ("无法观看这个直播间", message)
        }
        return ZStack {
            AmbientBackdrop(intensity: 0.45)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 48) {
                    if reason == .missing || model.streamerFace == nil {
                        Image(systemName: reason == .missing ? "questionmark.video" : "lock")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .frame(width: 160, height: 160)
                            .background(Theme.Palette.surface, in: .circle)
                    } else {
                        AvatarImage(url: model.streamerFace, size: 160)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        if reason != .missing, !model.streamerName.isEmpty {
                            Text(streamerLine)
                                .font(Theme.Typography.meta)
                                .monospacedDigit()
                                .foregroundStyle(Theme.Palette.secondaryText)
                                .lineLimit(1)
                        }
                        Text(headline).font(Theme.Typography.heroTitle)
                        if let note {
                            Text(note)
                                .font(.body)
                                .foregroundStyle(Theme.Palette.secondaryText)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: 1240, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("player.unavailable")
                .padding(.horizontal, Theme.Metrics.safeH)
                .padding(.top, 170)
                Spacer(minLength: 0)
                recommendations
                    .padding(.bottom, Theme.Metrics.safeV + 30)
            }
            // The whole screen, so the rooms to watch instead sit along the bottom.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task(id: model.cover) { light.focus(imageURL: model.cover, tint: nil) }
    }

    @ViewBuilder private var recommendations: some View {
        if !model.recommendations.isEmpty {
            Shelf(model.recommendationsTitle, name: "liveRecommendations", items: model.recommendations) { card in
                LiveRoomLockup(card: card, section: "recommended", showsMenu: false) { model.open(card, in: model.recommendations) }
                    .focused($recommendation, equals: card.roomID)
            }
            .defaultFocus($recommendation, model.recommendations.first?.roomID)
        } else if model.recommendationsLoaded {
            // Nothing to suggest: the one thing left to do is to go back.
            HStack(spacing: 32) {
                Text("暂时没有可以推荐的直播")
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                Button("返回") { player.stop() }
                    .accessibilityIdentifier("player.close")
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        } else {
            ShelfSkeleton(title: model.recommendationsTitle)
        }
    }

    private var streamerLine: String {
        var parts = [model.streamerName]
        if let followers = model.room?.streamer.followers { parts.append("\(BiliFormat.count(followers)) 粉丝") }
        if let area = model.room?.areaName ?? model.entry.area { parts.append(area) }
        return parts.joined(separator: " · ")
    }

    private func failedPanel(_ message: String) -> some View {
        ZStack {
            AmbientBackdrop(intensity: 0.3)
            ContentUnavailableView {
                Label("直播加载失败", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("重试") { model.retry() }
                    .accessibilityIdentifier("player.retry")
            }
            .frame(maxWidth: 1100)
        }
    }
}

/// Holds the live room's hide timer outside the view's state, so restarting it redraws nothing.
@MainActor
private final class HideTimer {
    var task: Task<Void, Never>?
}
