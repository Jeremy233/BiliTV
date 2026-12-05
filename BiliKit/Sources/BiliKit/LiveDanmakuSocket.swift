import Foundation

/// `xlive/web-room/v1/index/getDanmuInfo` (WBI): the auth token and the socket servers of a room.
struct LiveDanmuInfoDTO: Decodable {
    struct Host: Decodable { let host: String?; let wss_port: FlexInt? }
    let token: String?
    let host_list: LiveLossyList<Host>?

    /// The site appends this server to the list it gets.
    static let fallback = URL(string: "wss://broadcastlv.chat.bilibili.com:443/sub")!

    /// The servers to try in order, without repeats (the list often names one host twice).
    var urls: [URL] {
        var seen = Set<URL>()
        let hosts = (host_list?.elements ?? []).compactMap { h -> URL? in
            guard let host = h.host, !host.isEmpty else { return nil }
            return URL(string: "wss://\(host):\(h.wss_port?.value ?? 443)/sub")
        }
        return (hosts + [Self.fallback]).filter { seen.insert($0).inserted }
    }
}

/// One live room's danmaku connection: connects, authenticates, keeps the heartbeat and reconnects.
struct LiveDanmakuSocket {
    static let heartbeatInterval: Duration = .seconds(30)
    /// Two missed heartbeat replies: the connection is dead even if the socket hasn't noticed.
    static let idleLimit: Duration = .seconds(65)

    let client: BiliClient
    let roomID: Int

    /// Runs until cancelled. Throws only when the room can't be joined at all (an API error from `getDanmuInfo`).
    func run(emit: (LiveEvent) -> Void) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        // The heartbeat watchdog decides when a quiet socket is dead; keep URLSession out of it.
        config.timeoutIntervalForRequest = 120
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var failures = 0
        while true {
            let info: LiveDanmuInfoDTO
            do {
                try await client.ensureBuvid()
                info = try await client.live {
                    try await client.getSigned(LiveDanmuInfoDTO.self, "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo",
                                               query: ["id": String(roomID), "type": "0", "web_location": "444.8"])
                }
            } catch is URLError {
                failures += 1
                try await Task.sleep(for: Self.backoff(failures))
                continue
            }
            for url in info.urls {
                let end = try await connection(session: session, url: url, token: info.token ?? "", emit: emit)
                failures = end == .droppedAfterAuth ? 0 : failures + 1
                try await Task.sleep(for: Self.backoff(failures))
                if end == .tokenRejected { break }
            }
        }
    }

    /// 1 s after a working connection dropped, then 2, 4 … 30 s while connecting keeps failing.
    static func backoff(_ failures: Int) -> Duration { .seconds(min(30, 1 << min(failures, 5))) }

    enum End { case droppedAfterAuth, failed, tokenRejected }

    /// One connection, from the handshake until it drops. Throws only `CancellationError`.
    private func connection(session: URLSession, url: URL, token: String, emit: (LiveEvent) -> Void) async throws -> End {
        var request = URLRequest(url: url)
        request.setValue("https://live.bilibili.com", forHTTPHeaderField: "Origin")
        request.setValue(BiliClient.userAgent, forHTTPHeaderField: "User-Agent")
        if let cookie = await client.cookies.header(for: URL(string: "https://live.bilibili.com/")!) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        let uid = Int(await client.cookies.value(named: "DedeUserID") ?? "") ?? 0
        let auth = LiveAuth(uid: uid, roomid: roomID, buvid: await client.cookies.value(named: "buvid3") ?? "", key: token)

        let ws = session.webSocketTask(with: request)
        ws.resume()
        let activity = LiveSocketActivity()
        let supervisor = Task {
            // Heartbeats every 30 s once authenticated; closes the socket when the server goes quiet.
            while !Task.isCancelled {
                try await Task.sleep(for: Self.heartbeatInterval)
                guard await activity.isAlive(limit: Self.idleLimit) else { break }
                try await ws.send(.data(LivePacket(.heartbeat, body: Data()).encoded))
            }
            ws.cancel(with: .goingAway, reason: nil)
        }
        defer {
            supervisor.cancel()
            ws.cancel(with: .goingAway, reason: nil)
        }

        do {
            try await ws.send(.data(LivePacket(.auth, body: try JSONEncoder().encode(auth)).encoded))
            var decoder = LivePacketDecoder()
            while true {
                let message = try await withTaskCancellationHandler {
                    try await ws.receive()
                } onCancel: {
                    ws.cancel(with: .goingAway, reason: nil)
                }
                await activity.touch()
                let data: Data
                switch message {
                case let .data(d): data = d
                case let .string(s): data = Data(s.utf8)
                @unknown default: continue
                }
                for packet in try decoder.feed(data) {
                    switch LivePacket.Operation(rawValue: packet.operation) {
                    case .authReply:
                        guard LiveAuth.accepted(packet.body) else { return .tokenRejected }
                        await activity.authenticated()
                        emit(.connected)
                        try await ws.send(.data(LivePacket(.heartbeat, body: Data()).encoded))
                    case .command:
                        if let event = LiveEvent(command: packet.body) { emit(event) }
                    default:
                        break
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            return await activity.wasAuthenticated ? .droppedAfterAuth : .failed
        }
    }
}

/// The auth packet body. `protover` 3 asks for brotli bodies; `type` 2 and `platform` as the web client.
struct LiveAuth: Encodable {
    let uid: Int
    let roomid: Int
    let protover = 3
    let buvid: String
    let platform = "web"
    let type = 2
    let key: String

    /// The auth reply is `{"code":0}` on success, `{"code":-101}` for a bad token.
    static func accepted(_ body: Data) -> Bool {
        struct Reply: Decodable { let code: Int? }
        return (try? JSONDecoder().decode(Reply.self, from: body))?.code == 0
    }
}

/// When the socket last heard from the server, and whether it accepted the auth packet.
private actor LiveSocketActivity {
    private var last = ContinuousClock.now
    private(set) var wasAuthenticated = false

    func touch() { last = .now }
    func authenticated() { wasAuthenticated = true }
    func isAlive(limit: Duration) -> Bool { wasAuthenticated && ContinuousClock.now - last < limit }
}

extension BiliClient {
    /// Real-time events of a live room (long room id). Connects, then keeps reconnecting with
    /// backoff over the server list until the consuming task is cancelled or stops iterating.
    /// Finishes with an error only when `getDanmuInfo` refuses the room (a ``BiliError`` such as
    /// code -352, or a ``LiveError``); network failures are retried.
    public func liveEvents(roomID: Int) -> AsyncThrowingStream<LiveEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await LiveDanmakuSocket(client: self, roomID: roomID).run { continuation.yield($0) }
                    continuation.finish()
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
