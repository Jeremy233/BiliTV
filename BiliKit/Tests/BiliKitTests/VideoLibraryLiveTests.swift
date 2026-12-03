import Foundation
import Testing
@testable import BiliKit

/// Checks against the real service, anonymous and read-only. Off by default; run with
/// `BILIKIT_LIVE=1 swift test --filter VideoLibraryLiveTests`.
///
/// Every request goes through `LiveGate`: one at a time, at least 2.5 s apart, and a host that answers
/// HTTP 412 or code -352/-412/-799 is left alone for 10 minutes (docs/design/AGENTS.md). The hold only
/// lasts for this process: after such an answer, wait 10 minutes before running the suite again.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"))
struct VideoLibraryLiveTests {
    /// A public 4K video that belongs to a 合集, and a public interactive video.
    static let videoBVID = "BV19u8BzREBk"
    static let interactiveBVID = "BV1Fd4y167ks"

    static let client = BiliClient(persistence: MemoryCookiePersistence(), configuration: LiveGate.configuration())
    static let detail = Task { try await client.videoDetail(bvid: videoBVID) }

    @Test func videoDetail() async throws {
        let d = try await Self.detail.value
        #expect(d.bvid == Self.videoBVID && !d.title.isEmpty && d.aid > 0 && d.cid > 0)
        #expect(!d.parts.isEmpty && !d.tags.isEmpty && !d.related.isEmpty && !d.honours.isEmpty)
        #expect(d.owner.mid > 0 && d.owner.followers > 0)
        let c = try #require(d.collection)
        #expect(c.episodeCount >= 31 && c.episodes.contains { $0.bvid == d.bvid })
        #expect(d.copyrightNote != nil && !d.isInteractive)
    }

    @Test func playerExtrasAndWatchingNow() async throws {
        let d = try await Self.detail.value
        let e = try await Self.client.playerExtras(aid: d.aid, cid: d.cid)
        #expect(!e.isInteractive)
        #expect(e.resumeSeconds == nil, "no resume point without login")
        let watching = try await Self.client.watchingNow(bvid: d.bvid, cid: d.cid)
        #expect(watching != nil)
    }

    @Test func interactiveVideo() async throws {
        let d = try await Self.client.videoDetail(bvid: Self.interactiveBVID)
        #expect(d.isInteractive)
        let e = try await Self.client.playerExtras(aid: d.aid, cid: d.cid)
        #expect(e.isInteractive)
    }

    @Test func comments() async throws {
        let d = try await Self.detail.value
        let hot = try await Self.client.videoComments(aid: d.aid, sort: .hot)
        #expect(hot.total > 0 && !hot.comments.isEmpty)
        let newest = try await Self.client.videoComments(aid: d.aid, sort: .newest)
        #expect(!newest.comments.isEmpty)
        let root = try #require((hot.pinned + hot.comments).first { $0.comment.replyCount > 0 })
        let replies = try await Self.client.commentReplies(aid: d.aid, root: root.id, pageSize: 10)
        #expect(!replies.replies.isEmpty && replies.total > 0 && replies.root?.id == root.id)
    }

    @Test func uploaderProfile() async throws {
        let d = try await Self.detail.value
        let p = try await Self.client.uploaderProfile(mid: d.owner.mid)
        #expect(p.mid == d.owner.mid && p.name == d.owner.name)
        #expect(p.followers > 0 && p.following > 0 && p.likes > 0 && p.videoCount > 0 && p.level > 0)
        #expect(p.banner != nil && p.face != nil)
        #expect(p.liveRoom != nil, "this uploader has a live room")
    }

    @Test func uploaderVideosInEachOrder() async throws {
        let mid = try await Self.detail.value.owner.mid
        let first = try await Self.client.spaceVideos(mid: mid)
        #expect(first.cards.count == 20 && first.total > 20)
        let next = try #require(first.next)
        let second = try await Self.client.spaceVideos(mid: mid, after: next)
        #expect(!second.cards.isEmpty)
        #expect(Set(second.cards.map(\.bvid)).isDisjoint(with: first.cards.map(\.bvid)))
        for order in [SpaceVideoOrder.mostPlayed, .mostFavourited] {
            let page = try await Self.client.spaceVideos(mid: mid, order: order)
            #expect(page.cards.count == 20, "\(order)")
        }
    }

