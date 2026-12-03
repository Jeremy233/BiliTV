import Foundation
import BiliKit

/// Danmaku for `-useMocks`, made to look like a real audience: short lines, mostly white, a few in
/// colour, the odd one fixed at the top or bottom, about one a second with a burst now and then.
struct MockDanmakuService: DanmakuService {
    func cid(bvid: String, page: Int) async throws -> Int { 1 }

    private static let lines = [
        "来了来了", "前排", "好美啊", "这是哪里", "4K 太清楚了", "封面没骗我", "UP 主辛苦了", "收藏了慢慢看", "下次一定",
        "已经看了三遍", "这配乐太好听", "日出！", "泪目", "好治愈", "求背景音乐", "电视上看太爽了", "空降成功", "风好大",
        "想去", "哈哈哈哈", "有被美到", "画质好评", "此处应有掌声", "这个镜头怎么拍的", "无人机好稳", "像在看纪录片",
        "火山口那段绝了", "想住这里", "小卖部老板好可爱", "一个人出发好酷", "颜色太舒服了", "看饿了", "原来岛上是这样的",
        "海好蓝", "第一次见这种云", "终于更新了", "坐等冰岛篇", "这段可以做壁纸",
    ]
    private static let colors: [UInt32] = [0xFFD166, 0x8EE3FF, 0xFFA9C1, 0x9BE79B]

    func segment(cid: Int, index: Int) async throws -> [Danmaku] {
        let base = (index - 1) * 360_000
        var out: [Danmaku] = []
        var t = 400
        var n = 0
        while t < 360_000 {
            let roll = (n * 7919 + index * 104_729) % 100
            let mode: Int32 = roll < 3 ? 5 : (roll < 5 ? 4 : 1)
            let color: UInt32 = roll % 9 == 0 ? Self.colors[n % Self.colors.count] : 0xFFFFFF
            out.append(Danmaku(id: Int64(index * 100_000 + n), progressMs: Int32(base + t), mode: mode,
                               fontSize: roll == 42 ? 36 : 25, color: color,
                               content: Self.lines[(n * 31 + index) % Self.lines.count], weight: Int32(3 + roll % 8)))
            // About one a second, with a burst every twenty seconds or so.
            t += (n % 23) < 5 ? 260 : 700 + (roll * 13) % 900
            n += 1
        }
        return out
    }
}
