import Foundation
import Testing
@testable import BiliKit

@Suite struct PGCFollowTests {
    /// Hand-built: a filled list can't be fetched without login. The field names are the ones
    /// space.bilibili.com's own code reads from `x/space/bangumi/follow/list` (checked 2026-12-02).
    static let synthetic = """
    {"code":0,"message":"0","ttl":1,"data":{"list":[
      {"season_id":1001,"season_type":1,"season_type_name":"番剧","title":"原名","translated_title":"译名",
       "summary":"简介","cover":"http://i0.hdslb.com/bfs/bangumi/fake.jpg","badge_info":{"text":"会员","bg_color":"#FB7299"},
       "new_ep":{"index_show":"全12话"},"follow_status":2,"progress":"看到第3话","areas":[{"name":"日本"}],"both_follow":false},
      {"season_id":"1002","title":"B","follow_status":9,"progress":""}
    ],"total":30,"pn":1,"ps":24}}
    """

    @Test func followList() throws {
        let dto = try JSONDecoder().decode(Envelope<PGCFollowListDTO>.self, from: Data(Self.synthetic.utf8)).unwrap()
        let page = dto.page(requested: 1, pageSize: 24)
        #expect(page.total == 30)
        #expect(page.nextPage == 2)
        #expect(page.items.map(\.id) == [1001, 1002])
        let first = page.items[0]
        #expect(first.card.title == "译名")
        #expect(first.card.subtitle == "简介")
        #expect(first.card.progressText == "全12话")
        #expect(first.card.badge == PGCBadge(text: "会员", color: "#FB7299"))
        #expect(first.card.cover?.scheme == "https")
        #expect(first.status == .watching)
        #expect(first.watchProgress == "看到第3话")
        #expect(page.items[1].status == nil)
        #expect(page.items[1].watchProgress == nil)
        #expect(dto.page(requested: 2, pageSize: 24).nextPage == nil)
    }

    /// Real anonymous answer for someone else's list.
    @Test func privateListIsAnAPIError() throws {
        do {
            _ = try pgcFixture("pgc-follow-list-private", as: PGCFollowListDTO.self)
            Issue.record("expected an error")
        } catch let BiliError.api(code, message) {
            #expect(code == 53013)
            #expect(message == "用户隐私设置未公开")
        }
    }

    @Test func titles() {
        #expect(PGCFollowStatus.allCases.map(\.title) == ["想看", "在看", "看过"])
        #expect(PGCFollowKind.allCases.map(\.title) == ["追番", "追剧"])
    }
}
