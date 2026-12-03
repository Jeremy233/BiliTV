import Foundation
import BiliKit

/// Synthetic comments for `-useMocks`: a steady stream of scrolling ones plus some top / bottom.
struct MockDanmakuService: DanmakuService {
    func cid(bvid: String, page: Int) async throws -> Int { 1 }

    func segment(cid: Int, index: Int) async throws -> [Danmaku] {
        let base = Int32((index - 1) * 360_000)
        let colors: [UInt32] = [0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFE0302, 0x00CD00, 0xFFD302, 0x4266BE]
        return (0..<1800).map { i in
            let mode: Int32 = i % 23 == 0 ? 5 : (i % 31 == 0 ? 4 : 1)
            return Danmaku(id: Int64(index * 10_000 + i), progressMs: base + Int32(i * 200),
                           mode: mode, fontSize: i % 17 == 0 ? 36 : 25, color: colors[i % colors.count],
                           content: i % 3 == 0 ? "测试弹幕 \(i) 前方高能" : "mock #\(i)")
        }
    }
}
