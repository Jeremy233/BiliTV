import Foundation
import BiliKit

/// Fictional marks for the multi-part mock video `BV1mock0002`. Mock playback streams Apple's sample
/// (about 100 s), so the stretches sit inside its first minute and a half.
extension MockCatalog {
    /// By the cid of the part.
    static let sponsorSkipSegments: [Int: [SponsorSkipSegment]] = [
        // P1: the intro and the outro are not skipped unless those kinds are picked.
        800_100: [
            SponsorSkipSegment(id: "mock-p1-intro", category: .intro, start: 0, end: 5.5),
            SponsorSkipSegment(id: "mock-p1-sponsor", category: .sponsor, start: 12, end: 26),
            SponsorSkipSegment(id: "mock-p1-outro", category: .outro, start: 86, end: 95),
        ],
        // P2
        800_101: [
            SponsorSkipSegment(id: "mock-p2-sponsor", category: .sponsor, start: 30, end: 44),
        ],
    ]
}
