import CryptoKit
import Foundation
import Testing
@testable import BiliKit

/// The lookup 空降助手 sends, against the real BilibiliSponsorBlock service (a third party, not
/// Bilibili): `BILIKIT_LIVE=1 swift test --filter SponsorSkipLiveTests`. One anonymous GET, without
/// cookies, for the bucket of a famous public video (docs/api/sponsor-skip.md).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"))
struct SponsorSkipLiveTests {
    @Test func theBucketOfAPublicVideo() async throws {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: SponsorSkipAPI.url(bvid: "BV1GJ411x7h7"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let videos = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        var segments = 0
        for video in videos {
            let id = try #require(video["videoID"] as? String)
            let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
            #expect(hash.hasPrefix("d5c2"), "\(id) is not in the bucket asked for")
            let marks = video["segments"] as? [[String: Any]] ?? []
            let cids = Set(marks.compactMap { ($0["cid"] as? String).flatMap(Int.init) ?? $0["cid"] as? Int })
            segments += cids.map { SponsorSkipAPI.segments(in: data, bvid: id, cid: $0).count }.reduce(0, +)
        }
        // The bucket held seven videos with ten skippable segments on 2026-12-03.
        #expect(videos.isEmpty || segments > 0, "nothing in the answer decodes")
    }
}
