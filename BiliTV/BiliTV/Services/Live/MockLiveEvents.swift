import Foundation
import BiliKit

/// What the mock live rooms do, chosen with `-liveScenario <name>`, so the room's recovery can be
/// exercised without Bilibili:
///
/// - `badLine`: the first line of the first variant answers 404; the second line works.
/// - `badVariant`: every line of the first variant answers 404; the second variant works.
/// - `expired`: the first addresses handed out have already expired; fresh ones work.
/// - `stall`: the first line never answers (a documentation-only address); the second works.
/// - `renew`: the first addresses expire 100 seconds after they are handed out, so the room renews
///   them early; the fresh ones come with a third line, which shows that the change-over happened.
/// - `ends`: the streamer stops ten seconds after the danmaku connection opens.
/// - `starts`: the offline room 7090 goes live eight seconds after its danmaku connection opens.
/// - `retitle`: the streamer renames the room six seconds after the danmaku connection opens.
/// - `followedFails`: the followed list does not decode (its real shape is unverified).
actor MockLiveScenario {
    enum Kind: String { case badLine, badVariant, expired, stall, renew, ends, starts, retitle, followedFails }

    /// The new name of a room in the `retitle` scenario.
    static let newTitle = "观众点歌时间：今晚只唱你们点的歌"

    static let shared = MockLiveScenario()

    /// Apple's public HLS samples, the same kind of stream the video player's mock plays.
    private static let hevc = "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8"
    private static let avc = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"
    private static let ts = "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"
    private static let missing = "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/expired.m3u8"
    private static let silent = "http://192.0.2.1/live/stall.m3u8"

    static let qualities = [LiveQuality(qn: 10000, label: "原画"), LiveQuality(qn: 400, label: "蓝光"),
                            LiveQuality(qn: 250, label: "超清"), LiveQuality(qn: 150, label: "高清")]

    let kind = LaunchOptions.value("-liveScenario").flatMap(Kind.init(rawValue:))
    private var handedOut: [Int: Int] = [:]
    private var ended = Set<Int>()
    private var started = Set<Int>()

    func isOffline(roomID: Int) -> Bool { (roomID == 7090 && !started.contains(roomID)) || ended.contains(roomID) }

    func end(roomID: Int) { ended.insert(roomID) }

    func start(roomID: Int) { started.insert(roomID) }

    func playInfo(roomID: Int, quality: Int) throws -> LivePlayInfo {
        guard MockCatalog.liveCard(id: roomID) != nil else { throw BiliError.api(code: 1, message: "未找到该房间") }
        if isOffline(roomID: roomID) { throw LiveError.offline }
        if roomID == 7091 { throw LiveError.regionBlocked }
        handedOut[roomID, default: 0] += 1
        // Logged-out viewers get 超清 at most, as on the real service.
        let ceiling = LaunchOptions.flag("-loggedOut") ? 250 : 10000
        let current = Self.qualities.first { $0.qn <= min(quality, ceiling) } ?? Self.qualities[Self.qualities.count - 1]

        let now = Int(Date().timeIntervalSince1970)
        let isStale = kind == .expired && handedOut[roomID] == 1
        let lifetime = kind == .renew && handedOut[roomID] == 1 ? 100 : 3600
        func url(_ base: String, line: Int) -> URL {
            let expires = isStale ? now - 60 : now + lifetime
            return URL(string: isStale ? "\(Self.missing)?expires=\(expires)&line=\(line)"
                                       : "\(base)?expires=\(expires)&qn=\(current.qn)&line=\(line)")!
        }
        var first = [url(Self.hevc, line: 1), url(Self.hevc, line: 2)]
        switch kind {
        case .badLine: first[0] = URL(string: Self.missing)!
        case .badVariant: first = [URL(string: Self.missing)!, URL(string: Self.missing + "?line=2")!]
        case .stall: first[0] = URL(string: Self.silent)!
        case .renew where handedOut[roomID, default: 0] > 1: first.append(url(Self.hevc, line: 3))
        default: break
        }
        return LivePlayInfo(roomID: roomID, status: .live, qualities: Self.qualities, current: current,
                            variants: [LiveStreamVariant(container: .fmp4, codec: .hevc, urls: first),
                                       LiveStreamVariant(container: .fmp4, codec: .avc, urls: [url(Self.avc, line: 1), url(Self.avc, line: 2)]),
                                       LiveStreamVariant(container: .ts, codec: .avc, urls: [url(Self.ts, line: 1)])],
                            headers: [:])
    }
}

