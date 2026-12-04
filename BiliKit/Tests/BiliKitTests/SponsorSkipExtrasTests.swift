import Foundation
import Testing
@testable import BiliKit

/// `sponsor-skip-segments.json`: a BilibiliSponsorBlock answer for one hash prefix (seven videos),
/// with the video ids, cids and segment UUIDs replaced by fake ones. Video 6 has two pairs of
/// overlapping segments, video 1 only a whole-video label, video 2 an intro from 0.
private func answer() throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "sponsor-skip-segments", withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func segment(_ id: String, _ start: Double, _ end: Double, _ category: SponsorSkipCategory = .sponsor) -> SponsorSkipSegment {
    SponsorSkipSegment(id: id, category: category, start: start, end: end)
}

@Suite struct SponsorSkipDecodingTests {
    @Test func segmentsOfOnePart() throws {
        let segments = SponsorSkipAPI.segments(in: try answer(), bvid: "BV1FAKE00006X", cid: 1006)
        #expect(segments.map(\.id) == ["fake-uuid-06", "fake-uuid-07", "fake-uuid-08", "fake-uuid-09", "fake-uuid-10"])
        #expect(segments.map(\.category) == [.selfpromo, .selfpromo, .sponsor, .selfpromo, .sponsor])
        #expect(segments[2].start == 1270.38)
        #expect(segments[2].end == 1288.465)
        #expect(segments[0].videoDuration == 1658)
        #expect(segments[3].videoDuration == 1657.3864)
    }

    @Test func introFromTheStart() throws {
        let segments = SponsorSkipAPI.segments(in: try answer(), bvid: "BV1FAKE00002X", cid: 1002)
        #expect(segments == [SponsorSkipSegment(id: "fake-uuid-02", category: .intro, start: 0, end: 20.934, videoDuration: 231)])
    }

