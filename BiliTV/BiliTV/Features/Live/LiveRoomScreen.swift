import SwiftUI
import BiliKit

/// A live room, full screen in the player cover (`PlayerHost` shows it for `.live` requests).
///
/// It behaves like a television channel: it plays on entry, any key brings the controls and five
/// quiet seconds send them away, and with the controls hidden Up and Down surf to the previous and
/// next room of the list it was opened from, under a glass banner naming the room being tuned to.
/// The first Menu hides the controls, the next one leaves.
struct LiveRoomScreen: View {
    let roomID: Int

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @State private var model: LiveRoomModel?

    var body: some View {
        ZStack {
            Color.black
            if let model { LiveRoomView(model: model) }
        }
        .ignoresSafeArea()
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hud: HUD = Self.pinnedControls ? .controls : .info
    @State private var hideTask: Task<Void, Never>?
    @State private var showingLogin = false
    @State private var picker: PickerKind?
    @FocusState private var focus: Control?

    /// Hidden, the passive "who is on" corner shown on entry, or the controls with focus in them.
    enum HUD { case hidden, info, controls }
    enum Control: Hashable {
        case surface, follow, danmaku, quality, line
        /// An item of the open picker, by its accessibility name ("quality.400", "line.2").
        case choice(String)
    }

    /// The quality or line picker opened from the control row.
    enum PickerKind { case quality, line }

    /// `-liveControls`: the controls stay up, for screenshots.
    private static let pinnedControls = LaunchOptions.flag("-liveControls")
    private static let hideAfter: Duration = .seconds(5)

    var body: some View {
        ZStack {
            backdrop
            ForEach(model.stream.layers) { layer in
                LiveVideoLayer(player: layer.player).opacity(layer.isVisible ? 1 : 0)
            }
            // The last picture of the room being left, dimmed while the next one tunes in.
            Color.black.opacity(isSwitching ? 0.45 : 0).animation(.easeOut(duration: 0.3), value: isSwitching)
            if model.content == .playing {
                LiveDanmakuOverlay(danmaku: model.danmaku)
                    .padding(.top, 24)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if model.content == .playing, hud != .hidden { hudLayer.transition(.opacity) }
            statusCapsule
            if model.isPaused { pausedMark.transition(motion(.scale(scale: 0.8).combined(with: .opacity))) }
            if let superChat = model.superChat { superChatCapsule(superChat) }
            if model.isBannerVisible, let entry = model.surfEntry { banner(entry) }
            switch model.content {
            case let .unavailable(reason): unavailablePanel(reason).transition(.opacity)
            case let .failed(message): failedPanel(message).transition(.opacity)
            case .loading, .playing: EmptyView()
            }
            if showsSurface { surface }
        }
        .animation(.easeOut(duration: 0.35), value: model.content)
        .animation(.easeOut(duration: 0.3), value: model.isPaused)
        .onMoveCommand(perform: move)
        .onPlayPauseCommand { model.togglePause() }
        .onExitCommand(perform: exit)
        .onChange(of: focus) { _, _ in
            if hud == .controls { scheduleHide() }
        }
        .onChange(of: account.isLoggedIn, initial: true) { _, loggedIn in model.isLoggedIn = loggedIn }
        .onChange(of: model.content == .playing && !model.isPaused, initial: true) { _, playing in
            // A playing room keeps the display awake, as video does; a paused or offline room may sleep.
            UIApplication.shared.isIdleTimerDisabled = playing
        }
        .onChange(of: model.isBannerVisible) { _, visible in
            if visible { withAnimation(.easeOut(duration: 0.3)) { hud = .hidden } }
        }
        .task {
            if hud == .controls { focus = .danmaku }
            scheduleHide()
        }
        .fullScreenCover(isPresented: $showingLogin) { LoginSheet() }
    }

    /// With Reduce Motion, movement and scaling become a fade (SPEC 2).
    private func motion(_ transition: AnyTransition) -> AnyTransition { reduceMotion ? .opacity : transition }

    // MARK: - Picture

    private var hasPicture: Bool { model.stream.layers.contains { $0.isVisible } }

    /// Switching rooms: the old picture waits, frozen, under the banner.
    private var isSwitching: Bool { model.isBannerVisible && hasPicture && model.stream.status == .starting }

    /// The room plays, or is on its way to: not offline, missing or failed.
    private var isOn: Bool { model.content == .playing || model.content == .loading }

    @ViewBuilder private var backdrop: some View {
        if let cover = model.cover {
            ZStack {
                // The room's cover, blurred, lights the bars beside a picture that is not 16:9.
                RemoteImage(url: cover, maxPixel: 64)
                    .scaleEffect(1.3)
                    .blur(radius: 60, opaque: true)
                    .saturation(1.4)
                    .opacity(isOn ? 0.45 : 0.7)
                // The cover stands in for the picture until the stream's first frame. A room with nothing
                // to play keeps only the blurred light, darkening downwards under its own content.
                if !hasPicture, isOn {
                    RemoteImage(url: cover, maxPixel: 1280)
                        .overlay(Color.black.opacity(0.3))
                        .transition(.opacity)
                }
                if !isOn {
                    LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: - Remote

    /// A full-screen, invisible button: it holds focus while the controls are hidden, so Select
    /// brings them and Up and Down reach `move`.
    private var showsSurface: Bool {
        hud != .controls && (model.content == .playing || model.content == .loading)
    }

    private var surface: some View {
        Button { showControls() } label: { Color.clear }
            .buttonStyle(SurfaceStyle())
            .focused($focus, equals: .surface)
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
        switch direction {
        case .up, .down:
            // A room opened from elsewhere has no neighbours: then Up and Down are keys like any other.
            if !model.surf(direction == .up ? -1 : 1) { showControls() }
        default:
            if showsSurface { showControls() }
        }
    }

    private func exit() {
        if let picker { return closePicker(picker) }
        if hud == .controls && !Self.pinnedControls { return hideControls() }
        player.stop()
    }

    private func showControls() {
        guard model.content == .playing else {
            if hud == .hidden { withAnimation(.easeOut(duration: 0.3)) { hud = .info } }
            return scheduleHide()
        }
        withAnimation(.easeOut(duration: 0.3)) { hud = .controls }
        // After the controls exist, or focus has nowhere to go.
        Task { @MainActor in focus = .danmaku }
        scheduleHide()
    }

    private func hideControls() {
        hideTask?.cancel()
        withAnimation(.easeOut(duration: 0.45)) { hud = .hidden }
        Task { @MainActor in focus = .surface }
    }

    /// Hides the controls after five quiet seconds, but not while a picker is open.
    private func scheduleHide() {
        hideTask?.cancel()
        guard !Self.pinnedControls else { return }
        hideTask = Task {
            try? await Task.sleep(for: Self.hideAfter)
            guard !Task.isCancelled else { return }
            switch hud {
            case .controls where picker != nil: scheduleHide()
            case .controls: hideControls()
            case .info: withAnimation(.easeOut(duration: 0.45)) { hud = .hidden }
            case .hidden: break
            }
        }
    }

    // MARK: - Controls

    private var hudLayer: some View {
        ZStack(alignment: .topLeading) {
            // Scrims, so text and glass read over any picture (SPEC 2).
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.72), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 460)
                Spacer(minLength: 0)
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 320)
                    .opacity(hud == .controls ? 1 : 0)
            }
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 30) {
                streamerCapsule
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // As wide as the screen, so Up from the buttons at the bottom right reaches 关注.
                    .focusSection()
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .accessibilityIdentifier("player.title")
                    metaLine
                }
                .frame(maxWidth: 1120, alignment: .leading)
            }
            .padding(.leading, Theme.Metrics.safeH)
            .padding(.top, Theme.Metrics.safeV)

            if hud == .controls {
                controlRow
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    // As wide as the screen, so Down from 关注 reaches the buttons.
                    .focusSection()
                    .padding(.trailing, Theme.Metrics.safeH)
                    .padding(.bottom, Theme.Metrics.safeV)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(motion(.offset(y: 30).combined(with: .opacity)))
            }
        }
    }

