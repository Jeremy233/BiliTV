import SwiftUI
import Observation
import BiliKit

/// Everything a live room does besides drawing: loading the room, keeping its stream and danmaku
/// connection running, the super chats, and surfing to the neighbouring rooms of the list it was
/// opened from, all without leaving the room.
@MainActor @Observable
final class LiveRoomModel {
    enum Content: Equatable {
        /// The room and its stream are being resolved.
        case loading
        /// The stream is on (it may be starting or recovering: see `stream.status`).
        case playing
        /// Nothing to play: the streamer is offline, the room is missing or restricted.
        case unavailable(Unavailable)
        /// The room could not be loaded; retry may help.
        case failed(String)
    }

    enum Unavailable: Equatable {
        case offline
        case missing
        case restricted(String)
    }

    let stream = LiveStream()
    let danmaku = LiveDanmakuLayer()

    private(set) var entry: LiveEntry
    private(set) var room: LiveRoomInfo?
    private(set) var content: Content = .loading
    private(set) var title: String
    private(set) var viewersText: String?
    private(set) var superChat: LiveSuperChat?
    private(set) var isDanmakuOn: Bool
    /// The quality asked for, kept while surfing.
    private(set) var requestedQuality = LiveQuality.best
    /// The best quality the service serves this logged-out viewer; anything above needs login.
    private(set) var loginCeiling: Int?

    /// The rooms of the list the room was opened from, and where this one is in it.
    private(set) var lineup: [LiveEntry]
    private(set) var position: Int?
    /// The room the surfing banner names, and the way it went (-1 up, +1 down).
    private(set) var surfTarget: Int?
    private(set) var surfStep = 1
    private(set) var isBannerVisible = false

    private(set) var recommendations: [LiveRoomCard] = []
    private(set) var recommendationsTitle = "同分区推荐"
    /// The recommendations have been asked for, whether or not any came.
    private(set) var recommendationsLoaded = false

    /// Set by the screen; logged-out viewers are not offered qualities the service will not serve.
    var isLoggedIn = false

    private let services: AppServices
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var surfTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var superChatTask: Task<Void, Never>?
    @ObservationIgnored private var recommendationsTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSuperChats: [LiveSuperChat] = []

    /// How long Up and Down must rest before the room switches, so a quick run of presses skips rooms.
    static let surfSettle: Duration = .milliseconds(650)
    static let superChatTime: Duration = .seconds(5)

    init(roomID: Int, request: PlayRequest?, services: AppServices) {
        self.services = services
        let opened = request.flatMap(LiveEntry.init) ?? LiveEntry(roomID: roomID, title: request?.title ?? "", cover: request?.cover)
        let lineup = (request?.queue ?? []).compactMap(LiveEntry.init)
        entry = opened
        title = opened.title
        viewersText = opened.viewersText
        self.lineup = lineup
        position = lineup.firstIndex { $0.roomID == roomID }
        isDanmakuOn = danmaku.isEnabled
        stream.onPlaying = { [weak self] in self?.streamPlaying() }
        stream.onUnavailable = { [weak self] error in self?.streamGaveUp(error) }
        stream.onChangeFailed = {
            ToastCenter.shared.show("暂时无法切换，继续播放当前画面", systemImage: "exclamationmark.triangle")
        }
    }

    /// The long room id, once known; the stream and the danmaku server need it.
    var roomID: Int { room?.roomID ?? entry.roomID }
    var streamerUID: Int { room?.streamer.uid ?? entry.streamerUID }
    var streamerName: String { room?.streamer.name ?? entry.streamerName ?? "" }
    var streamerFace: URL? { room?.streamer.face ?? entry.streamerFace }
    var cover: URL? { room?.cover ?? entry.cover }
    var isPaused: Bool { stream.isPaused }

    // MARK: - Opening and closing

    func start() { load() }

    func close() {
        [loadTask, eventsTask, surfTask, bannerTask, superChatTask, recommendationsTask].forEach { $0?.cancel() }
        stream.stop()
        danmaku.clear()
    }

    func retry() { load() }

    private func load() {
        loadTask?.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        recommendationsTask?.cancel()
        clearSuperChats()
        danmaku.clear()
        room = nil
        recommendations = []
        recommendationsLoaded = false
        title = entry.title
        viewersText = entry.viewersText
        content = .loading
        let id = entry.roomID
        loadTask = Task { await run(id) }
    }

