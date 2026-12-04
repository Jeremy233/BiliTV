import CryptoKit
import Foundation

// 空降助手 (SPEC 6.20): stretches of a video that viewers marked (sponsor reads, self promotion,
// intros…), from BilibiliSponsorBlock (小电视空降助手), a community database run apart from Bilibili.
// API: https://github.com/hanydd/BilibiliSponsorBlock/wiki/API. What was verified and what the app
// sends: docs/api/sponsor-skip.md.
//
// Not an `extension BiliClient`: the lookup must not carry the Bilibili session's cookies or headers,
// so the app sends it on a session of its own. This file builds the lookup and reads the answer, and
// `SponsorSkipTracker` decides when to skip: plain logic, kept here so it is tested with the decoder.

// MARK: - Segments

/// The kinds of segment 空降助手 offers. The database has more (filler, preview, highlight…), which
/// are ignored.
public enum SponsorSkipCategory: String, Sendable, CaseIterable {
    case sponsor, selfpromo, intro, outro, interaction
}

/// A stretch of one part of a video that viewers marked.
public struct SponsorSkipSegment: Sendable, Hashable, Identifiable {
    public let id: String
    public let category: SponsorSkipCategory
    /// Seconds from the start of the part.
    public let start: Double
    public let end: Double
    /// How long the part was when the segment was marked; nil when the database does not know.
    public let videoDuration: Double?

    public init(id: String, category: SponsorSkipCategory, start: Double, end: Double, videoDuration: Double? = nil) {
        self.id = id
        self.category = category
        self.start = start
        self.end = end
        self.videoDuration = videoDuration
    }

    /// False for a mark made on another cut of the part: its duration is more than 2 s off, the
    /// tolerance the database documents.
    public func fits(duration: Double) -> Bool {
        guard let videoDuration else { return true }
        return abs(videoDuration - duration) <= 2
    }
}

// MARK: - The lookup

public enum SponsorSkipAPI {
    /// The lookup for a video's segments. It names only the first four hex digits of the SHA-256 of
    /// the BV id, so the service learns a bucket of videos, not the one playing. It asks for every
    /// category 空降助手 offers, so it is the same whatever the user picked.
    public static func url(bvid: String) -> URL {
        let prefix = SHA256.hash(data: Data(bvid.utf8)).prefix(2).map { String(format: "%02x", $0) }.joined()
        let categories = SponsorSkipCategory.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        var components = URLComponents(string: "https://bsbsb.top/api/skipSegments/\(prefix)")!
        components.queryItems = [URLQueryItem(name: "categories", value: "[\(categories)]")]
        return components.url!
    }

    /// The segments to skip in one part, in start order, from an answer that lists every video in
    /// the bucket. Whole-video labels and other actions are left out. An answer that cannot be read
    /// has none.
    public static func segments(in data: Data, bvid: String, cid: Int) -> [SponsorSkipSegment] {
        guard let videos = try? JSONDecoder().decode(LossyArray<SponsorSkipVideoDTO>.self, from: data) else { return [] }
        var seen = Set<String>()
        return videos.elements
            .filter { $0.videoID == bvid }
            .flatMap { $0.segments?.elements ?? [] }
            .compactMap { $0.segment(cid: cid) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.start < $1.start }
    }
}

/// One video of an answer.
private struct SponsorSkipVideoDTO: Decodable {
    let videoID: String?
    let segments: LossyArray<SponsorSkipSegmentDTO>?
}

private struct SponsorSkipSegmentDTO: Decodable {
    let segment: [FlexDouble]?
    let cid: FlexInt?
    let uuid: String?
    let category: String?
    let actionType: String?
    let videoDuration: FlexDouble?

    enum CodingKeys: String, CodingKey {
        case segment, cid, uuid = "UUID", category, actionType, videoDuration
    }

    /// Nil for another part, a kind 空降助手 does not offer, an action other than skipping, or
    /// times that make no sense.
    func segment(cid wanted: Int) -> SponsorSkipSegment? {
        guard cid?.value == wanted, (actionType ?? "skip") == "skip",
              let category = category.flatMap(SponsorSkipCategory.init(rawValue:)),
              let times = segment?.compactMap(\.value), times.count == 2,
              times[0] >= 0, times[1] > times[0], times[1].isFinite else { return nil }
        let duration = videoDuration?.value.flatMap { $0 > 0 ? $0 : nil }
        return SponsorSkipSegment(id: uuid ?? "\(category.rawValue)@\(times[0])", category: category,
                                  start: times[0], end: times[1], videoDuration: duration)
    }
}

// MARK: - When to skip

