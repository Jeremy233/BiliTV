import XCTest

/// 空降助手 in the player with mocks (SPEC 6.20). P1 of `BV1mock0002` has a sponsor segment from
/// 12 s to 26 s (`MockCatalog.sponsorSkipSegments`). `-sponsorSkip auto|button|off` sets the feature
/// for the run without storing it. Mock playback streams Apple's public HLS sample, so these tests
/// need the network.
///
/// 撤销 and 跳过 are contextual actions: the system draws them, they are not in the element tree, and
/// they have focus while they show. The tests look at them in screenshots and check what Select does.
final class SponsorSkipPlayerTests: BiliTVTestCase {
    private var player: XCUIElement { element("player") }

    /// The transport bar's elapsed time ("00:24"). It is in the element tree only while the bar shows.
    private var barClock: XCUIElement {
        player.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^\d{2}:\d{2}$"#)).firstMatch
    }

    private func play(_ mode: String, extra: [String] = []) {
        launch(route: "play:BV1mock0002", extra: ["-sponsorSkip", mode] + extra)
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 30)
    }

    /// Shows the transport bar and reads its elapsed time, in seconds.
    private func elapsedSeconds(file: StaticString = #filePath, line: UInt = #line) -> Int {
        press(.up)
        settle(1)
        let parts = barClock.exists ? barClock.label.split(separator: ":").compactMap { Int($0) } : []
        XCTAssertEqual(parts.count, 2, "no elapsed time on the transport bar", file: file, line: line)
        return parts.count == 2 ? parts[0] * 60 + parts[1] : -1
    }

    /// Playback runs into the segment: it is skipped with the notice, and 撤销 goes back to its start,
    /// from where it plays without being skipped again.
    func testSkipsTheSponsorAndUndoGoesBack() {
        play("auto")
        waitFor("toast", timeout: 40)
        XCTAssertTrue(app.staticTexts["已跳过赞助片段"].exists, "the notice is missing")
        attachScreenshot("skipped")
        press(.select)
        settle(1.5)
        attachScreenshot("undone")
        let back = elapsedSeconds()
        XCTAssertTrue((12..<20).contains(back), "撤销 went to \(back) s, not to the start of the segment (12 s)")
        attachScreenshot("undone-bar")
        XCTAssertFalse(element("toast").waitForExistence(timeout: 13), "the segment was skipped again after 撤销")
        let later = elapsedSeconds()
        XCTAssertGreaterThanOrEqual(later, 26, "the segment did not play after 撤销")
    }

    /// 只显示“跳过”按钮: inside the segment the 跳过赞助片段 button shows; Select jumps past the segment.
    func testButtonSkipsOnSelect() {
        play("button")
        XCTAssertFalse(element("toast").waitForExistence(timeout: 13), "the button mode skipped by itself")
        attachScreenshot("skip-button")
        press(.select)
        settle(1.5)
        let after = elapsedSeconds()
        XCTAssertTrue((26..<36).contains(after), "跳过 went to \(after) s, not past the segment (26 s)")
        attachScreenshot("skipped-by-button")
    }

    /// Off (the default), playback runs through the segment.
    func testOffChangesNothing() {
        play("off")
        XCTAssertFalse(element("toast").waitForExistence(timeout: 15), "something was skipped while 空降助手 is off")
        let elapsed = elapsedSeconds()
        XCTAssertTrue((12..<26).contains(elapsed), "at \(elapsed) s: playback did not run through the segment")
        attachScreenshot("off-in-segment")
    }

    /// A lookup that fails (every mock load fails with `-state error`) changes nothing and says nothing.
    func testAFailedLookupIsSilent() {
        play("auto", extra: ["-state", "error"])
        XCTAssertFalse(element("toast").waitForExistence(timeout: 15), "a failed lookup showed something")
        let elapsed = elapsedSeconds()
        XCTAssertTrue((12..<26).contains(elapsed), "at \(elapsed) s: playback did not run through the segment")
        attachScreenshot("failed-lookup")
    }
}