    @Test func uploaderCollections() async throws {
        let d = try await Self.detail.value
        let season = try #require(d.collection)
        let page = try await Self.client.uploaderCollections(mid: d.owner.mid)
        #expect(page.collections.contains { $0.kind == .season && $0.collectionID == season.id })
        let videos = try await Self.client.collectionVideos(season.spaceCollection)
        #expect(videos.cards.first?.bvid == season.episodes.first?.bvid, "episode order")
        #expect(videos.cards.count == 30 && videos.nextPage == 2)
        let series = try #require(page.collections.first { $0.kind == .series })
        let seriesVideos = try await Self.client.collectionVideos(series)
        #expect(!seriesVideos.cards.isEmpty)
    }

    /// The login-only reads exist and say so (-101) instead of failing in some other way.
    @Test func loginOnlyReadsAnswerNotLoggedIn() async throws {
        let d = try await Self.detail.value
        let c = Self.client
        let errors: [BiliError?] = [
            await #expect(throws: BiliError.self) { _ = try await c.aiSummary(bvid: d.bvid, cid: d.cid, uploaderMID: d.owner.mid) },
            await #expect(throws: BiliError.self) { _ = try await c.historyEntries() },
            await #expect(throws: BiliError.self) { _ = try await c.isHistoryPaused() },
            await #expect(throws: BiliError.self) { _ = try await c.followings(mid: d.owner.mid) },
            await #expect(throws: BiliError.self) { _ = try await c.accountProfile() },
        ]
        #expect(errors.allSatisfy { $0?.isNotLoggedIn == true }, "\(errors)")
        // Favourite lists answer anonymously but leave out everything not public.
        _ = try await c.createdFavFolders(mid: d.owner.mid)
    }
}

// MARK: - Request gate

enum LiveGateError: LocalizedError {
    case onHold(String)
    var errorDescription: String? {
        switch self {
        case let .onHold(host): "\(host) answered risk control in this run; not calling it for 10 minutes"
        }
    }
}

/// Sends the test client's requests through `LiveGate`.
final class LiveGateProtocol: URLProtocol, @unchecked Sendable {
    private var loading: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        loading = Task {
            do {
                let (data, response) = try await LiveGate.shared.send(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() { loading?.cancel() }
}

actor LiveGate {
    static let shared = LiveGate()

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [LiveGateProtocol.self]
        return c
    }

    private let session: URLSession
    private var tail: Task<Void, Never>?
    private var lastFinished = Date.distantPast
    private var holds: [String: Date] = [:]

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpAdditionalHeaders = ["User-Agent": BiliClient.userAgent, "Referer": BiliClient.referer,
                                   "Origin": BiliClient.referer, "Accept": "application/json, text/plain, */*"]
        session = URLSession(configuration: c)
    }

    /// Runs requests strictly one after another.
    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let previous = tail
        let work = Task { () async throws -> (Data, URLResponse) in
            await previous?.value
            return try await self.perform(request)
        }
        tail = Task { _ = try? await work.value }
        return try await work.value
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let host = request.url?.host ?? ""
        if let until = holds[host], until > Date() { throw LiveGateError.onHold(host) }
        let wait = 2.5 - Date().timeIntervalSince(lastFinished)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        defer { lastFinished = Date() }
        let (data, response) = try await session.data(for: request)
        struct Probe: Decodable { let code: Int? }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let code = (try? JSONDecoder().decode(Probe.self, from: data))?.code
        print("LIVE GET \(host)\(request.url?.path ?? "") → HTTP \(status), code \(code.map(String.init) ?? "-")")
        if status == 412 || [-352, -412, -799].contains(code ?? 0) {
            holds[host] = Date().addingTimeInterval(600)
            print("LIVE \(host) answered risk control; holding it for 10 minutes")
        }
        return (data, response)
    }
}
