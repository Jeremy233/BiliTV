import Foundation
import Testing
@testable import BiliKit

/// `Fixtures/playurl_dash.json` is synthetic (no real account/IP data) but follows the shape
/// documented for `x/player/wbi/playurl` with `fnval=4048`: mixed camel/snake keys, `&` in
/// URLs, `SegmentBase{Initialization,indexRange}`, dolby + flac blocks.
@Suite struct PlayURLDecodingTests {
    func load() throws -> PlayURLData {
        let url = try #require(Bundle.module.url(forResource: "playurl_dash", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Envelope<PlayURLData>.self, from: data).unwrap()
    }

    @Test func topLevel() throws {
        let p = try load()
        #expect(p.quality == 127)
        #expect(p.acceptQuality == [126, 125, 120, 80, 64, 32, 16])
        #expect(p.supportFormats?.first?.codecs == ["dvh1.08.07"])
    }

    @Test func videoStreams() throws {
        let dash = try #require(try load().dash)
        #expect(dash.video.map(\.id) == [126, 125, 120, 120, 80])
        let dv = dash.video[0]
        #expect(dv.quality == .dolbyVision)
        #expect(dv.width == 3840 && dv.height == 2160)
        #expect(dv.frameRateValue == 29.970)
        #expect(dv.codecs == "dvh1.08.07")
        #expect(dv.bandwidth == 14_532_110)
        #expect(dv.baseURL.host == "xy0x0x0x0xy.mcdn.bilivideo.cn")
        #expect(dv.baseURL.port == 4483)
        #expect(dv.backupURLs.map(\.host) == ["upos-sz-mirrorcos.bilivideo.com", "upos-sz-mirror08c.bilivideo.com"])
        #expect(dv.segmentBase == .init(initialization: 0...1301, indexRange: 1302...2201))
        #expect(dv.deadline == Date(timeIntervalSince1970: 0))
        // `&` must be decoded into real query separators.
        #expect(dv.baseURL.query?.contains("&deadline=") == true)
    }

    @Test func snakeOnlyAndCamelOnlyStreams() throws {
        let dash = try #require(try load().dash)
        let snake = dash.video[2], camel = dash.video[3]
        #expect(snake.codecName == "HEVC" && camel.codecName == "AV1")
        #expect(snake.segmentBase?.indexRange == 1160...2019)
        #expect(camel.segmentBase?.initialization == 0...1159)
        #expect(snake.frameRate == "29.970" && camel.frameRate == "29.970")
        #expect(camel.backupURLs.count == 2 && snake.backupURLs.count == 2)
    }

    @Test func audioDolbyFlac() throws {
        let dash = try #require(try load().dash)
        #expect(dash.audio.map(\.id) == [30280, 30216])
        #expect(dash.audio[0].isVideo == false)
        let dolby = try #require(dash.dolby)
        #expect(dolby.type == 2)
        #expect(dolby.audio.first?.audioQuality == .dolbyAtmos)
        #expect(dolby.audio.first?.codecs == "ec-3")
        let flac = try #require(dash.flac)
        #expect(flac.display)
        #expect(flac.audio?.audioQuality == .hiResFlac)
        #expect(dash.allAudio.map(\.id) == [30280, 30216, 30250, 30251])
    }

    @Test func nullDolbyAndFlac() throws {
        let json = #"{"code":0,"message":"0","data":{"quality":80,"accept_quality":[80],"accept_description":["1080P"],"dash":{"duration":1,"video":[],"audio":null,"dolby":{"type":0,"audio":null},"flac":null}}}"#
        let p = try JSONDecoder().decode(Envelope<PlayURLData>.self, from: Data(json.utf8)).unwrap()
        #expect(p.dash?.audio.isEmpty == true)
        #expect(p.dash?.dolby?.audio.isEmpty == true)
        #expect(p.dash?.flac == nil)
    }

    @Test func pgcResultEnvelope() throws {
        let json = #"{"code":0,"message":"success","result":{"quality":120,"accept_quality":[120],"accept_description":["4K"],"is_drm":false}}"#
        let p = try JSONDecoder().decode(Envelope<PlayURLData>.self, from: Data(json.utf8)).unwrap()
        #expect(p.quality == 120)
    }

    @Test func apiErrorSurfaces() throws {
        let json = #"{"code":-404,"message":"啥都木有","ttl":1,"data":null}"#
        #expect(throws: BiliError.self) {
            try JSONDecoder().decode(Envelope<PlayURLData>.self, from: Data(json.utf8)).unwrap()
        }
    }

    @Test func fnval4048() {
        #expect(FnVal.allDash.rawValue == 4048)
    }
}

@Suite struct CookieTests {
    @Test func jarPersistsAndMatches() async throws {
        let store = MemoryCookiePersistence()
        let jar = CookieJar(persistence: store)
        try await jar.merge([StoredCookie(name: "SESSDATA", value: "abc%2C123", secure: true)])
        #expect(await jar.isLoggedIn)
        #expect(try store.load().count == 1)
        #expect(await jar.header(for: URL(string: "https://api.bilibili.com/x")!) == "SESSDATA=abc%2C123")
        #expect(await jar.header(for: URL(string: "https://example.com/")!) == nil)
        let reloaded = CookieJar(persistence: store)
        #expect(await reloaded.value(named: "SESSDATA") == "abc%2C123")
        try await jar.clear()
        #expect(try store.load().isEmpty)
    }

    @Test func navLoggedOutDecodes() throws {
        let json = #"{"code":-101,"message":"账号未登录","ttl":1,"data":{"isLogin":false,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}"#
        let env = try JSONDecoder().decode(Envelope<NavInfo>.self, from: Data(json.utf8))
        #expect(env.code == -101)
        #expect(env.payload?.isLogin == false)
        #expect(env.payload?.isVIP == false)
    }
}

@Suite struct CookieMaskingTests {
    @Test func descriptionNeverLeaksValue() {
        let c = StoredCookie(name: "SESSDATA", value: "ab12" + String(repeating: "x", count: 218))
        #expect("\(c)" == "SESSDATA=ab12…(len 222)")
        #expect(String(reflecting: c) == "SESSDATA=ab12…(len 222)")
    }
}
