import Foundation
import Testing
@testable import BiliKit

/// Live checks for 热门 (rules: ``DiscoveryLive``).
extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct Popular {
        let client = DiscoveryLiveSupport.client

        @Test func popularWithReasons() async throws {
            let page = try await client.popularVideos()
            #expect(page.videos.count == 20 && page.nextPage == 2)
            #expect(page.videos.contains { $0.reason != nil })
            #expect(page.videos.allSatisfy { $0.card.cover != nil && $0.card.durationSeconds != nil })
        }

        @Test func weekly() async throws {
            let issues = try await client.weeklyIssues()
            let latest = try #require(issues.first)
            #expect(issues.count > 300 && latest.number > 400)
            #expect(!latest.title.isEmpty && latest.period.contains("第\(latest.number)期"))
            let videos = try await client.weeklyVideos(issue: latest.number)
            #expect(!videos.isEmpty && videos.allSatisfy { $0.reason != nil })
        }

        @Test func mustWatch() async throws {
            let (summary, videos) = try await client.mustWatchVideos()
            #expect(!summary.isEmpty)
            #expect(videos.count > 50 && videos.allSatisfy { $0.reason != nil })
        }

        @Test func everyRankingTab() async throws {
            for tab in RankingTab.all {
                switch (tab.kind, try await client.ranking(tab)) {
                case let (.videos, .videos(cards)):
                    #expect(cards.count >= 50, "\(tab.name)")
                case let (.seasons, .seasons(seasons)):
                    #expect(seasons.count >= 20, "\(tab.name)")
                    #expect(seasons.first?.rank == 1, "\(tab.name)")
                default:
                    Issue.record("\(tab.name): wrong kind of ranking")
                }
            }
        }

        @Test func musicChart() async throws {
            let issues = try await client.musicChartIssues()
            let latest = try #require(issues.first)
            #expect(issues.count > 100 && latest.number > 200)
            #expect(latest.published > Date(timeIntervalSinceNow: -30 * 86400))
            let entries = try await client.musicChart(issueID: latest.id)
            #expect(entries.count >= 10 && entries.first?.rank == 1)
            #expect(entries.allSatisfy { !$0.title.isEmpty && $0.video?.bvid.hasPrefix("BV") == true })
        }
    }
}