    /// The stream first, so the picture comes as soon as possible; then the room's detail, which also
    /// tells an offline room from a missing one and resolves short ids; then the danmaku.
    /// Every await is followed by a cancellation check: the viewer may have surfed on meanwhile, and a
    /// late answer must not start the room they left.
    private func run(_ id: Int) async {
        var playError: Error?
        do {
            let info = try await services.live.playInfo(roomID: id, quality: requestedQuality)
            guard !Task.isCancelled else { return }
            play(info)
        } catch {
            guard !Task.isCancelled else { return }
            playError = error
        }

        do {
            let info = try await services.live.room(id: id)
            guard !Task.isCancelled else { return }
            apply(info)
            if playError != nil, info.roomID != id, info.status != .offline {
                // Opened by its short id: the stream wants the long one.
                do {
                    let stream = try await services.live.playInfo(roomID: info.roomID, quality: requestedQuality)
                    guard !Task.isCancelled else { return }
                    play(stream)
                    playError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    playError = error
                }
            }
            if playError != nil, info.status == .offline { playError = LiveError.offline }
        } catch LiveError.roomNotFound {
            guard !Task.isCancelled else { return }
            return becomeUnavailable(.missing)
        } catch {
            guard !Task.isCancelled else { return }
            // Without its detail the room still plays; the controls show what the list knew.
            print("[Live] room detail failed: \(error)")
        }

        guard !Task.isCancelled else { return }
        guard let playError else { return startEvents() }
        switch playError {
        case LiveError.offline:
            becomeUnavailable(.offline)
        case let live as LiveError:
            becomeUnavailable(.restricted(live.localizedDescription))
        default:
            stream.stop()
            content = .failed(liveErrorText(playError))
            hideBannerSoon()
        }
    }

    private func play(_ info: LivePlayInfo) {
        noteServedQuality(info)
        content = .playing
        stream.play(info) { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.services.live.playInfo(roomID: self.roomID, quality: self.requestedQuality)
        }
    }

    private func apply(_ info: LiveRoomInfo) {
        room = info
        title = info.title.isEmpty ? entry.title : info.title
        if viewersText == nil { viewersText = info.viewersText }
    }

    private func streamPlaying() {
        if isBannerVisible { hideBannerSoon() }
    }

    /// The stream ran out of options: the refresh says why.
    private func streamGaveUp(_ error: Error) {
        guard content == .playing else { return }
        switch error {
        case LiveError.offline: becomeUnavailable(.offline)
        case LiveError.noPlayableStream:
            content = .failed("直播流无法播放：" + (stream.lastProblem ?? "网络不稳定"))
        case let live as LiveError: becomeUnavailable(.restricted(live.localizedDescription))
        default: content = .failed(liveErrorText(error))
        }
        danmaku.clear()
        clearSuperChats()
        hideBannerSoon()
    }

    private func becomeUnavailable(_ reason: Unavailable) {
        stream.stop()
        danmaku.clear()
        clearSuperChats()
        content = .unavailable(reason)
        hideBannerSoon()
        loadRecommendations()
        // An offline room keeps listening: when the streamer starts, the room starts playing.
        if reason == .offline, eventsTask == nil { startEvents() }
    }

    // MARK: - Recommendations

    /// Rooms of the same area for a room with nothing to play. Logged-out viewers are refused area
    /// lists, so for them the live home's recommendations are narrowed to the area instead.
    private func loadRecommendations() {
        recommendationsTask?.cancel()
        let parent = room?.parentAreaID ?? LiveDirectory.card(entry.roomID)?.parentAreaID
        let current = entry.roomID
        let live = services.live
        let tryAreaList = isLoggedIn
        recommendationsTask = Task {
            var rooms: [LiveRoomCard] = []
            var sameArea = false
            if let parent, tryAreaList, let page = try? await live.rooms(parentAreaID: parent, areaID: 0, page: 1) {
                rooms = page.rooms
                sameArea = true
            }
            if rooms.filter({ $0.roomID != current }).isEmpty, let page = try? await live.recommended(page: 1) {
                let inArea = page.rooms.filter { $0.parentAreaID == parent }
                sameArea = parent != nil && inArea.count >= 2
                rooms = sameArea ? inArea : page.rooms
            }
            guard !Task.isCancelled else { return }
            rooms.removeAll { $0.roomID == current || !$0.isLive }
            LiveDirectory.remember(rooms)
            recommendations = Array(rooms.prefix(12))
            recommendationsTitle = sameArea ? "同分区推荐" : "推荐直播"
            recommendationsLoaded = true
        }
    }

    // MARK: - Danmaku and events

    private func startEvents() {
        eventsTask?.cancel()
        let id = roomID
        let live = services.live
        eventsTask = Task {
            var delay: Duration = .seconds(30)
            while !Task.isCancelled {
                do {
                    for try await event in live.events(roomID: id) { handle(event) }
                    return
                } catch is CancellationError {
                    return
                } catch {
                    // The danmaku server refused the room. Quietly try again later.
                    print("[Live] danmaku unavailable: \(error)")
                    try? await Task.sleep(for: delay)
                    delay = min(delay * 2, .seconds(300))
                }
            }
        }
    }

    private func handle(_ event: LiveEvent) {
        switch event {
        case .connected:
            break
        case let .danmaku(item):
            if content == .playing, !stream.isPaused { danmaku.show(item) }
        case let .superChat(item):
            if content == .playing, !stream.isPaused { enqueue(item) }
        case let .viewers(_, text):
            viewersText = text
        case let .titleChanged(text):
            title = text
        case .liveStarted:
            if content == .unavailable(.offline) {
                ToastCenter.shared.show("\(streamerName.isEmpty ? "主播" : streamerName)开播了", systemImage: "dot.radiowaves.left.and.right")
                load()
            }
        case .liveEnded:
            if content == .playing { becomeUnavailable(.offline) }
        }
    }