    /// Avatar, name and the follow button on one glass capsule (SPEC 6.13).
    private var streamerCapsule: some View {
        HStack(spacing: 18) {
            AvatarImage(url: model.streamerFace, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.streamerName.isEmpty ? "直播间 \(model.roomID)" : model.streamerName)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("player.streamer")
                if let followers = model.room?.streamer.followers {
                    Text("\(BiliFormat.count(followers)) 粉丝").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.trailing, 6)
            if model.streamerUID > 0 { followButton(model.streamerUID) }
        }
        .padding(12)
        .padding(.leading, 2)
        .glassEffect(.regular, in: .capsule)
    }

    private func followButton(_ uid: Int) -> some View {
        let followed = follows.isFollowed(uid)
        return Button { toggleFollow(uid) } label: {
            Label(followed ? "已关注" : "关注", systemImage: followed ? "checkmark" : "plus")
        }
        .buttonStyle(LiveGlassButtonStyle(onGlass: true, height: 60, prominent: !followed))
        .focused($focus, equals: .follow)
        .disabled(hud != .controls || picker != nil)
        .accessibilityIdentifier("player.follow")
    }

    private var metaLine: some View {
        HStack(spacing: 16) {
            TagLabel(text: model.room?.status == .replay ? "轮播中" : "直播中", prominent: true)
            Text(metaText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var metaText: String {
        var parts: [String] = []
        if let viewers = model.viewersText { parts.append(viewers) }
        for name in [model.room?.parentAreaName, model.room?.areaName ?? model.entry.area] {
            if let name, !name.isEmpty, !parts.contains(name) { parts.append(name) }
        }
        if let since = model.room?.liveSince {
            let minutes = max(1, Int(Date().timeIntervalSince(since) / 60))
            parts.append(minutes < 60 ? "已播 \(minutes) 分钟" : "已播 \(minutes / 60) 小时 \(minutes % 60) 分")
        }
        return parts.joined(separator: " · ")
    }

    private var controlRow: some View {
        HStack(spacing: 18) {
            Button { model.toggleDanmaku(); scheduleHide() } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(model.isDanmakuOn ? Theme.Palette.accent : Color.white.opacity(0.34))
                        .frame(width: 10, height: 10)
                        .shadow(color: Theme.Palette.accent.opacity(model.isDanmakuOn ? 0.9 : 0), radius: 7)
                    Text("弹幕")
                }
            }
            .buttonStyle(LiveGlassButtonStyle())
            .focused($focus, equals: .danmaku)
            .disabled(picker != nil)
            .accessibilityIdentifier("player.danmaku")
            .accessibilityValue(model.isDanmakuOn ? "开" : "关")

            if let info = model.stream.info {
                Button { openPicker(.quality) } label: { Text(qualityLabel(info)) }
                    .buttonStyle(LiveGlassButtonStyle())
                    .focused($focus, equals: .quality)
                    .disabled(picker != nil)
                    .accessibilityIdentifier("player.quality")
                    // The picker rises from its button, outside the disabled button itself.
                    .overlay(alignment: .bottomTrailing) { if picker == .quality { qualityPanel(info) } }

                Button { openPicker(.line) } label: { Text(lineLabel) }
                    .buttonStyle(LiveGlassButtonStyle())
                    .focused($focus, equals: .line)
                    .disabled(picker != nil)
                    .accessibilityIdentifier("player.line")
                    .overlay(alignment: .bottomTrailing) { if picker == .line { linePanel } }
            }
        }
    }

    private func qualityLabel(_ info: LivePlayInfo) -> String { info.current?.label ?? "画质" }

    // MARK: - Pickers

    /// Qualities: the one playing is ticked; those the service keeps for logged-in viewers are
    /// listed, marked "登录后可用", and cannot be picked.
    private func qualityPanel(_ info: LivePlayInfo) -> some View {
        choicePanel("画质", info.qualities.map { quality in
            let locked = model.isLockedForLogin(quality)
            return Choice(id: "quality.\(quality.qn)", title: quality.label, note: locked ? "登录后可用" : nil,
                          isCurrent: quality.qn == info.current?.qn, isEnabled: !locked) { model.selectQuality(quality) }
        })
    }

    private var linePanel: some View {
        choicePanel("线路", (0..<model.lineCount).map { line in
            Choice(id: "line.\(line + 1)", title: "线路 \(line + 1)", isCurrent: line == model.stream.source?.line) {
                model.selectLine(line)
            }
        })
    }

    private struct Choice: Identifiable {
        let id: String
        let title: String
        var note: String?
        var isCurrent = false
        var isEnabled = true
        let pick: () -> Void
    }

    /// The prototype's player menu: a glass panel over the picture, rising from its button, with
    /// the white lens on the focused item.
    private func choicePanel(_ title: String, _ choices: [Choice]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 4)
            ForEach(choices) { choice in
                Button {
                    choice.pick()
                    if let picker { closePicker(picker) }
                } label: {
                    HStack(spacing: 14) {
                        Text(choice.title)
                        if let note = choice.note { Text(note).font(.caption) }
                        Spacer(minLength: 24)
                        if choice.isCurrent { Image(systemName: "checkmark") }
                    }
                }
                .buttonStyle(LiveChoiceStyle())
                .disabled(!choice.isEnabled)
                .focused($focus, equals: .choice(choice.id))
                .accessibilityIdentifier("player.\(choice.id)")
            }
        }
        .padding(12)
        .frame(width: 380)
        .glassEffect(.regular, in: .rect(cornerRadius: 38, style: .continuous))
        .focusSection()
        .fixedSize()
        .offset(y: -96)
        .transition(motion(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity)))
    }

    private func openPicker(_ kind: PickerKind) {
        withAnimation(Theme.Motion.spring) { picker = kind }
        // Focus starts on what plays now.
        let current: String = switch kind {
        case .quality: "quality.\(model.stream.info?.current?.qn ?? 0)"
        case .line: "line.\((model.stream.source?.line ?? 0) + 1)"
        }
        Task { @MainActor in focus = .choice(current) }
        scheduleHide()
    }

    private func closePicker(_ kind: PickerKind) {
        withAnimation(.easeOut(duration: 0.2)) { picker = nil }
        Task { @MainActor in focus = kind == .quality ? .quality : .line }
        scheduleHide()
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

    // MARK: - Status, pause, super chat

    private var statusText: String? {
        switch model.content {
        case .loading:
            return model.isBannerVisible ? nil : "正在进入直播间"
        case .playing:
            switch model.stream.status {
            case .starting: return model.isBannerVisible ? nil : "正在进入直播间"
            case let .recovering(text): return text
            case .playing, .idle:
                guard let change = model.stream.pendingChange else { return nil }
                if change.info.current?.qn != model.stream.info?.current?.qn, let label = change.info.current?.label {
                    return "正在切换到\(label)"
                }
                return "正在切换到线路 \(change.source.line + 1)"
            }
        case .unavailable, .failed:
            return nil
        }
    }

    @ViewBuilder private var statusCapsule: some View {
        if let text = statusText {
            HStack(spacing: 20) {
                ProgressView()
                Text(text).font(.callout)
            }
            .padding(.horizontal, 32)
            .frame(height: 84)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player.status")
            .transition(.opacity)
        }
    }

    /// One glass panel, so the hint reads over any picture.
    private var pausedMark: some View {
        VStack(spacing: 18) {
            Image(systemName: "pause.fill").font(.largeTitle)
            Text("按播放键回到直播").font(.callout)
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 36)
        .glassEffect(.regular, in: .rect(cornerRadius: 40, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.paused")
    }

    /// 醒目留言: pinned top right for five seconds, tinted by its price as on Bilibili.
    private func superChatCapsule(_ item: LiveSuperChat) -> some View {
        HStack(alignment: .top, spacing: 18) {
            AvatarImage(url: item.senderFace, size: 56)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text(item.senderName).font(.callout.weight(.semibold)).lineLimit(1)
                    Text("¥\(item.price)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Self.superChatTint(item.price), in: .capsule)
                }
                Text(item.text).font(.body).lineLimit(2)
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 24)
        .frame(maxWidth: 760, alignment: .leading)
        .glassEffect(.regular.tint(Self.superChatTint(item.price).opacity(0.45)), in: .rect(cornerRadius: 34, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.superChat")
        .padding(.trailing, Theme.Metrics.safeH)
        .padding(.top, Theme.Metrics.safeV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .transition(motion(.move(edge: .top).combined(with: .opacity)))
        .id(item.id)
    }

    /// Bilibili colours super chats by price; the tint is the chat's own colour, like artwork.
    private static func superChatTint(_ price: Int) -> Color {
        switch price {
        case 2000...: Color(red: 0.67, green: 0.10, blue: 0.20)
        case 1000...: Color(red: 0.90, green: 0.30, blue: 0.30)
        case 500...: Color(red: 0.88, green: 0.58, blue: 0.26)
        case 100...: Color(red: 0.89, green: 0.71, blue: 0.17)
        case 50...: Color(red: 0.25, green: 0.66, blue: 0.70)
        default: Color(red: 0.29, green: 0.52, blue: 0.86)
        }
    }

    // MARK: - Channel surfing

    /// The glass banner naming the room being tuned to (SPEC 6.13).
    private func banner(_ entry: LiveEntry) -> some View {
        HStack(spacing: 28) {
            RemoteImage(url: entry.cover, maxPixel: 480)
                .frame(width: 224, height: 126)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: model.surfStep < 0 ? "chevron.up" : "chevron.down")
                    Text(model.surfStep < 0 ? "上一个直播间" : "下一个直播间")
                    if model.surfTarget == model.position, model.content != .playing || model.stream.status != .playing {
                        ProgressView().controlSize(.small)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    if entry.streamerFace != nil { AvatarImage(url: entry.streamerFace, size: 40) }
                    Text(entry.streamerName ?? "直播间 \(entry.roomID)").font(.body.weight(.semibold)).lineLimit(1)
                }
                Text(entry.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 8) {
                Text("\((model.surfTarget ?? 0) + 1) / \(model.lineup.count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                if let viewers = entry.viewersText {
                    Text(viewers).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .id(entry.roomID)
        .transition(motion(.push(from: model.surfStep < 0 ? .top : .bottom)))
        .padding(.vertical, 20)
        .padding(.leading, 20)
        .padding(.trailing, 36)
        .frame(width: 1100)
        .clipped()
        .glassEffect(.regular, in: .rect(cornerRadius: 40, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.banner")
        .padding(.bottom, Theme.Metrics.safeV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .transition(motion(.move(edge: .bottom).combined(with: .opacity)))
    }

    // MARK: - Nothing to play

    private func unavailablePanel(_ reason: LiveRoomModel.Unavailable) -> some View {
        let (headline, note): (String, String?) = switch reason {
        case .offline: ("主播不在", model.room?.announcement ?? (model.title.isEmpty ? nil : "上次直播：\(model.title)"))
        case .missing: ("直播间不存在", "直播间 \(model.roomID) 可能已经关闭，或者房间号有误。")
        case let .restricted(message): ("无法观看这个直播间", message)
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 44) {
                if reason == .missing {
                    Image(systemName: "questionmark.video")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                        .frame(width: 176, height: 176)
                        .background(Color.white.opacity(0.08), in: .circle)
                } else {
                    AvatarImage(url: model.streamerFace, size: 176)
                }
                VStack(alignment: .leading, spacing: 14) {
                    if reason != .missing, !model.streamerName.isEmpty {
                        Text(streamerLine).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(headline).font(.title2.weight(.semibold))
                    if let note { Text(note).font(.body).foregroundStyle(.secondary).lineLimit(2) }
                }
                .frame(maxWidth: 1240, alignment: .leading)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.top, 150)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player.unavailable")
            Spacer(minLength: 0)
            Group {
                if model.recommendations.isEmpty {
                    ShelfSkeleton(title: "同分区推荐")
                } else {
                    Shelf(model.recommendationsTitle, name: "liveRecommendations", items: model.recommendations) { card in
                        LiveRoomLockup(card: card, section: "recommended") { model.open(card, in: model.recommendations) }
                    }
                }
            }
            // Its own height: a horizontal scroll view would otherwise take all the room below.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 100)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var streamerLine: String {
        var parts = [model.streamerName]
        if let followers = model.room?.streamer.followers { parts.append("\(BiliFormat.count(followers)) 粉丝") }
        if let area = model.room?.areaName ?? model.entry.area { parts.append(area) }
        return parts.joined(separator: " · ")
    }

    private func failedPanel(_ message: String) -> some View {
        ContentUnavailableView {
            Label("直播加载失败", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("重试") { model.retry() }
                .accessibilityIdentifier("player.retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