/// A believable, endless stream of room events for the mock rooms: danmaku every half second or so,
/// the viewer count now and then, and a super chat three seconds in and then every 22 seconds.
enum MockLiveEvents {
    private static let lines = [
        "来了来了", "晚上好呀", "这画质好清楚", "前方高能", "哈哈哈哈哈哈", "好听！", "第一次来，已关注", "这操作太秀了",
        "在电视上看太舒服了", "打卡", "主播加油", "这里的风景绝了", "BGM 是什么歌", "下次一定", "太强了吧", "求歌单",
        "坐等通关", "稳住别浪", "好家伙", "又来蹲直播了", "开播就来了", "这个配色好看", "主播声音好治愈", "学到了",
        "妙啊", "冲冲冲", "这波可以", "泪目", "笑死我了", "好想去", "关注了关注了", "弹幕护体", "晚安晚安",
    ]
    private static let colors: [UInt32] = [0xFFD166, 0x8EE3FF, 0xFFA9C1, 0xA8E6A1]
    private static let superChats: [(name: String, price: Int, text: String)] = [
        ("夜猫子小林", 30, "第一次在电视上看你的直播，谢谢主播坚持到现在！"),
        ("一只咸鱼", 50, "今天的歌单太好了，明天还来"),
        ("木木不是林", 100, "生日快乐！希望新的一年也一直开播"),
        ("北方的狼", 30, "这把稳了，加油！"),
        ("小满", 500, "从去年看到今天，谢谢你一直都在"),
    ]

    static func stream(roomID: Int) -> AsyncThrowingStream<LiveEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await MockState.gate()
                    continuation.yield(.connected)
                    let scenario = MockLiveScenario.shared
                    // An offline room is quiet, unless its streamer is about to start.
                    if await scenario.isOffline(roomID: roomID) {
                        guard scenario.kind == .starts else { try await Task.sleep(for: .seconds(3600)); return }
                        try await Task.sleep(for: .seconds(8))
                        await scenario.start(roomID: roomID)
                        continuation.yield(.liveStarted)
                    }
                    var random = SeededRandom(seed: roomID)
                    let start = ContinuousClock.now
                    var viewers = 12_000 + (roomID % 100) * 1_337
                    var nextSuperChat: Duration = .seconds(3)
                    var sent = 0
                    var retitled = false
                    while true {
                        try await Task.sleep(for: .milliseconds(random.next(in: 180...900)))
                        let elapsed = ContinuousClock.now - start
                        if scenario.kind == .ends, elapsed > .seconds(10) {
                            await scenario.end(roomID: roomID)
                            continuation.yield(.liveEnded)
                            try await Task.sleep(for: .seconds(3600))
                        }
                        if scenario.kind == .retitle, !retitled, elapsed > .seconds(6) {
                            retitled = true
                            continuation.yield(.titleChanged(MockLiveScenario.newTitle))
                        }
                        let color = random.next(in: 0...99) < 85 ? 0xFFFFFF : colors[random.next(in: 0...(colors.count - 1))]
                        let mode = random.next(in: 0...99) < 5 ? 5 : 1
                        continuation.yield(.danmaku(LiveDanmaku(text: lines[random.next(in: 0...(lines.count - 1))], color: color,
                                                                mode: mode, senderName: "观众\(random.next(in: 1000...9999))")))
                        sent += 1
                        if sent % 12 == 0 {
                            viewers += random.next(in: 20...400)
                            continuation.yield(.viewers(count: viewers, text: BiliFormat.count(viewers) + "人看过"))
                        }
                        if elapsed >= nextSuperChat {
                            let sc = superChats[(sent + roomID) % superChats.count]
                            continuation.yield(.superChat(LiveSuperChat(id: sent, text: sc.text, price: sc.price, senderName: sc.name,
                                                                        senderFace: URL(string: "mock://avatar/\(30 + sent % 9)"),
                                                                        duration: 60)))
                            nextSuperChat += .seconds(22)
                        }
                    }
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// A small deterministic generator, so a mock room says the same things every run.
private struct SeededRandom {
    private var state: UInt64

    init(seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 6_364_136_223_846_793_005 &+ 1 }

    mutating func next(in range: ClosedRange<Int>) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + Int((state >> 33) % UInt64(range.count))
    }
}