/// Decides when the player skips, from the playhead alone. Playback that runs into a segment skips
/// it; a seek into a segment does not; a skipped segment is skipped again only after the viewer goes
/// back before it; 撤销 returns to the start of the skip and lets that stretch play.
///
/// The player reports every look at the playhead (`observe`), then asks `skip(at:clock:)` when it
/// skips by itself, or `skippable(at:)` for a 跳过 button. Seeks, the viewer's and the player's own,
/// show up only as jumps of the playhead.
public struct SponsorSkipTracker: Sendable {
    /// One jump over a segment and every wanted segment that overlaps it or follows within a second.
    public struct Skip: Sendable, Equatable {
        /// The first segment skipped; it names the skip.
        public let segment: SponsorSkipSegment
        /// Where playback continues.
        public let to: Double
        /// Every segment the jump covers.
        let covered: Set<String>
    }

    /// How long 撤销 is offered after a skip.
    public static let undoSeconds = 5.0

    private var segments: [SponsorSkipSegment] = []
    private var last: (time: Double, clock: Double, rate: Double)?
    /// Where the current stretch of uninterrupted playback began.
    private var runStart = 0.0
    /// Segments 撤销 let play, by where the skip it took back began: they play until the viewer
    /// goes back before that.
    private var undone: [String: Double] = [:]
    /// The last skip and the clock when it happened, while 撤销 may take it back.
    private var lastSkip: (skip: Skip, clock: Double)?

    public init(segments: [SponsorSkipSegment] = []) {
        load(segments)
    }

    /// The segments to act on: the ones the user wants. They may arrive after playback started.
    public mutating func load(_ segments: [SponsorSkipSegment]) {
        self.segments = segments.sorted { $0.start < $1.start }
    }

    /// The playhead is at `time` (seconds) when the monotonic `clock` (seconds) reads this, playing
    /// at `rate` (0 while paused).
    public mutating func observe(time: Double, clock: Double, rate: Double) {
        if let last {
            let advance = time - last.time
            // Backwards, or further than playback could have gone since the last look: a seek.
            if advance < -0.5 || advance > last.rate * (clock - last.clock) + 1 {
                runStart = time
                // Anywhere but where the skip itself lands: the viewer went elsewhere.
                if let pending = lastSkip, abs(time - pending.skip.to) > 1.5 { lastSkip = nil }
            }
        } else {
            // The first look at an item: playing from its very start runs into a segment there.
            runStart = time <= 1 ? 0 : time
        }
        last = (time, clock, rate)
        // (A seek lands on its target, give or take the rounding of the time.)
        undone = undone.filter { time > $0.value - 0.1 }
        if let pending = lastSkip, clock - pending.clock >= Self.undoSeconds { lastSkip = nil }
    }

    /// The skip due at `time` when the player skips by itself: playback is running and ran into a
    /// segment from before its start. It is remembered for 撤销.
    public mutating func skip(at time: Double, clock: Double) -> Skip? {
        guard let last, last.rate > 0,
              let segment = segments.first(where: { segment in
                  segment.start <= time && time < segment.end - 1 && runStart <= segment.start && undone[segment.id] == nil
              })
        else { return nil }
        let skip = jump(from: segment)
        // A look inside the segment before the seek lands must not skip again.
        runStart = skip.to
        lastSkip = (skip, clock)
        return skip
    }

    /// The skip a 跳过 button offers at `time`: inside a segment with more than two seconds of it
    /// left, however the playhead got there.
    public func skippable(at time: Double) -> Skip? {
        segments.first { $0.start <= time && time < $0.end - 2 }.map(jump)
    }

    /// The skip 撤销 can take back at `clock`: the last one, for five seconds.
    public func undoable(at clock: Double) -> Skip? {
        guard let lastSkip, clock - lastSkip.clock < Self.undoSeconds else { return nil }
        return lastSkip.skip
    }

    /// 撤销: where playback goes back to, the start of the last skip. What it skipped then plays.
    public mutating func undo(at clock: Double) -> Double? {
        guard let skip = undoable(at: clock) else { return nil }
        for id in skip.covered { undone[id] = skip.segment.start }
        lastSkip = nil
        return skip.segment.start
    }

    /// From `segment` to the end of it and of every later segment that starts before that end, or
    /// within a second after it.
    private func jump(from segment: SponsorSkipSegment) -> Skip {
        var to = segment.end
        var covered: Set<String> = [segment.id]
        for next in segments where next.start >= segment.start && next.start <= to + 1 && undone[next.id] == nil {
            covered.insert(next.id)
            to = max(to, next.end)
        }
        return Skip(segment: segment, to: to, covered: covered)
    }
}
