import Foundation
import Testing
@testable import BiliKit

/// Live checks for zones (rules: ``DiscoveryLive``).
extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct Zones {
        let client = DiscoveryLiveSupport.client

        /// The home page embeds its channel config as JS string literals holding JSON:
        /// `channel_list:{ai:"{\"channelId\":25,\"tid\":1011,…}",…,sort:"[\"anime\",…]",…}`.
        struct ChannelConfig {
            struct Channel: Decodable { let tid: Int?; let route: String?; let name: String? }
            var channels: [String: Channel] = [:]
            var sort: [String] = []
            var popularPageSort: [String] = []

            init(html: String) throws {
                let parts = html.components(separatedBy: "channel_list:{")
                let block = try #require(parts.count > 1 ? parts[1] : nil, "no channel_list in the home page")
                let pair = try Regex(#"([A-Za-z_]+):"((?:[^"\\]|\\.)*)""#)
                for match in block.matches(of: pair) {
                    guard let key = match.output[1].substring.map(String.init),
                          let literal = match.output[2].substring.map(String.init) else { continue }
                    // The literal's escapes (\" and /) are valid JSON string escapes.
                    let json = try JSONDecoder().decode(String.self, from: Data("\"\(literal)\"".utf8))
                    switch key {
                    case "sort": sort = try JSONDecoder().decode([String].self, from: Data(json.utf8))
                    case "popular_page_sort": popularPageSort = try JSONDecoder().decode([String].self, from: Data(json.utf8))
                    default: channels[key] = try? JSONDecoder().decode(Channel.self, from: Data(json.utf8))
                    }
                }
            }
        }

        @Test func tablesMatchTheHomePage() async throws {
            let html = String(decoding: try await client.getData("https://www.bilibili.com/"), as: UTF8.self)
            let config = try ChannelConfig(html: html)
            // The page renders 1016 with its i18n label 户外; the config's own name is 户外潮流.
            let renamed = ["outdoors": "户外"]
            let zones = config.sort.compactMap { route -> Zone? in
                guard let c = config.channels[route], let tid = c.tid, tid > 0, let name = c.name else { return nil }
                return Zone(tid: tid, name: renamed[route] ?? name, route: route)
            }
            #expect(zones == Zone.all)

            let tabs = config.popularPageSort.compactMap { config.channels[$0] }
            #expect(tabs.map(\.route) == RankingTab.all.map(\.route))
            #expect(tabs.map(\.name) == RankingTab.all.map(\.name))
            for (channel, tab) in zip(tabs, RankingTab.all) {
                if case let .videos(tid) = tab.kind { #expect(channel.tid ?? 0 == tid, "\(tab.name)") }
            }
        }

        @Test func everyZoneHasAFeed() async throws {
            for zone in Zone.all {
                let page = try await client.zoneVideos(tid: zone.tid)
                #expect(page.cards.count >= 10 && page.nextPage == 2, "\(zone.name)")
            }
        }

        @Test func pagingAndEnd() async throws {
            let first = try await client.zoneVideos(tid: 1005)
            let second = try await client.zoneVideos(tid: 1005, page: 2)
            #expect(!second.cards.isEmpty && second.nextPage == 3)
            #expect(Set(first.cards.map(\.bvid)).isDisjoint(with: second.cards.map(\.bvid)))
            let end = try await client.zoneVideos(tid: 1005, page: 200)
            #expect(end.cards.isEmpty && end.nextPage == nil)
        }

        @Test func subZoneIdsAreRejected() async throws {
            await #expect { _ = try await client.zoneVideos(tid: 2037) } throws: {
                if case .api(-400, _) = $0 as? BiliError { return true }
                return false
            }
        }
    }
}
