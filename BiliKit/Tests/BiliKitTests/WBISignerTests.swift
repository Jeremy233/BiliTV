import Testing
@testable import BiliKit

/// Test vectors from bilibili-API-collect `docs/misc/sign/wbi.md`.
@Suite struct WBISignerTests {
    let img = "7cd084941338484aae1ad9425b84077c"
    let sub = "4932caff0ff746eab6f01bf08b70ac45"

    @Test func mixinKey() {
        #expect(WBISigner.mixinKey(imgKey: img, subKey: sub) == "ea1db124af3c7062474693fa704f4ff8")
    }

    @Test func keyFromURL() {
        #expect(WBISigner.key(fromURL: "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png") == img)
    }

    @Test func signature() {
        let signed = WBISigner.sign(["foo": "114", "bar": "514", "zab": "1919810"],
                                    imgKey: img, subKey: sub, wts: 1702204169)
        #expect(signed["wts"] == "1702204169")
        #expect(signed["w_rid"] == "8f6f2b5b3d485fe1886cec6a0be8c5d4")
        #expect(signed["foo"] == "114")
    }

    @Test func canonicalEncoding() {
        let q = WBISigner.canonicalQuery(["foo": "one one four", "bar": "五一四", "baz": "1919810"])
        #expect(q == "bar=%E4%BA%94%E4%B8%80%E5%9B%9B&baz=1919810&foo=one%20one%20four")
    }

    @Test func stripsReservedCharacters() {
        #expect(WBISigner.canonicalQuery(["k": "a!b'c(d)e*f"]) == "k=abcdef")
    }

    @Test func urlUsesSameEncodingAsSignature() {
        let url = BiliClient.makeURL("https://api.bilibili.com/x", ["b": "a b", "a": "1"])
        #expect(url.absoluteString == "https://api.bilibili.com/x?a=1&b=a%20b")
    }
}
