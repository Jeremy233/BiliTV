import Foundation
import Testing
@testable import BiliKit

/// The danmaku socket's servers and commands. `live-danmu-info.json` is a real `getDanmuInfo` answer
/// with the token removed; `live-danmu-msg.json` is a captured `DANMU_MSG` with user, text and ids replaced;
/// the others are built from captured shapes (`WATCHED_CHANGE`) or the room page's own handlers.
@Suite struct LiveDanmakuEventTests {
    private func event(_ json: String) -> LiveEvent? { LiveEvent(command: Data(json.utf8)) }

    @Test func capturedDanmaku() throws {
        let url = try #require(Bundle.module.url(forResource: "live-danmu-msg", withExtension: "json", subdirectory: "Fixtures"))
        let e = LiveEvent(command: try Data(contentsOf: url))
        #expect(e == .danmaku(LiveDanmaku(text: "前方高能", color: 0xFFFFFF, mode: 1, senderName: "弹幕用户")))
    }

    @Test func danmakuWithSuffixedCommandAndNameOnlyInUserObject() {
        let e = event(#"""
        {"cmd":"DANMU_MSG:4:0:2:2:2:0","info":[[0,5,25,16646914,0,0,0,"",0,0,0,"",0,{},"{}",{"user":{"uid":1,"base":{"name":"顶部"}}}],"top",[0,"",0]]}
        """#)
        #expect(e == .danmaku(LiveDanmaku(text: "top", color: 0xFE0302, mode: 5, senderName: "顶部")))
    }

    @Test func viewers() {
        let e = event(#"{"cmd":"WATCHED_CHANGE","data":{"num":161283695,"text_small":"16128.3万","text_large":"16128.3万人看过"}}"#)
        #expect(e == .viewers(count: 161_283_695, text: "16128.3万人看过"))
    }

    @Test func superChat() {
        let current = event(#"""
        {"cmd":"SUPER_CHAT_MESSAGE","data":{"id":42,"price":30,"time":60,"message":"加油",
         "uinfo":{"uid":1,"base":{"name":"新","face":"https://i0.hdslb.com/bfs/face/a.jpg"}},"user_info":{"uname":"旧"}}}
        """#)
        #expect(current == .superChat(LiveSuperChat(id: 42, text: "加油", price: 30, senderName: "新",
                                                    senderFace: URL(string: "https://i0.hdslb.com/bfs/face/a.jpg"), duration: 60)))
        let legacy = event(#"{"cmd":"SUPER_CHAT_MESSAGE","data":{"id":"7","price":"50","message":"m","user_info":{"uname":"旧","face":"//i0.hdslb.com/b.jpg"}}}"#)
        #expect(legacy == .superChat(LiveSuperChat(id: 7, text: "m", price: 50, senderName: "旧",
                                                   senderFace: URL(string: "https://i0.hdslb.com/b.jpg"), duration: 0)))
    }

    @Test func roomState() {
        #expect(event(#"{"cmd":"LIVE","roomid":1,"live_time":1700000000}"#) == .liveStarted)
        #expect(event(#"{"cmd":"PREPARING","roomid":"1"}"#) == .liveEnded)
        #expect(event(#"{"cmd":"CUT_OFF","msg":"违规","roomid":1}"#) == .liveEnded)
        #expect(event(#"{"cmd":"ROOM_CHANGE","data":{"title":"新标题","area_name":"英雄联盟"}}"#) == .titleChanged("新标题"))
    }

    @Test func ignored() {
        #expect(event(#"{"cmd":"POPULARITY_CHANGE","data":{"popularity":1}}"#) == nil)
        #expect(event(#"{"cmd":"DANMU_MSG","info":[]}"#) == nil)
        #expect(event("not json") == nil)
    }

    @Test func danmakuServersWithoutRepeatsAndTheFallbackLast() throws {
        let url = try #require(Bundle.module.url(forResource: "live-danmu-info", withExtension: "json", subdirectory: "Fixtures"))
        let info = try JSONDecoder().decode(Envelope<LiveDanmuInfoDTO>.self, from: Data(contentsOf: url)).unwrap()
        #expect(info.token == "REDACTED")
        #expect(info.urls.map(\.absoluteString) == [
            "wss://hw-sg-live-comet-03.chat.bilibili.com:443/sub",
            "wss://broadcastlv-mixed.chat.bilibili.com:443/sub",
            "wss://broadcastlv.chat.bilibili.com:443/sub",
        ])
    }

    @Test func authPacket() throws {
        let body = try JSONEncoder().encode(LiveAuth(uid: 0, roomid: 7, buvid: "b", key: "k"))
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: AnyHashable])
        #expect(json == ["uid": 0, "roomid": 7, "protover": 3, "buvid": "b", "platform": "web", "type": 2, "key": "k"])
        #expect(LiveAuth.accepted(Data(#"{"code":0}"#.utf8)))
        #expect(!LiveAuth.accepted(Data(#"{"code":-101}"#.utf8)))
    }

    @Test func backoff() {
        #expect((0...6).map(LiveDanmakuSocket.backoff) == [1, 2, 4, 8, 16, 30, 30].map { Duration.seconds($0) })
    }
}
