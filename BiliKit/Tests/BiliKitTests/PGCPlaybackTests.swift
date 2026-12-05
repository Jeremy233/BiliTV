import Foundation
import Testing
@testable import BiliKit

@Suite struct PGCPlaybackTests {
    func checked(_ json: Data) throws -> PlayURLData {
        try BiliClient.checkedPGCPlayURL(json, decoder: JSONDecoder())
    }

    /// Free trailer ep8379987, anonymous: DASH up to 480P.
    @Test func freeEpisodeServesDash() throws {
        let p = try checked(pgcFixtureData("pgc-playurl"))
        #expect(p.quality == 32)
        #expect(p.timelength == 48704)
        #expect(p.acceptQuality == [120, 112, 80, 64, 32, 16])
        let dash = try #require(p.dash)
        #expect(dash.video.map(\.id) == [32, 32])
        #expect(dash.video.map(\.codecName) == ["AVC", "HEVC"])
        #expect(dash.video[0].segmentBase != nil)
        #expect(dash.audio.map(\.id) == [30216])
    }

    /// 大会员 ep7374594, anonymous: code 0, but only a 6-minute MP4 preview.
    @Test func membershipPreviewIsRefused() throws {
        #expect(throws: PGCPlaybackError.membershipRequired) { try checked(pgcFixtureData("pgc-playurl-preview")) }
    }

    /// ep285987 from outside mainland China: 6002003.
    @Test func regionLockIsRefused() throws {
        #expect(throws: PGCPlaybackError.regionLocked) { try checked(pgcFixtureData("pgc-playurl-region")) }
    }

    /// An episode that isn't out yet answers like a missing one.
    @Test func notFoundStaysAnAPIError() throws {
        do {
            _ = try checked(pgcFixtureData("pgc-playurl-not-found"))
            Issue.record("expected an error")
        } catch let BiliError.api(code, message) {
            #expect(code == -404)
            #expect(message == "啥都木有")
        }
    }

    /// Answers not seen live (no such episode reachable from here); shapes from the same endpoint.
    @Test func otherRefusals() throws {
        func json(_ s: String) -> Data { Data(s.utf8) }
        #expect(throws: PGCPlaybackError.regionLocked) {
            try checked(json(#"{"code":-10403,"message":"抱歉您所在地区不可观看！"}"#))
        }
        #expect(throws: PGCPlaybackError.membershipRequired) {
            try checked(json(#"{"code":-10403,"message":"大会员专享限制"}"#))
        }
        #expect(throws: PGCPlaybackError.paymentRequired) {
            try checked(json(#"{"code":0,"message":"success","result":{"quality":32,"is_preview":1,"status":8,"is_drm":false}}"#))
        }
        #expect(throws: PGCPlaybackError.drmProtected) {
            try checked(json(#"{"code":0,"message":"success","result":{"quality":80,"is_preview":0,"status":2,"is_drm":true}}"#))
        }
        #expect(throws: BiliError.self) { try checked(json(#"{"code":-352,"message":"-352"}"#)) }
    }

    @Test func messages() {
        #expect(PGCPlaybackError.regionLocked.message == "抱歉，该内容在你所在的地区不可观看")
        #expect(PGCPlaybackError.membershipRequired.message == "该内容需要开通大会员后观看")
        #expect(PGCPlaybackError.paymentRequired.message == "该内容需要购买后观看")
        #expect(PGCPlaybackError.drmProtected.message == "该内容受版权保护（DRM），暂不支持播放")
        #expect(PGCPlaybackError.notYetPublished(releaseText: nil).message == "该内容尚未上线")
        #expect("\(PGCPlaybackError.regionLocked)" == PGCPlaybackError.regionLocked.message)
    }

    @Test func access() {
        #expect(PGCAccess(status: 2) == .free)
        #expect(PGCAccess(status: 0) == .free)
        #expect([6, 7, 13].map(PGCAccess.init(status:)) == [.membership, .membership, .membership])
        #expect(PGCAccess(status: 8) == .paid)
    }
}
