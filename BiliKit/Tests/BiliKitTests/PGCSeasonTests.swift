import Foundation
import Testing
@testable import BiliKit

@Suite struct PGCSeasonTests {
    func season(_ fixture: String) throws -> PGCSeason {
        try pgcFixture(fixture, as: PGCSeasonDTO.self).season()
    }

    /// 人生一串 第四季 (ss45189): ongoing 大会员 documentary, not region-locked here.
    @Test func season() throws {
        let s = try season("pgc-season")
        #expect(s.seasonID == 45189)
        #expect(s.mediaID == 20257874)
        #expect(s.channel == .documentary)
        #expect(s.title == "人生一串 第四季")
        #expect(s.originalTitle == nil)
        #expect(s.cover?.scheme == "https")
        // The sibling entry of this season carries the 16:9 art.
        #expect(s.horizontalCover?.absoluteString == "https://i0.hdslb.com/bfs/bangumi/image/bc121486d8288e33bc253564f95b325182128f80.png")
        #expect(!s.synopsis.isEmpty)
        #expect(s.rating == nil && s.ratingCount == nil)
        #expect(s.stats.views == 34_567_497)
        #expect(s.stats.followers == 4_068_998)
        #expect(s.stats.followText == "416.3万系列追剧")
        #expect(s.publishText == "11月05日11:00")
        #expect(s.updateText == "每周四11:00更新")
        #expect(s.isStarted && !s.isFinished)
        #expect(s.areas == ["中国大陆"])
        #expect(s.styles == ["美食", "人文"])

        #expect(s.episodes.map(\.id) == [7374594, 7519389, 8379987])
        let ep = s.episodes[0]
        #expect(ep.aid == 117_556_006_356_800)
        #expect(ep.bvid == "BV1KBxS6DEuc")
        #expect(ep.cid == 43_461_705_860)
        #expect(ep.title == "1")
        #expect(ep.longTitle == "同道中人")
        #expect(ep.displayTitle == "第1集 同道中人")
        #expect(ep.duration == 3392.64)
        #expect(ep.badge == PGCBadge(text: "会员", color: "#FB7299"))
        #expect(ep.access == .membership)
        #expect(!ep.isRegionLimited)
        #expect(ep.published == Date(timeIntervalSince1970: 1_793_847_602))
        #expect(ep.opening == nil && ep.ending == nil)
        let trailer = s.episodes[2]
        #expect(trailer.badge?.text == "预告")
        #expect(trailer.access == .free)

        #expect(s.sections.map(\.title) == ["特别企划", "美食纯享"])
        #expect(s.sections[1].episodes.first?.access == .membership)
        #expect(s.episode(id: 7520109)?.displayTitle == "泰山跑山羊")

        #expect(s.siblings.map(\.seasonID) == [24439, 27759, 39188, 45189])
        #expect(s.siblings[0].title == "第一季")
        #expect(s.siblings[0].progressText == "全6集")
        #expect(s.siblings[0].badge?.text == "出品")
        #expect(s.siblings[0].statText == "1.7亿")

        #expect(s.rights == PGCRights(regionLimited: false, allowsPreview: true, requiresMembership: true, isPaid: false,
                                      price: nil, paymentTip: "大会员专享观看特权哦~"))
        #expect(s.user == PGCUserStatus(isLoggedIn: false, isFollowing: false, followStatus: nil, hasPaid: false,
                                        lastEpisodeID: nil, lastPosition: nil))
        #expect(s.unavailableReason == nil)
    }

    /// 美妙射击部 (ss28621): every episode answers 受限 outside mainland China.
    @Test func regionLockedSeason() throws {
        let s = try season("pgc-season-region-locked")
        #expect(s.title == "美妙射击部")
        #expect(s.rating == 9.4 && s.ratingCount == 2601)
        #expect(s.staff.hasPrefix("原作："))
        #expect(s.cast.contains("Machico"))
        #expect(s.horizontalCover == nil)
        #expect(s.episodes.filter(\.isRegionLimited).count == s.episodes.count)
        let ep = s.episodes[0]
        #expect(ep.badge == PGCBadge(text: "受限", color: "#999999"))
        #expect(ep.access == .membership)
        #expect(ep.opening == 40...129)
        #expect(ep.ending == 1280...1369)
        #expect(s.sections.map(\.title) == ["SP·总集篇"])
        #expect(s.rights.regionLimited)
        #expect(s.unavailableReason == .regionLocked)
    }

    /// 想你了 (ss261320): announced film, only a PV so far.
    @Test func upcomingSeason() throws {
        let s = try season("pgc-season-upcoming")
        #expect(!s.isStarted)
        #expect(s.episodes.isEmpty)
        #expect(s.sections.first?.episodes.first?.access == .free)
        #expect(s.unavailableReason == .notYetPublished(releaseText: "12月09日10:00上映"))
        #expect(s.unavailableReason?.message == "尚未上线（12月09日10:00上映）")
        #expect(!s.rights.isPaid)
    }

    /// 蜘蛛侠：崭新之日 (ss218526): ¥6 film, region-locked here.
    @Test func paidSeason() throws {
        let s = try season("pgc-season-paid")
        #expect(s.rights.isPaid)
        #expect(s.rights.price == "6.0")
        #expect(!s.rights.requiresMembership)
        #expect(s.episodes.first?.access == .paid)
        #expect(s.episodes.first?.displayTitle == "原版")
        #expect(s.siblings.count == 11)
    }

    @Test func mediaIDLookup() throws {
        #expect(try pgcFixture("pgc-review-user", as: PGCReviewUser.self).media?.season_id?.value == 28621)
    }

    @Test func related() throws {
        let cards = try pgcFixture("pgc-related", as: PGCRelatedDTO.self).cards
        #expect(cards.map(\.seasonID) == [111333, 330052, 24439])
        let c = cards[0]
        #expect(c.title == "老馆正浪")
        #expect(c.badge == PGCBadge(text: "出品", color: "#00C0FF"))
        #expect(c.progressText == "全8集")
        #expect(c.statText == "8444.4万")
        #expect(c.subtitle == "多年坚守守住老味道")
        #expect(c.seasonType == 3)
    }

    @Test func missingSeasonIDIsAnError() throws {
        let json = #"{"code":0,"message":"success","result":{"title":"x"}}"#
        let dto = try JSONDecoder().decode(Envelope<PGCSeasonDTO>.self, from: Data(json.utf8)).unwrap()
        #expect(throws: BiliError.self) { try dto.season() }
    }
}
