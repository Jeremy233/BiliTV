import XCTest

/// The season page (`-route season:<id>`), against the PGC mocks: 9000 is being watched (第 5 话),
/// 9004 has not been started, 9001 is region-locked, 9002 needs 大会员, 9003 is paid, 9006 is DRM
/// and 9008 is not out yet.
final class PGCSeasonTests: BiliTVTestCase {
    private func open(_ id: Int, extra: [String] = []) {
        launch(route: "season:\(id)", extra: extra)
        waitFor("screen.season")
        waitFor("season.play")
        enterContent()
    }

    /// The primary button says where the user left off, has focus, and the arrows reach the rest.
    func testContinueWatchingHasFocus() {
        open(9000)
        assertFocused("season.play")
        XCTAssertTrue(element("season.play").label.contains("继续看 第 5 话"), element("season.play").label)
        attachScreenshot("continue")
        press(.right)
        pgcAssertFocus(within: "season.follow")
        press(.left)
        assertFocused("season.play")
        press(.up)
        assertFocused("season.synopsis")
        press(.down)
        assertFocused("season.play")
        // 选集 opens at the episode the button plays.
        press(.down)
        assertFocused("episode.900005")
        attachScreenshot("episodes")
    }

    /// Holding Select on 继续看 offers 从头播放, which plays the episode from the beginning.
    func testLongPressPlaysFromStart() {
        open(9000)
        longPressSelect()
        waitFor("menu.fromStart", timeout: 5)
        attachScreenshot("from-start-menu")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("season.play")
    }

    func testUnwatchedSeasonPlaysTheFirstEpisode() {
        open(9004)
        assertFocused("season.play")
        XCTAssertTrue(element("season.play").label.contains("播放第 1 话"), element("season.play").label)
        attachScreenshot("first-episode")
    }

    /// Every way a season can refuse to play is a disabled button that says why; 追番 takes focus.
    func testUnavailableSeasonsSayWhy() {
        let cases = [(9001, "所在地区不可观看"), (9002, "需要大会员才能观看"), (9003, "需要购买才能观看"),
                     (9006, "受版权保护"), (9008, "尚未上线")]
        for (id, reason) in cases {
            open(id)
            let play = element("season.play")
            XCTAssertFalse(play.isEnabled, "season \(id): the play button is enabled")
            XCTAssertTrue(play.label.contains(reason), "season \(id) says \(play.label)")
            assertFocused("season.follow")
            attachScreenshot("unavailable-\(id)")
        }
    }

    /// Signed out, 大会员 content is refused from the season data alone; 追番 asks to sign in.
    func testSignedOutMembershipSeason() {
        open(9002, extra: ["-loggedOut"])
        XCTAssertTrue(element("season.play").label.contains("需要大会员才能观看"))
        assertFocused("season.follow")
        press(.select)
        waitFor("screen.login")
        attachScreenshot("login")
    }

    func testSynopsisSheetOpensAndCloses() {
        open(9000)
        press(.up)
        assertFocused("season.synopsis")
        attachScreenshot("synopsis-focused")
        press(.select)
        waitFor("season.synopsisSheet")
        attachScreenshot("synopsis-sheet")
        press(.menu)
        waitForDisappearance(of: "season.synopsisSheet")
        assertFocused("season.synopsis")
    }

    /// A later episode plays with the rest of the season queued; Menu comes back to it.
    func testEpisodePlaysAndFocusReturns() {
        open(9000)
        press(.down)
        press(.right, times: 3)
        assertFocused("episode.900008")
        attachScreenshot("later-episode")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("episode.900008")
        // Up from an episode far to the right still comes back to the primary button.
        press(.up)
        assertFocused("season.play")
    }

    /// A region-locked episode does not start the player; a toast says why.
    func testRefusedEpisodeSaysWhy() {
        open(9001)
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("episode."), "focus is on \(focusedIdentifier)")
        press(.select)
        waitFor("toast", timeout: 3)
        XCTAssertFalse(element("player").exists)
        attachScreenshot("refused-episode")
    }

    /// Followed: 追番 is a menu of 想看, 在看, 看过 and 取消追番. Moving to 看过 confirms with a toast.
    func testFollowMenuChangesStatus() {
        open(9000)
        press(.right)
        pgcAssertFocus(within: "season.follow")
        XCTAssertTrue(pgcText(of: "season.follow").contains("已追番"), pgcText(of: "season.follow"))
        press(.select)
        waitFor("menu.status3", timeout: 5)
        attachScreenshot("follow-menu")
        for _ in 0..<4 where !pgcHasFocus(within: "menu.status3") { press(.down) }
        pgcAssertFocus(within: "menu.status3")
        press(.select)
        waitFor("toast", timeout: 3)
        pgcAssertFocus(within: "season.follow")
    }

    /// Not followed: 追番 follows at once and becomes the 已追番 menu, which keeps focus.
    func testFollowButtonFollows() {
        open(9004)
        press(.right)
        assertFocused("season.follow")
        press(.select)
        waitFor("toast", timeout: 3)
        settle(0.5)
        XCTAssertTrue(pgcText(of: "season.follow").contains("已追番"), pgcText(of: "season.follow"))
        pgcAssertFocus(within: "season.follow")
        attachScreenshot("followed")
    }

    /// 其他季 switches the page to the sibling season in place; focus stays on the row.
    func testSiblingSeasonSwitchesInPlace() {
        open(9000)
        let title = element("season.title").label
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("sibling."), "focus is on \(focusedIdentifier)")
        while focusedIdentifier != "sibling.9010" && focusedIdentifier.hasPrefix("sibling.") { press(.left) }
        assertFocused("sibling.9010")
        press(.select)
        settle(1.5)
        XCTAssertNotEqual(element("season.title").label, title, "the page still shows \(title)")
        assertFocused("sibling.9010")
        attachScreenshot("sibling")
    }

    /// A related season opens on top of this one (a push from a pushed screen); Menu returns to it.
    func testRelatedSeasonOpensAndReturns() {
        open(9000)
        for _ in 0..<8 where !focusedIdentifier.hasPrefix("season.9") || focusedIdentifier == "season.play" {
            press(.down)
        }
        let poster = focusedIdentifier
        XCTAssertTrue(poster.hasPrefix("season.9"), "focus is on \(poster), not on a related season")
        attachScreenshot("related")
        press(.select)
        settle(1.5)
        XCTAssertTrue(pgcHasFocus(within: "season.play") || pgcHasFocus(within: "season.follow"), "focus is on \(focusedIdentifier)")
        attachScreenshot("related-season")
        press(.menu)
        settle(1)
        assertFocused(poster)
    }

    func testLoadingState() {
        launch(route: "season:9000", extra: ["-state", "loading"])
        waitFor("screen.season")
        settle(2)
        XCTAssertFalse(element("season.play").exists)
        attachScreenshot("loading")
    }

    func testErrorStateOffersRetry() {
        launch(route: "season:9000", extra: ["-state", "error"])
        waitFor("screen.season")
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("error")
    }

    /// A season with nothing to play yet says so.
    func testEmptyState() {
        open(9000, extra: ["-state", "empty"])
        XCTAssertFalse(element("season.play").isEnabled)
        XCTAssertTrue(element("season.play").label.contains("尚未上线"), element("season.play").label)
        attachScreenshot("empty")
    }
}
