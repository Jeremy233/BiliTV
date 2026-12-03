import Foundation
import Testing
@testable import BiliKit

/// Checks against the real service for the discovery endpoints (search, popular, zones, dynamics).
/// They run only with `BILIKIT_LIVE=1`, anonymously, as GET requests one at a time and at least
/// 2.5 s apart (repository rule). A 412, or code -352/-412/-799, stops further requests to that
/// host for 10 minutes. The other `*LiveTests` files add their suites to this one.
@Suite(.serialized, .enabled(if: DiscoveryLiveSupport.isEnabled))
struct DiscoveryLive {}

/// What the discovery live checks share.
enum DiscoveryLiveSupport {
    static let isEnabled = ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"

    /// Anonymous client (memory cookies, never the Keychain) whose requests all go through ``Pacer``.
    static let client: BiliClient = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PacedProtocol.self]
        return BiliClient(persistence: MemoryCookiePersistence(), configuration: config)
    }()

    static let pacer = Pacer()

    struct HostCoolingDown: Error, CustomStringConvertible {
        let host: String
        var description: String { "\(host) answered 412/-352/-412/-799 earlier; not calling it again for 10 minutes" }
    }

    actor Pacer {
        private var busy = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var lastEnd: ContinuousClock.Instant?
        private var blockedUntil: [String: ContinuousClock.Instant] = [:]
        private let session: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.urlCache = nil
            config.timeoutIntervalForRequest = 15
            config.httpAdditionalHeaders = ["User-Agent": BiliClient.userAgent, "Referer": BiliClient.referer,
                                            "Origin": BiliClient.referer, "Accept": "application/json, text/plain, */*"]
            return URLSession(configuration: config)
        }()

        func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
            if busy { await withCheckedContinuation { waiting.append($0) } } else { busy = true }
            defer { if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() } }

            let host = request.url?.host ?? ""
            if let until = blockedUntil[host], until > .now { throw HostCoolingDown(host: host) }
            if let lastEnd { try await Task.sleep(until: lastEnd + .milliseconds(2500), clock: .continuous) }
            defer { lastEnd = .now }

            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["code"] as? Int
            if status == 412 || [-352, -412, -799].contains(code) { blockedUntil[host] = .now + .seconds(600) }
            return (data, response)
        }
    }

    final class PacedProtocol: URLProtocol, @unchecked Sendable {
        private var loading: Task<Void, Never>?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let request = request
            loading = Task {
                do {
                    let (data, response) = try await DiscoveryLiveSupport.pacer.send(request)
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
}

extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct Search {
        let client = DiscoveryLiveSupport.client

        @Test func videosWithSortAndDuration() async throws {
            let page = try await client.searchVideos("原神", order: .views, duration: .from10To30)
            #expect(page.cards.count >= 10 && page.numPages > 1)
            // The duration filter holds: every result is 10–30 minutes long.
            #expect(page.cards.allSatisfy { (600...1800).contains($0.durationSeconds ?? -1) })
            #expect(page.cards.allSatisfy { !$0.title.contains("<em") && $0.ownerMID > 0 })
        }

        @Test func videosPage2() async throws {
            let page = try await client.searchVideos("原神", order: .newest, page: 2)
            #expect(page.page == 2 && !page.cards.isEmpty)
        }

        /// Region-dependent: from outside mainland China only titles licensed abroad are found.
        @Test func bangumi() async throws {
            let page = try await client.searchBangumi("凡人修仙传")
            let s = try #require(page.seasons.first { $0.title.contains("凡人修仙传") })
            #expect(s.seasonID > 0 && s.mediaID > 0 && s.cover != nil && !s.episodesText.isEmpty)
            #expect(s.typeName == "国创")
        }

        @Test func films() async throws {
            let page = try await client.searchFilms("人生一串")
            #expect(!page.seasons.isEmpty)
            #expect(page.seasons.allSatisfy { $0.typeName == "纪录片" && $0.seasonID > 0 })
        }

        @Test func liveRooms() async throws {
            let page = try await client.searchLiveRooms("原神")
            #expect(page.rooms.count >= 5 && page.numPages > 1)
            #expect(page.rooms.allSatisfy { $0.roomID > 0 && !$0.streamerName.isEmpty && $0.cover != nil })
        }

        @Test func overview() async throws {
            let o = try await client.searchAll("原神")
            #expect(!o.videos.cards.isEmpty && o.videos.numPages > 1)
            #expect((o.counts[.video] ?? 0) > 0 && (o.counts[.user] ?? 0) > 0)
            #expect(!o.users.isEmpty)
        }

        @Test func suggestions() async throws {
            let terms = try await client.searchSuggestions("yuanshen")
            #expect(!terms.isEmpty && terms.contains { $0.contains("原神") })
        }

        @Test func trending() async throws {
            let words = try await client.trendingSearches()
            #expect(words.count >= 5)
            #expect(words.compactMap(\.rank).first == 1)
            #expect(words.contains { $0.markIcon != nil })
        }
    }
}
