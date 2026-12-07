import XCTest
@testable import BTRCore

/// Synthetic fMP4 fragments (moof + mdat) for the I-frame playlist / keyframe cut.
final class KeyframeTests: XCTestCase {
    typealias F = Fixture

    /// moof(mfhd, traf(tfhd, tfdt, trun)) + mdat holding `sizes` samples.
    /// `perSampleSizes`: sizes in trun (flag 0x200), else tfhd default_sample_size (only for equal sizes).
    static func fragment(sizes: [UInt32], dataOffset: Bool = true, perSampleSizes: Bool = true) -> [UInt8] {
        let mfhd = F.box("mfhd", F.be32(0) + F.be32(1))
        var tfFlags: UInt32 = 0x020000 // default-base-is-moof
        var tfhdBody = F.be32(1) // track_ID
        if !perSampleSizes { tfFlags |= 0x10; tfhdBody += F.be32(sizes[0]) }
        let tfhd = F.box("tfhd", F.be32(tfFlags) + tfhdBody)
        let tfdt = F.box("tfdt", F.be32(0) + F.be32(0))
        var trFlags: UInt32 = 0x100 | 0x400 // duration + flags per sample
        if dataOffset { trFlags |= 0x001 }
        if perSampleSizes { trFlags |= 0x200 }
        func trun(offset: UInt32) -> [UInt8] {
            var body = F.be32(trFlags) + F.be32(UInt32(sizes.count))
            if dataOffset { body += F.be32(offset) }
            for s in sizes {
                body += F.be32(1001)
                if perSampleSizes { body += F.be32(s) }
                body += F.be32(0)
            }
            return F.box("trun", body)
        }
        let trafLen = 8 + tfhd.count + tfdt.count + trun(offset: 0).count
        let moofLen = 8 + mfhd.count + trafLen
        let traf = F.box("traf", tfhd + tfdt + trun(offset: UInt32(moofLen + 8)))
        let moof = F.box("moof", mfhd + traf)
        precondition(moof.count == moofLen)
        let samples = sizes.enumerated().flatMap { i, s in [UInt8](repeating: UInt8(i + 1), count: Int(s)) }
        return moof + F.box("mdat", samples)
    }

    func moofEnd(_ frag: [UInt8]) -> Int { Int(UInt32(frag[0]) << 24 | UInt32(frag[1]) << 16 | UInt32(frag[2]) << 8 | UInt32(frag[3])) }

    func testCutsAfterFirstSampleUsingDataOffset() {
        let frag = Self.fragment(sizes: [5000, 300, 200, 250])
        let n = KeyframeTrimmer.keyframeLength(in: Data(frag))
        XCTAssertEqual(n, moofEnd(frag) + 8 + 5000)
        XCTAssertEqual(frag[n! - 1], 1, "last byte is the keyframe's")
        XCTAssertEqual(frag[n!], 2, "next byte is the second sample's")
    }

    func testCutWithoutDataOffsetOrPerSampleSizes() {
        let frag = Self.fragment(sizes: [700, 700, 700], dataOffset: false, perSampleSizes: false)
        XCTAssertEqual(KeyframeTrimmer.keyframeLength(in: Data(frag)), moofEnd(frag) + 8 + 700)
    }

    func testPrefixHoldingTheMoofIsEnough() {
        let frag = Self.fragment(sizes: [9000, 100])
        let prefix = Data(frag.prefix(moofEnd(frag) + 20))
        XCTAssertEqual(KeyframeTrimmer.keyframeLength(in: prefix), moofEnd(frag) + 8 + 9000, "may point past the data read so far")
        XCTAssertNil(KeyframeTrimmer.keyframeLength(in: Data(frag.prefix(moofEnd(frag) - 4))), "truncated moof")
    }

    func testGarbageIsNil() {
        XCTAssertNil(KeyframeTrimmer.keyframeLength(in: Fixture.pattern(0, 4096)))
        XCTAssertNil(KeyframeTrimmer.keyframeLength(in: Data()))
    }

