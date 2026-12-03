import XCTest

/// The home screen with the remote: the stage deck, the focus path down through the shelves into the
/// grid and back, playback, the long-press menus, ⏯, and every state.
///
/// Mock data (`Services/Home/HomeMocks.swift`): the stage holds `video.BV1mock0000`…`0004` and
/// `episode.9701`; the shelves hold ids containing `follow`, `later` and `live.70xx`; grid ids contain `rec`.
final class HomeTests: BiliTVTestCase {
    /// Focus starts on the front cover; Right and Left walk the deck; Right stops at the last cover.
    func testStageDeck() {
        launch()
        waitFor("home.stage")
        enterContent()
        assertFocused("video.BV1mock0000")
        attachScreenshot("stage-first")
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        settle(1)
        assertInFront("video.BV1mock0002")
        attachScreenshot("stage-third")
        press(.left)
        assertFocused("video.BV1mock0001")
        press(.right, times: 4)
        assertFocused("episode.9701")
        attachScreenshot("stage-last")
        press(.right)
        assertFocused("episode.9701")
        press(.left, times: 5)
        assertFocused("video.BV1mock0000")
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first cover went to \(focusedIdentifier), not the sidebar")
    }

    /// Down from the stage through every shelf into the grid, and Up all the way back to the cover
    /// that was in front.
    func testFocusPathDownAndUp() {
        launch()
        waitFor("home.stage")
        enterContent()
        press(.right)
        assertFocused("video.BV1mock0001")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from the stage went to \(focusedIdentifier)")
        attachScreenshot("shelf-following")
        press(.up)
        assertFocused("video.BV1mock0001")
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.contains("later"), "focus is on \(focusedIdentifier), not in 稍后再看")
        attachScreenshot("shelf-watch-later")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "focus is on \(focusedIdentifier), not on a live avatar")
        attachScreenshot("live-avatar")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        attachScreenshot("grid")
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        attachScreenshot("grid-scrolled")
        press(.up, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "Up from the grid went to \(focusedIdentifier)")
        press(.up)
        XCTAssertTrue(focusedIdentifier.contains("later"), "Up from the live row went to \(focusedIdentifier)")
        press(.up)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Up from 稍后再看 went to \(focusedIdentifier)")
        press(.up)
        assertFocused("video.BV1mock0001")
        attachScreenshot("back-on-stage")
    }

    /// Up from the first card of a shelf lands on the front cover, not on the cover passed before it,
    /// which sits invisibly straight above.
    func testUpFromShelfStartLandsOnFrontCover() {
        launch()
        waitFor("home.stage")
        enterContent()
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        press(.down)
        press(.left, times: 2)
        assertFocused("video.BV1mock0005follow5")
        press(.up)
        assertFocused("video.BV1mock0002")
    }

    /// Select resumes the front cover in the player; Menu comes back to the same cover.
    func testStagePlaysAndReturns() {
        launch()
        waitFor("home.stage")
        enterContent()
        press(.right)
        press(.select)
        waitFor("player")
        attachScreenshot("player")
        closePlayer()
        assertFocused("video.BV1mock0001")
        attachScreenshot("returned")
    }

    /// The long-press menu of a stage cover has 从头播放, which plays.
    func testStageMenuRestarts() {
        launch()
        waitFor("home.stage")
        enterContent()
        longPressSelect()
        waitFor("menu.restart", timeout: 5)
        XCTAssertTrue(element("menu.detail").exists)
        attachScreenshot("stage-menu")
        press(.down, times: 4)
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("video.BV1mock0000")
    }

    /// 不感兴趣 in the grid folds the card away; the next one takes its place and focus.
    func testNotInterestedCollapsesAndFills() {
        launch()
        waitFor("home.stage")
        enterContent()
        press(.down, times: 4)
        let dismissed = focusedIdentifier
        XCTAssertTrue(dismissed.contains("rec"), "focus is on \(dismissed), not in the grid")
        longPressSelect()
        waitFor("menu.dislike", timeout: 5)
        attachScreenshot("grid-menu")
        press(.down, times: 4)
        press(.select)
        waitFor("toast", timeout: 3)
        settle(1)
        XCTAssertFalse(element(dismissed).exists, "\(dismissed) is still on screen")
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus went to \(focusedIdentifier)")
        attachScreenshot("grid-dismissed")
    }

    /// A live avatar plays its room; Menu comes back to the avatar.
    func testLiveAvatarPlaysRoom() {
        launch()
        waitFor("shelf.live")
        enterContent()
        press(.down, times: 3)
        let avatar = focusedIdentifier
        XCTAssertTrue(avatar.hasPrefix("live."), "focus is on \(avatar)")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(avatar)
    }

    /// The trailing card of 关注更新 opens 动态; Menu comes back to it.
    func testShelfTrailingCardOpensList() {
        launch()
        waitFor("shelf.following")
        enterContent()
        press(.down)
        press(.right, times: 12)
        assertFocused("home.followingAll")
        attachScreenshot("following-all")
        press(.select)
        waitFor("screen.following")
        press(.menu)
        waitForDisappearance(of: "screen.following")
        settle()
        assertFocused("home.followingAll")
    }

    /// ⏯ at the top brings a new batch; down in the grid it goes back to the front cover.
    func testPlayPause() {
        launch()
        waitFor("home.stage")
        enterContent()
        press(.playPause)
        waitFor("toast", timeout: 3)
        attachScreenshot("shuffled")
        assertFocused("video.BV1mock0000")
        press(.down, times: 5)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        press(.playPause)
        settle(1)
        assertFocused("video.BV1mock0000")
        attachScreenshot("back-to-top")
    }

    /// The cover is the one drawn in front of the deck (its left edge at about x 900), not one of the
    /// covers already passed, which sit invisibly to its left.
    private func assertInFront(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let minX = element(identifier).frame.minX
        XCTAssertTrue((850...950).contains(minX), "\(identifier) is at x \(minX), not in front", file: file, line: line)
    }

    // MARK: - States

    func testLoggedOut() {
        launch(extra: ["-loggedOut"])
        waitFor("home.login")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "default focus is on \(focusedIdentifier), not on the front cover")
        XCTAssertFalse(element("shelf.following").exists)
        XCTAssertFalse(element("shelf.watchLater").exists)
        attachScreenshot("logged-out")
        press(.left)
        assertFocused("home.login")
        attachScreenshot("logged-out-login")
    }

    /// Nothing to resume: the stage shows recommendations, and 不感兴趣 there brings the next cover
    /// to the front.
    func testNothingToResume() {
        launch(extra: ["-homeNoResume"])
        waitFor("home.stage")
        enterContent()
        let first = focusedIdentifier
        XCTAssertTrue(first.contains("rec"), "the stage shows \(first), not a recommendation")
        XCTAssertFalse(element("home.login").exists)
        attachScreenshot("no-resume")
        longPressSelect()
        waitFor("menu.dislike", timeout: 5)
        attachScreenshot("no-resume-menu")
        press(.down, times: 4)
        press(.select)
        settle(1.5)
        XCTAssertFalse(element(first).exists, "\(first) is still on the stage")
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus went to \(focusedIdentifier)")
        assertInFront(focusedIdentifier)
        attachScreenshot("no-resume-dismissed")
    }

    func testLoading() {
        launch(extra: ["-state", "loading"])
        waitFor("screen.home")
        waitFor("home.loading")
        settle(2)
        attachScreenshot("loading")
    }

    func testError() {
        launch(extra: ["-state", "error"])
        waitFor("home.error")
        enterContent()
        XCTAssertTrue(app.buttons["重试"].exists)
        attachScreenshot("error")
    }

    func testEmpty() {
        launch(extra: ["-state", "empty"])
        waitFor("home.empty")
        enterContent()
        attachScreenshot("empty")
    }
}
