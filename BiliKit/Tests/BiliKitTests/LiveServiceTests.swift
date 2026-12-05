import Foundation
import Testing
@testable import BiliKit

/// Checks against the real service, anonymous and read-only. Off by default; run with
/// `BILIKIT_LIVE=1 swift test --filter LiveServiceTests`. Every HTTP request goes through
/// ``PacedURLProtocol``: one at a time, 2.2 s apart. The area-list check runs last because
/// anonymous calls get code -352; after it, leave api.live.bilibili.com alone for 10 minutes.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"))
struct LiveServiceTests {
    let client = BiliClient(persistence: MemoryCookiePersistence(), configuration: PacedURLProtocol.configuration())

    @Test func areas() async throws {
        let areas = try await client.liveAreas()
        #expect(areas.count >= 10)
        let games = try #require(areas.first { $0.name == "网游" })
        #expect(games.subAreas.count > 10)
        #expect(games.subAreas.allSatisfy { $0.parentID == games.id && $0.icon != nil })
    }

    @Test func recommendedPages() async throws {
        let first = try await client.liveRecommended()
        #expect(first.rooms.count >= 10)
        #expect(first.rooms.allSatisfy { $0.roomID > 0 && !$0.title.isEmpty && !$0.streamerName.isEmpty && $0.cover != nil })
        #expect(first.nextPage == 2)
        let second = try await client.liveRecommended(page: 2)
        #expect(!second.rooms.isEmpty)
    }

    @Test func roomDetailResolvesShortIDs() async throws {
        let room = try await client.liveRoom(id: 6)
        #expect(room.roomID == 7_734_200 && room.shortID == 6)
        #expect(!room.title.isEmpty && !room.streamer.name.isEmpty && (room.streamer.followers ?? 0) > 0)
        await #expect(throws: LiveError.roomNotFound) { try await client.liveRoom(id: 999_999_999) }
    }

    /// The first rendition's playlist must load from the CDN, and so must its init section or first segment.
    @Test func streamLoads() async throws {
        let rooms = try await client.liveRecommended().rooms
        var info: LivePlayInfo?
        for room in rooms.prefix(3) where info == nil {
            do { info = try await client.livePlayInfo(roomID: room.roomID) } catch LiveError.regionBlocked { continue }
        }
        let play = try #require(info)
        #expect(play.current != nil && play.qualities.contains { $0 == play.current })
        let variant = try #require(play.variants.first)
        let playlistURL = try #require(variant.urls.first)
        let playlist = String(decoding: try await fetch(playlistURL, headers: play.headers), as: UTF8.self)
        #expect(playlist.hasPrefix("#EXTM3U"))

        let lines = playlist.split(whereSeparator: \.isNewline).map(String.init)
        let map = lines.first { $0.hasPrefix("#EXT-X-MAP:") }?.components(separatedBy: "URI=\"").last?.split(separator: "\"").first
        let segment = lines.last { !$0.isEmpty && !$0.hasPrefix("#") }
        let first = try #require(map.map(String.init) ?? segment)
        let media = try await fetch(try #require(URL(string: first, relativeTo: playlistURL)), headers: play.headers)
        let box = String(decoding: media.dropFirst(4).prefix(4), as: UTF8.self)
        #expect(variant.container == .fmp4 ? ["ftyp", "moof", "styp"].contains(box) : media.first == 0x47)
    }

    /// About 15 s in the busiest recommended room: at least one danmaku, then a prompt stop on cancel.
    @Test(.timeLimit(.minutes(1))) func danmakuFromABusyRoom() async throws {
        let rooms = try await client.liveRecommended().rooms
        let room = try #require(rooms.max { Self.viewers($0.viewersText) < Self.viewers($1.viewersText) })
        let stream = client.liveEvents(roomID: room.roomID)
        let collector = Task { () throws -> [LiveEvent] in
            var events: [LiveEvent] = []
            for try await e in stream { events.append(e) }
            return events
        }
        try await Task.sleep(for: .seconds(15))
        let stop = ContinuousClock.now
        collector.cancel()
        let events = try await collector.value
        #expect(ContinuousClock.now - stop < .seconds(2))
        #expect(events.first == .connected)
        let danmaku = events.compactMap { if case let .danmaku(d) = $0 { d } else { nil } }
        #expect(!danmaku.isEmpty)
        #expect(danmaku.allSatisfy { !$0.text.isEmpty && [1, 4, 5].contains($0.mode) })
    }

    @Test func followedNeedsLogin() async throws {
        await #expect(throws: LiveError.loginRequired) { try await client.liveFollowed() }
    }

    /// Last: anonymous requests are refused with -352 (see docs/api/live.md).
    @Test func areaRooms() async throws {
        await withKnownIssue("anonymous clients get code -352 (risk control)", isIntermittent: true) {
            let page = try await client.liveRooms(parentAreaID: 2)
            #expect(!page.rooms.isEmpty)
        }
    }

    /// "90.9万人气", "2783人看过" → a comparable number.
    static func viewers(_ text: String?) -> Double {
        guard let text else { return 0 }
        let digits = text.prefix { $0.isNumber || $0 == "." }
        let n = Double(digits) ?? 0
        let unit = text.dropFirst(digits.count).first
        return unit == "亿" ? n * 1e8 : unit == "万" ? n * 1e4 : n
    }

    private func fetch(_ url: URL, headers: [String: String]) async throws -> Data {
        var request = URLRequest(url: url)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await PacedURLProtocol.session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        return data
    }
}

/// Forwards every request after its turn: one at a time, 2.2 s after the previous one ended.
/// After HTTP 412 or code -352/-412/-799 from a host, refuses that host for 10 minutes.
final class PacedURLProtocol: URLProtocol, @unchecked Sendable {
    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [PacedURLProtocol.self]
        return c
    }

    /// For direct requests (CDN) in the checks.
    static let session = URLSession(configuration: configuration())

    private static let turn = Turn()
    private static let forward: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        return URLSession(configuration: c)
    }()
    private var loading: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        let host = request.url?.host ?? ""
        loading = Task {
            guard await !Self.turn.isBlocked(host) else {
                client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
                return
            }
            await Self.turn.acquire()
            defer { Task { await Self.turn.release() } }
            do {
                let (data, response) = try await Self.forward.data(for: request)
                if (response as? HTTPURLResponse)?.statusCode == 412 || Self.isRiskControl(data) { await Self.turn.block(host) }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() { loading?.cancel() }

    private static func isRiskControl(_ data: Data) -> Bool {
        guard data.first == UInt8(ascii: "{"), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return [-352, -412, -799].contains(obj["code"] as? Int)
    }

    private actor Turn {
        private var busy = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var lastEnd = ContinuousClock.now - .seconds(60)
        private var blocked: [String: ContinuousClock.Instant] = [:]

        func acquire() async {
            if busy { await withCheckedContinuation { waiting.append($0) } }
            busy = true
            let ready = lastEnd + .milliseconds(2200)
            if ready > .now { try? await Task.sleep(until: ready) }
        }

        func release() {
            lastEnd = .now
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }

        func block(_ host: String) { blocked[host] = .now + .seconds(600) }
        func isBlocked(_ host: String) -> Bool { blocked[host].map { $0 > .now } ?? false }
    }
}