    @Test func onlyThePlayingPartOfThePlayingVideo() throws {
        let data = try answer()
        // A whole-video label (actionType "full") is not a stretch to skip.
        #expect(SponsorSkipAPI.segments(in: data, bvid: "BV1FAKE00001X", cid: 1001).isEmpty)
        #expect(SponsorSkipAPI.segments(in: data, bvid: "BV1FAKE00006X", cid: 1005).isEmpty)
        #expect(SponsorSkipAPI.segments(in: data, bvid: "BV1FAKE00099X", cid: 1006).isEmpty)

        let parts = #"""
        [{"videoID":"BV1FAKE00009X","segments":[
          {"cid":"2001","category":"sponsor","actionType":"skip","segment":[20,35],"UUID":"p1"},
          {"cid":"2002","category":"sponsor","actionType":"skip","segment":[5,15],"UUID":"p2"}]}]
        """#
        #expect(SponsorSkipAPI.segments(in: Data(parts.utf8), bvid: "BV1FAKE00009X", cid: 2001).map(\.id) == ["p1"])
        #expect(SponsorSkipAPI.segments(in: Data(parts.utf8), bvid: "BV1FAKE00009X", cid: 2002).map(\.id) == ["p2"])
    }

    /// One odd item never costs the others: numbers sent as strings, a missing action type or UUID,
    /// and segments that are unusable or not for skipping.
    @Test func oddItems() {
        let json = #"""
        [null,
         {"videoID":"BV1FAKE00008X"},
         {"videoID":"BV1FAKE00008X","segments":[
           null,
           {"cid":3001,"category":"sponsor","segment":["12.5","30"],"UUID":"loose"},
           {"cid":"3001","category":"intro","actionType":"skip","segment":[0,8],"videoDuration":0},
           {"cid":"3001","category":"sponsor","actionType":"skip","segment":[40],"UUID":"one-time"},
           {"cid":"3001","category":"sponsor","actionType":"skip","segment":[50,45],"UUID":"backwards"},
           {"cid":"3001","category":"filler","actionType":"skip","segment":[60,70],"UUID":"filler"},
           {"cid":"3001","category":"sponsor","actionType":"mute","segment":[60,70],"UUID":"mute"},
           {"category":"sponsor","actionType":"skip","segment":[60,70],"UUID":"no-part"},
           {"cid":"3001","category":"sponsor","actionType":"skip","segment":"60-70","UUID":"not-a-pair"},
           {"cid":"3001","category":"sponsor","actionType":"skip","segment":[12.5,30],"UUID":"loose"}]}]
        """#
        let segments = SponsorSkipAPI.segments(in: Data(json.utf8), bvid: "BV1FAKE00008X", cid: 3001)
        #expect(segments.map(\.id) == ["intro@0.0", "loose"])
        #expect(segments[0].videoDuration == nil)
        #expect(segments[1].start == 12.5)
        #expect(segments[1].end == 30)
    }

    /// The service answers 200 `[]` when it knows nothing; anything else unreadable is no segments too.
    @Test func unreadableAnswers() {
        for body in ["[]", "", "<html>502 Bad Gateway</html>", #"{"message":"Not Found"}"#] {
            #expect(SponsorSkipAPI.segments(in: Data(body.utf8), bvid: "BV1FAKE00006X", cid: 1006).isEmpty)
        }
    }

    /// `BV1GJ411x7h7` is the public video whose bucket (`d5c2`) answered the fixture's request.
    @Test func theLookupNamesOnlyAHashPrefix() {
        let url = SponsorSkipAPI.url(bvid: "BV1GJ411x7h7").absoluteString
        #expect(url == "https://bsbsb.top/api/skipSegments/d5c2?categories=%5B%22sponsor%22,%22selfpromo%22,%22intro%22,%22outro%22,%22interaction%22%5D")
        #expect(!url.contains("BV1GJ411x7h7"))
    }

    @Test func staleMarks() {
        let marked = SponsorSkipSegment(id: "x", category: .sponsor, start: 10, end: 20, videoDuration: 100)
        #expect(marked.fits(duration: 101.9))
        #expect(!marked.fits(duration: 102.5))
        #expect(segment("y", 10, 20).fits(duration: 5000))
    }
}

/// The player as the tracker sees it: a look at the playhead every half second of the clock, and a
/// look when a seek lands.
private struct Playhead {
    var tracker: SponsorSkipTracker
    var time: Double
    var clock = 1000.0
    var rate: Double
    let automatic: Bool
    /// The skips made by themselves, and the clock when each happened.
    var skips: [SponsorSkipTracker.Skip] = []
    var skipClocks: [Double] = []

    init(_ segments: [SponsorSkipSegment], at time: Double = 0, rate: Double = 1, automatic: Bool = true) {
        tracker = SponsorSkipTracker(segments: segments)
        self.time = time
        self.rate = rate
        self.automatic = automatic
        look()
    }

    mutating func look() {
        tracker.observe(time: time, clock: clock, rate: rate)
        guard automatic, let skip = tracker.skip(at: time, clock: clock) else { return }
        skips.append(skip)
        skipClocks.append(clock)
        seek(to: skip.to)
    }

    /// Plays at `rate` (above 0) until the playhead reaches `end`.
    mutating func play(until end: Double) {
        while time < end {
            clock += 0.5
            time += 0.5 * rate
            look()
        }
    }

    /// The viewer, 撤销 or a skip moves the playhead; the time observer fires when it lands.
    mutating func seek(to target: Double) {
        clock += 0.2
        time = target
        look()
    }
}

@Suite struct SponsorSkipTrackerTests {
    static let sponsor = segment("s", 20, 35)

    @Test func skipsOnceWhatPlaybackRunsInto() {
        var p = Playhead([Self.sponsor])
        p.play(until: 60)
        #expect(p.skips.map(\.to) == [35])
        #expect(p.skips.first?.segment == Self.sponsor)
    }

    @Test func undoGoesBackToTheStartAndThenPlaysTheSegment() throws {
        var p = Playhead([Self.sponsor])
        p.play(until: 21)
        #expect(p.tracker.undoable(at: p.clock)?.segment == Self.sponsor)
        let undo = p.tracker.undo(at: p.clock)
        let back = try #require(undo)
        #expect(back == 20)
        p.seek(to: back)
        p.play(until: 60)
        #expect(p.skips.count == 1)
        #expect(p.tracker.undoable(at: p.clock) == nil)
    }

    @Test func undoIsOfferedForFiveSeconds() throws {
        var p = Playhead([Self.sponsor])
        p.play(until: 21)
        let skipped = try #require(p.skipClocks.first)
        #expect(p.tracker.undoable(at: skipped + 4.9) != nil)
        #expect(p.tracker.undoable(at: skipped + 5) == nil)
        #expect(p.tracker.undo(at: skipped + 5) == nil)
        p.play(until: 45)
        #expect(p.tracker.undoable(at: p.clock) == nil)
    }

    /// The skip's own seek keeps 撤销; the viewer's next seek withdraws it.
    @Test func seekingElsewhereWithdrawsUndo() {
        var p = Playhead([Self.sponsor])
        p.play(until: 21)
        #expect(p.tracker.undoable(at: p.clock) != nil)
        p.seek(to: 60)
        #expect(p.tracker.undoable(at: p.clock) == nil)
    }

    @Test func aSeekIntoASegmentDoesNotSkip() {
        var p = Playhead([Self.sponsor])
        p.play(until: 10)
        p.seek(to: 27)
        p.play(until: 40)
        p.seek(to: 20.3)
        p.play(until: 40)
        #expect(p.skips.isEmpty)
    }

    @Test func goingBackBeforeASegmentSkipsItAgain() {
        var p = Playhead([Self.sponsor])
        p.play(until: 40)
        p.seek(to: 25)
        p.play(until: 40)
        #expect(p.skips.count == 1)
        p.seek(to: 10)
        p.play(until: 40)
        #expect(p.skips.count == 2)
    }

    @Test func anUndoneSegmentPlaysUntilTheViewerGoesBackBeforeIt() throws {
        var p = Playhead([Self.sponsor])
        p.play(until: 21)
        let undo = p.tracker.undo(at: p.clock)
        p.seek(to: try #require(undo))
        p.play(until: 40)
        p.seek(to: 26)
        p.play(until: 40)
        #expect(p.skips.count == 1)
        p.seek(to: 19.5)
        p.play(until: 40)
        #expect(p.skips.count == 2)
    }

    /// From the first wanted segment reached to the end of every wanted segment overlapping it.
    @Test func overlappingSegmentsAreOneSkip() throws {
        let all = SponsorSkipAPI.segments(in: try answer(), bvid: "BV1FAKE00006X", cid: 1006)
        var p = Playhead(all, at: 1200)
        p.play(until: 1700)
        #expect(p.skips.map { [$0.segment.start, $0.to] } == [[1265.428, 1288.465], [1591.887, 1657.386]])

        var sponsorOnly = Playhead(all.filter { $0.category == .sponsor }, at: 1200)
        sponsorOnly.play(until: 1700)
        #expect(sponsorOnly.skips.map { [$0.segment.start, $0.to] } == [[1270.38, 1288.465], [1592.241, 1657.386]])
    }

    @Test func nestedAndAdjacentSegments() throws {
        let segments = [segment("a", 10, 50), segment("b", 20, 30), segment("c", 50.6, 60), segment("d", 70, 80)]
        var p = Playhead(segments)
        p.play(until: 100)
        #expect(p.skips.map(\.to) == [60, 80])

        // 撤销 takes back the whole jump: everything it covered plays.
        var q = Playhead(segments)
        q.play(until: 11)
        let undo = q.tracker.undo(at: q.clock)
        q.seek(to: try #require(undo))
        q.play(until: 100)
        #expect(q.skips.map(\.to) == [60, 80])
    }

    /// Each part gets a tracker of its own when it starts; what happened in the last part is gone.
    @Test func partSwitch() throws {
        let p1 = segment("p1", 20, 35), p2 = segment("p2", 5, 15)
        var part1 = Playhead([p1])
        part1.play(until: 21)
        _ = part1.tracker.undo(at: part1.clock)
        var part2 = Playhead([p2])
        part2.play(until: 30)
        #expect(part2.skips.map(\.segment) == [p2])
        // Part 2 resumed from history inside its segment instead.
        var resumed = Playhead([p2], at: 8)
        resumed.play(until: 30)
        #expect(resumed.skips.isEmpty)
    }

    @Test func playbackFromTheVeryStartSkipsAnIntroThere() {
        var p = Playhead([segment("i", 0, 20.934, .intro)], rate: 0)
        #expect(p.skips.isEmpty)
        p.rate = 1
        p.play(until: 30)
        #expect(p.skips.map(\.to) == [20.934])
    }

    /// Opening at a saved position inside a segment counts as a seek into it.
    @Test func resumingInsideASegmentDoesNotSkip() {
        var direct = Playhead([Self.sponsor], at: 27)
        direct.play(until: 60)
        var afterTheStart = Playhead([Self.sponsor], rate: 0)
        afterTheStart.seek(to: 27)
        afterTheStart.rate = 1
        afterTheStart.play(until: 60)
        #expect(direct.skips.isEmpty)
        #expect(afterTheStart.skips.isEmpty)
    }

    @Test func segmentsThatArriveLate() {
        var p = Playhead([])
        p.play(until: 3)
        p.tracker.load([Self.sponsor])
        p.play(until: 40)
        #expect(p.skips.map(\.to) == [35])

        var q = Playhead([])
        q.seek(to: 25)
        q.tracker.load([Self.sponsor])
        q.play(until: 40)
        #expect(q.skips.isEmpty)
    }

    @Test func stallsAndSpeedChangesAreNotSeeks() {
        var p = Playhead([Self.sponsor])
        p.play(until: 10)
        p.clock += 8
        p.look()
        p.rate = 2
        p.play(until: 40)
        #expect(p.skips.map(\.to) == [35])
    }

    @Test func nothingSkipsWhilePaused() {
        var p = Playhead([segment("i", 0, 20, .intro)], rate: 0)
        p.clock += 30
        p.look()
        #expect(p.skips.isEmpty)
    }

    /// The 跳过 button: offered inside a segment however the playhead got there; never skips by itself.
    @Test func theButtonOffersTheSegmentAtThePlayhead() {
        var p = Playhead([Self.sponsor, segment("t", 34, 40, .outro)], automatic: false)
        p.play(until: 10)
        p.seek(to: 27)
        #expect(p.tracker.skippable(at: 27)?.to == 40)
        #expect(p.tracker.skippable(at: 27)?.segment == Self.sponsor)
        #expect(p.tracker.skippable(at: 19.9) == nil)
        #expect(p.tracker.skippable(at: 38.5) == nil)
        p.play(until: 60)
        #expect(p.skips.isEmpty)
    }
}