    func testIFramePlaylistPointsAtKeyframes() {
        let v = HLSVideoRendition(id: "i16-avc", codecs: "avc1.64001E", bandwidth: 300_000, width: 640, height: 360,
                                  initRange: ByteRange(start: 0, end: 934),
                                  segments: [HLSSegment(range: ByteRange(start: 935, end: 2000), duration: 5.005),
                                             HLSSegment(range: ByteRange(start: 2001, end: 3000), duration: 4.004)],
                                  playlistURI: "/iframe/i16-avc.m3u8")
        let p = HLSGenerator.iFramePlaylist(v)
        XCTAssertTrue(p.contains("#EXT-X-I-FRAMES-ONLY\n"))
        XCTAssertTrue(p.contains("#EXT-X-MAP:URI=\"/media/i16-avc.m4s\",BYTERANGE=\"935@0\"\n"))
        XCTAssertTrue(p.contains("#EXTINF:5.00500,\n/keyframe/media/i16-avc.m4s/0\n#EXTINF:4.00400,\n/keyframe/media/i16-avc.m4s/1\n"))
        XCTAssertFalse(p.contains("#EXT-X-BYTERANGE"), "whole (trimmed) resources, not ranges")
        XCTAssertTrue(p.hasSuffix("#EXT-X-ENDLIST\n"))

        XCTAssertEqual(HLSGenerator.parseKeyframeURI("/keyframe/media/i16-avc.m4s/12")?.mediaURI, "/media/i16-avc.m4s")
        XCTAssertEqual(HLSGenerator.parseKeyframeURI("/keyframe/media/i16-avc.m4s/12")?.index, 12)
        XCTAssertNil(HLSGenerator.parseKeyframeURI("/media/i16-avc.m4s"))
        XCTAssertNil(HLSGenerator.parseKeyframeURI("/keyframe/media/x.m4s/abc"))
    }

    func testProxyServesTheTrimmedKeyframe() async throws {
        let frag1 = Self.fragment(sizes: [60_000, 400, 400]) // keyframe larger than the probe
        let frag0 = Self.fragment(sizes: [3000, 400])
        let initSeg = [UInt8](repeating: 0, count: 100)
        let file = Data(initSeg + frag0 + frag1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("btr-kf-\(UUID().uuidString).m4s")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let s0 = ByteRange(start: 100, length: frag0.count), s1 = ByteRange(start: s0.end + 1, length: frag1.count)

        let proxy = LocalProxy(bufferAheadSeconds: 0)
        try await proxy.start()
        defer { proxy.stop() }
        await proxy.addResource(path: "/media/i.m4s", ProxyResource(source: FileByteSource(url: url), totalLength: file.count,
            initRange: ByteRange(start: 0, end: 99), segments: [HLSSegment(range: s0, duration: 5), HLSSegment(range: s1, duration: 5)],
            patchInitSegment: false, prefetch: false))

        let session = URLSession(configuration: .ephemeral)
        let (d0, r0) = try await session.data(from: proxy.url(for: "/keyframe/media/i.m4s/0")!)
        XCTAssertEqual((r0 as! HTTPURLResponse).statusCode, 200)
        XCTAssertEqual(d0, Data(frag0.prefix(moofEnd(frag0) + 8 + 3000)))
        let (d1, _) = try await session.data(from: proxy.url(for: "/keyframe/media/i.m4s/1")!)
        XCTAssertEqual(d1, Data(frag1.prefix(moofEnd(frag1) + 8 + 60_000)))

        var req = URLRequest(url: proxy.url(for: "/keyframe/media/i.m4s/0")!)
        req.setValue("bytes=10-19", forHTTPHeaderField: "Range")
        let (d2, r2) = try await session.data(for: req)
        XCTAssertEqual((r2 as! HTTPURLResponse).statusCode, 206)
        XCTAssertEqual(d2, d0.subdata(in: 10..<20))

        let (_, r3) = try await session.data(from: proxy.url(for: "/keyframe/media/i.m4s/9")!)
        XCTAssertEqual((r3 as! HTTPURLResponse).statusCode, 404)

        // The next video at the same quality has the same path: it gets its own frames, not this one's.
        let next0 = Self.fragment(sizes: [2000, 300])
        let nextFile = Data(initSeg + next0)
        let nextURL = FileManager.default.temporaryDirectory.appendingPathComponent("btr-kf-\(UUID().uuidString).m4s")
        try nextFile.write(to: nextURL)
        defer { try? FileManager.default.removeItem(at: nextURL) }
        await proxy.removeAll()
        await proxy.addResource(path: "/media/i.m4s", ProxyResource(source: FileByteSource(url: nextURL), totalLength: nextFile.count,
            initRange: ByteRange(start: 0, end: 99), segments: [HLSSegment(range: ByteRange(start: 100, length: next0.count), duration: 5)],
            patchInitSegment: false, prefetch: false))
        let (d4, _) = try await session.data(from: proxy.url(for: "/keyframe/media/i.m4s/0")!)
        XCTAssertEqual(d4, Data(next0.prefix(moofEnd(next0) + 8 + 2000)))
    }
}
