import XCTest
@testable import BiliPlayback

final class BiliBenchTests: XCTestCase {
    /// Seek targets: seeded, between 10% and 90%, one per slot, and different for another seed.
    func testSeekPositions() {
        let a = BiliBench.positions(count: 3, duration: 1000, seed: 1)
        XCTAssertEqual(a, BiliBench.positions(count: 3, duration: 1000, seed: 1))
        XCTAssertNotEqual(a, BiliBench.positions(count: 3, duration: 1000, seed: 2))
        XCTAssertEqual(a.count, 3)
        for (i, p) in a.enumerated() {
            XCTAssertGreaterThanOrEqual(p, 100 + Double(i) * 800 / 3 - 1)
            XCTAssertLessThanOrEqual(p, 100 + Double(i + 1) * 800 / 3 + 1)
        }
    }
}
