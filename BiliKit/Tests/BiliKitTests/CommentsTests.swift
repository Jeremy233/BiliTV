import Foundation
import Testing
@testable import BiliKit

/// `comments-main.json`: a scrubbed anonymous `x/v2/reply/wbi/main` page (most liked), with the
/// texts replaced and the uploader's like set on one comment by hand. `comments-replies.json`: a
/// scrubbed `x/v2/reply/reply` page.
@Suite struct CommentsTests {
    @Test func feedLoggedOut() throws {
        let feed = try fixture("comments-main", as: ReplyMainDTO.self).feed
        #expect(feed.total == 3614)
        #expect(feed.next == nil, "logged out the server ends the list after the first page")
        #expect(feed.pinned.map(\.id) == [277_469_767_504])
        #expect(feed.comments.map(\.id) == [269_527_348_193, 269_713_913_457, 270_982_472_337])
    }

    @Test func pinnedByUploader() throws {
        let pinned = try #require(try fixture("comments-main", as: ReplyMainDTO.self).feed.pinned.first)
        #expect(pinned.isPinned && pinned.isByUploader)
        #expect(pinned.mid == 10001)
        #expect(pinned.comment.userName == "示例用户1")
        #expect(pinned.comment.replyCount == 10 && pinned.replyText == "共10条回复")
        #expect(pinned.comment.replies.count == 1)
        #expect(pinned.timeText == "430天前发布")
    }

    @Test func entryDetails() throws {
        let c = try fixture("comments-main", as: ReplyMainDTO.self).feed.comments
        let first = c[0]
        #expect(first.comment.message == "4:33 这里的配乐是什么？还有 2#12:48 那段也好看")
        #expect(first.timestamps == [CommentTimestamp(text: "4:33", seconds: 273, part: nil),
                                     CommentTimestamp(text: "2#12:48", seconds: 768, part: 2)])
        #expect(first.pictures.map(\.absoluteString) == ["https://i0.hdslb.com/bfs/fixture/img-50.jpg",
                                                         "https://i0.hdslb.com/bfs/fixture/img-52.jpg"])
        #expect(first.level == 5 && first.comment.likes == 218)
        #expect(first.comment.time == Date(timeIntervalSince1970: 1_753_937_978))
        #expect(first.replyText == "共69条回复")
        #expect(!first.isPinned && !first.isByUploader && !first.upLiked && !first.upReplied && first.labels.isEmpty)

        let liked = c[1]
        #expect(liked.upLiked && liked.upReplied)
        #expect(liked.labels == ["UP主觉得很赞"])
        #expect(liked.timestamps.isEmpty)
        #expect(c[2].pictures.count == 1)
    }

    @Test func cursorPaging() throws {
        let feed = try envelope(#"""
        {"code":0,"data":{"cursor":{"is_end":false,"all_count":50,"pagination_reply":{"next_offset":"{\"type\":1,\"data\":{\"cursor\":17}}"}},
          "replies":[{"rpid":1,"member":{"mid":"5","uname":"a"},"content":{"message":"hi"}}],"top_replies":null,"upper":{"mid":9}}}
        """#, as: ReplyMainDTO.self).feed
        #expect(feed.next == CommentCursor(offset: #"{"type":1,"data":{"cursor":17}}"#))
        #expect(feed.comments.first?.mid == 5)
        #expect(feed.pinned.isEmpty)
        let ended = try envelope(#"{"code":0,"data":{"cursor":{"is_end":true,"pagination_reply":{"next_offset":"x"}},"replies":[]}}"#,
                                 as: ReplyMainDTO.self).feed
        #expect(ended.next == nil && ended.total == 0)
    }

    /// Emote codes in the text come with their pictures.
    @Test func emotes() throws {
        let feed = try envelope(#"""
        {"code":0,"data":{"cursor":{"is_end":true},"replies":[{"rpid":1,"member":{"mid":"5","uname":"a"},
          "content":{"message":"好看[大哭][妙啊]","emote":{"[大哭]":{"url":"https://i0.hdslb.com/bfs/emote/cry.png","meta":{"size":1}},
          "[妙啊]":{"url":"","meta":{"size":1}}}}}]}}
        """#, as: ReplyMainDTO.self).feed
        #expect(feed.comments.first?.emotes == ["[大哭]": try #require(URL(string: "https://i0.hdslb.com/bfs/emote/cry.png"))])
    }

    @Test func replies() throws {
        let page = try fixture("comments-replies", as: ReplyThreadDTO.self).replyPage(requested: 1)
        #expect(page.root?.id == 269_527_348_193)
        #expect(page.replies.map(\.id) == [269_530_769_809, 270_749_468_352, 269_532_482_513])
        #expect(page.total == 69 && page.nextPage == 2)
        #expect(page.replies.allSatisfy { !$0.isByUploader })
        let last = try fixture("comments-replies", as: ReplyThreadDTO.self).replyPage(requested: 23)
        #expect(last.nextPage == nil)
    }

    @Test func timestampForms() {
        func seconds(_ s: String) -> [Int] { CommentTimestamp.find(in: s).map(\.seconds) }
        #expect(seconds("1:02:03 开始") == [3723])
        #expect(seconds("在12：48处") == [768], "full-width colon")
        #expect(seconds("125:30 和 0:05") == [7530, 5])
        #expect(seconds("12:61") == [], "seconds over 59")
        #expect(seconds("1:75:00") == [], "minutes over 59 with hours")
        #expect(seconds("2024:12 或 1:2 或 3:4:5") == [], "four-digit minutes and one-digit seconds")
        #expect(seconds("没有时间") == [])
        #expect(CommentTimestamp.find(in: "P3 在 3#1:00:00") == [CommentTimestamp(text: "3#1:00:00", seconds: 3600, part: 3)])
    }
}