    func toggleDanmaku() {
        danmaku.setEnabled(!danmaku.isEnabled)
        isDanmakuOn = danmaku.isEnabled
    }

    /// Pauses; playing again returns to the live edge.
    func togglePause() {
        guard content == .playing else { return }
        if stream.isPaused {
            stream.resume()
            danmaku.setPaused(false)
        } else {
            stream.pause()
            danmaku.setPaused(true)
            clearSuperChats()
        }
    }

    // MARK: - Super chats

    /// Each super chat is pinned for five seconds, one after another; a backlog keeps the newest five.
    private func enqueue(_ item: LiveSuperChat) {
        pendingSuperChats.append(item)
        if pendingSuperChats.count > 5 { pendingSuperChats.removeFirst() }
        guard superChatTask == nil else { return }
        superChatTask = Task {
            while !Task.isCancelled, !pendingSuperChats.isEmpty {
                let next = pendingSuperChats.removeFirst()
                withAnimation(Theme.Motion.glide) { superChat = next }
                try? await Task.sleep(for: Self.superChatTime)
                withAnimation(Theme.Motion.fade) { superChat = nil }
                try? await Task.sleep(for: .milliseconds(400))
            }
            superChatTask = nil
        }
    }

    private func clearSuperChats() {
        superChatTask?.cancel()
        superChatTask = nil
        pendingSuperChats = []
        superChat = nil
    }

    // MARK: - Quality and line

    /// Qualities above the best one the service served this logged-out viewer: it serves them only
    /// after login, although it lists them.
    func isLockedForLogin(_ quality: LiveQuality) -> Bool {
        guard !isLoggedIn, let ceiling = loginCeiling else { return false }
        return quality.qn > ceiling
    }

    private func noteServedQuality(_ info: LivePlayInfo) {
        guard !isLoggedIn, let served = info.current?.qn, served < requestedQuality else { return }
        loginCeiling = max(loginCeiling ?? 0, served)
    }

    func selectQuality(_ quality: LiveQuality) {
        guard quality.qn != stream.info?.current?.qn else { return }
        requestedQuality = quality.qn
        let id = roomID
        Task {
            do {
                let info = try await services.live.playInfo(roomID: id, quality: quality.qn)
                guard id == roomID, content == .playing else { return }
                noteServedQuality(info)
                if let served = info.current, served.qn < quality.qn {
                    ToastCenter.shared.show("\(quality.label)暂不可用，换成了\(served.label)", systemImage: "sparkles.tv")
                }
                stream.change(to: info, startingAt: LiveStream.Source(variant: 0, line: stream.source?.line ?? 0))
            } catch {
                guard id == roomID else { return }
                ToastCenter.shared.show(liveErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }

    /// The lines (CDN) of the rendition playing now.
    var lineCount: Int {
        guard let info = stream.info, let source = stream.source, info.variants.indices.contains(source.variant) else { return 0 }
        return info.variants[source.variant].urls.count
    }

    func selectLine(_ line: Int) {
        guard let info = stream.info, let source = stream.source, line != source.line else { return }
        stream.change(to: info, startingAt: LiveStream.Source(variant: source.variant, line: line))
    }

    // MARK: - Channel surfing

    /// Moves the banner to the previous (-1) or next (+1) room of the lineup, wrapping round, and
    /// switches once the presses stop. False when the room was not opened from a list.
    func surf(_ step: Int) -> Bool {
        guard !lineup.isEmpty, lineup.count > 1 || position == nil else { return false }
        let count = lineup.count
        let from = surfTarget ?? position ?? (step > 0 ? -1 : count)
        let target = ((from + step) % count + count) % count
        surfStep = step
        withAnimation(Theme.Motion.glide) {
            surfTarget = target
            isBannerVisible = true
        }
        bannerTask?.cancel()
        surfTask?.cancel()
        surfTask = Task {
            try? await Task.sleep(for: Self.surfSettle)
            guard !Task.isCancelled else { return }
            commitSurf()
        }
        return true
    }

    var surfEntry: LiveEntry? { surfTarget.map { lineup[$0] } }

    private func commitSurf() {
        guard let target = surfTarget else { return }
        guard target != position else { return hideBannerSoon() }
        switchRoom(to: lineup[target], position: target)
    }

    /// Opens a recommended room in place. Its list becomes the lineup Up and Down surf through.
    func open(_ card: LiveRoomCard, in list: [LiveRoomCard]) {
        surfTask?.cancel()
        surfTarget = nil
        isBannerVisible = false
        lineup = list.map(LiveEntry.init)
        switchRoom(to: LiveEntry(card), position: list.firstIndex { $0.roomID == card.roomID })
    }

    private func switchRoom(to next: LiveEntry, position: Int?) {
        self.position = position
        entry = next
        // The last picture stays, muted, until the next room plays.
        stream.hold()
        load()
    }

    private func hideBannerSoon() {
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.fade) {
                isBannerVisible = false
                surfTarget = nil
            }
        }
    }
}
