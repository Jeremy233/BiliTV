import Foundation
import Testing
@testable import BiliKit

/// `account-nav.json` and `account-nav-stat.json` are hand-written logged-in answers (no account data);
/// a logged-out `nav` answers `-101`, which is also checked.
@Suite struct AccountTests {
    @Test func profile() throws {
        let nav = try fixture("account-nav", as: AccountNavDTO.self)
        let p = nav.profile(stat: try fixture("account-nav-stat", as: NavStatDTO.self))
        #expect(p.mid == 10009 && p.name == "示例用户9")
        #expect(p.face?.absoluteString == "https://i0.hdslb.com/bfs/fixture/face-9.jpg")
        #expect(p.level == 5 && p.coins == 321.5)
        #expect(p.isVIP && p.vipLabel == "年度大会员")
        #expect(p.vipExpiry == Date(timeIntervalSince1970: 1_767_196_800))
        #expect(p.following == 120 && p.followers == 45 && p.dynamicCount == 6)
        #expect(nav.wbi_img?.img_url?.hasSuffix("7cd084941338484aae1ad9425b84077c.png") == true)
    }

    @Test func withoutMembership() throws {
        let nav = try envelope(#"""
        {"code":0,"data":{"isLogin":true,"mid":"1","uname":"u","money":"12.5","vipStatus":0,"vipDueDate":1767196800000,
          "vip_label":{"text":"年度大会员"}}}
        """#, as: AccountNavDTO.self)
        let p = nav.profile(stat: NavStatDTO(following: nil, follower: nil, dynamic_count: nil))
        #expect(p.mid == 1 && p.coins == 12.5)
        #expect(!p.isVIP && p.vipLabel == nil && p.vipExpiry == nil, "an expired membership keeps its label in the JSON")
        #expect(p.following == 0 && p.level == 0)
    }

    @Test func loggedOut() {
        let error = #expect(throws: BiliError.self) {
            try envelope(#"{"code":-101,"message":"账号未登录","ttl":1,"data":{"isLogin":false}}"#, as: AccountNavDTO.self)
        }
        #expect(error?.isNotLoggedIn == true)
    }
}
