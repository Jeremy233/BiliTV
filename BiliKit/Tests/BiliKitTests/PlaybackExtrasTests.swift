import Foundation
import Testing
@testable import BiliKit

/// `playback-dm-filter.json`: hand-written `x/dm/filter/user` answer in the documented shape (login
/// only, never seen filled): keywords, regular expressions with and without slashes, a user rule, a
/// blank filter, a null item and numbers sent as strings.
@Suite struct PlaybackExtrasTests {
    @Test func blocklistKeywordsAndPatterns() throws {
        let list = try fixture("playback-dm-filter", as: DanmakuFilterDTO.self).blocklist
        #expect(list.keywords == ["剧透", "示例屏蔽词"])
        #expect(list.patterns == ["^前方.*高能$", "哈{4,}"])
        #expect(!list.isEmpty)
    }

    @Test func emptyAndLoggedOut() throws {
        #expect(try envelope(#"{"code":0,"data":{"rule":null}}"#, as: DanmakuFilterDTO.self).blocklist.isEmpty)
        #expect(throws: BiliError.self) {
            try envelope(#"{"code":-101,"message":"账号未登录","ttl":1}"#, as: DanmakuFilterDTO.self)
        }
    }
}
