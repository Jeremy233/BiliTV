import Foundation
import Testing
@testable import BiliKit

/// `player-v2.json`: a scrubbed `x/player/wbi/v2` answer for an interactive video; the view points,
/// one subtitle track and the resume point were added by hand (the anonymous capture had none).
/// `player-online.json`: `x/player/online/total` as captured. `player-conclusion.json`: hand-written
/// AI summary in the documented shape (login only).
@Suite struct PlayerExtrasTests {
    @Test func chaptersHighlightsSubtitlesResume() throws {
        let e = try fixture("player-v2", as: PlayerV2DTO.self).extras
        #expect(e.chapters == [
            VideoChapter(title: "开场", start: 0, end: 95, thumbnail: URL(string: "https://i0.hdslb.com/bfs/fixture/img-48.jpg")),
            VideoChapter(title: "第二章", start: 95, end: 300, thumbnail: URL(string: "https://i0.hdslb.com/bfs/fixture/img-47.jpg")),
        ])
        #expect(e.chapters[1].startText == "1:35")
        #expect(e.highlights == [VideoChapter(title: "高能", start: 200, end: 210, thumbnail: nil)])
        #expect(e.subtitles.count == 1)
        let track = try #require(e.subtitles.first)
        #expect(track.isAI && track.lan == "ai-zh" && track.name == "中文（自动生成）")
        #expect(track.url.absoluteString == "https://aisubtitle.hdslb.com/bfs/ai_subtitle/prod/fixture.json")
        #expect(!e.subtitlesNeedLogin && e.hasSubtitles)
        #expect(e.resumeCID == 834_952_180 && e.resumeSeconds == 95)
        #expect(e.isInteractive)
    }

    @Test func plainPartLoggedOut() throws {
        let e = try envelope(#"""
        {"code":0,"data":{"last_play_time":0,"last_play_cid":0,"need_login_subtitle":true,
          "subtitle":{"subtitles":[]},"view_points":[{"type":2,"from":"10","to":20,"content":"a","img_url":"//i0.hdslb.com/x.jpg"}]}}
        """#, as: PlayerV2DTO.self).extras
        #expect(e.resumeCID == nil && e.resumeSeconds == nil)
        #expect(e.subtitles.isEmpty && e.subtitlesNeedLogin && e.hasSubtitles)
        #expect(!e.isInteractive)
        #expect(e.chapters.first?.start == 10 && e.chapters.first?.thumbnail?.absoluteString == "https://i0.hdslb.com/x.jpg")
    }

    @Test func watchingNow() throws {
        #expect(try fixture("player-online", as: OnlineTotalDTO.self).text == "6")
        #expect(try envelope(#"{"code":0,"data":{"total":"1000+","show_switch":{"total":false}}}"#, as: OnlineTotalDTO.self).text == nil)
        #expect(try envelope(#"{"code":0,"data":{"total":"-","count":"<10"}}"#, as: OnlineTotalDTO.self).text == nil)
    }

    @Test func aiSummary() throws {
        let s = try #require(try fixture("player-conclusion", as: ConclusionDTO.self).summary)
        #expect(s.summary == "示例总结：视频介绍了一座大西洋孤岛上的火山与居民生活。")
        #expect(s.outline.map(\.title) == ["抵达孤岛", "登上火山口"])
        #expect(s.outline[0].points == [AISummary.Point(text: "乘船出发", start: 0), AISummary.Point(text: "登岛与住处", start: 95)])
        #expect(s.outline[1].start == 760)
        #expect(s.outline[1].points.map(\.start) == [768], "an empty point is dropped")
    }

    @Test func noAISummary() throws {
        #expect(try envelope(#"{"code":0,"data":{"code":1,"model_result":{"result_type":0,"summary":"","outline":null}}}"#,
                             as: ConclusionDTO.self).summary == nil)
        #expect(try envelope(#"{"code":0,"data":{"code":-1}}"#, as: ConclusionDTO.self).summary == nil)
    }
}
