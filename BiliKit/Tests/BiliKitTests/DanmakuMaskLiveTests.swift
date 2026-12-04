import CoreGraphics
import Foundation
import Testing
@testable import BiliKit

/// Live check for 人像防挡 (rules: ``DiscoveryLive``): the mask of BV1AM4y1M71p (a dance video,
/// cid 364849402, 116 s, 30 fps), fetched the way the player does: the mask's address, the header
/// and index in one range request, then one segment.
extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct DanmakuMask {
        let client = DiscoveryLiveSupport.client

        @Test func fetchAndDecode() async throws {
            let info = try #require(try await client.danmakuMask(aid: 931_463_745, cid: 364_849_402))
            #expect(info.fps == 30 && info.url.path.hasSuffix(".webmask"))
            let head = try await client.danmakuMaskBytes(info.url, from: 0, to: 4096)
            let index = try DanmakuMaskIndex(head.prefix(try DanmakuMaskIndex.length(header: head)))
            #expect(index.segments.count == 12 && index.segments.map(\.start) == (0..<12).map { $0 * 10_000 })
            let segment = index.segments[3]
            let frames = try DanmakuMaskDecoder.frames(inSegment: try await client.danmakuMaskBytes(info.url, from: segment.offset, to: segment.end))
            #expect(frames.count == 300 && frames.first?.time == 30_000 && frames.last?.time == 39_967)
            #expect(frames.allSatisfy { $0.shape.viewBox.size == CGSize(width: 320, height: 180) && !$0.shape.paths.isEmpty })
        }
    }
}
