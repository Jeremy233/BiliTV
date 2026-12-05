import XCTest

/// 稍后再看 with the mock list (`MockCatalog.libraryWatchLater`), four to a row:
/// BV1mock0012, 0021, 0007, 0019 (watched) / 0014, 0016, 0011, 0023 (watched) / 0018, 0009, 0020, 0022 (watched) / 0017, 0010.
/// The ControlBar: the count on the left; 筛选, 清除已看完 and 播放全部 on the right.
final class WatchLaterTests: BiliTVTestCase {
    func testDefaultFocusIsPlayAll() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        assertFocused("watchLater.playAll")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '14 个视频'")).firstMatch.exists, "no count")
        attachScreenshot("watch-later")
    }

    func testFocusMovesInEveryDirection() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.left)
        assertFocused("watchLater.clearWatched")
        press(.left)
        XCTAssertTrue(libraryFocusIsWithin("watchLater.filter"), "Left from 清除已看完 went to \(focusedIdentifier)")
        press(.right, times: 2)
        assertFocused("watchLater.playAll")
        // Straight down from 播放全部, the last column.
        press(.down)
        assertFocused("video.BV1mock0019")
        press(.left, times: 3)
        assertFocused("video.BV1mock0012")
        press(.right)
        assertFocused("video.BV1mock0021")
        press(.down)
        assertFocused("video.BV1mock0016")
        press(.left)
        assertFocused("video.BV1mock0014")
        press(.up)
        assertFocused("video.BV1mock0012")
        // Up from any card reaches the ControlBar at its primary button.
        press(.up)
        assertFocused("watchLater.playAll")
        press(.down)
        assertFocused("video.BV1mock0019")
        press(.left, times: 4)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first column did not open the sidebar")
    }

    /// SPEC 4: Back from far down the page first goes back to the top, then opens the sidebar.
    func testBackGoesToTheTopFirst() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.down, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        XCTAssertFalse(element("watchLater.playAll").isHittable, "the page did not scroll down")
        press(.menu)
        settle(1)
        assertFocused("watchLater.playAll")
        attachScreenshot("back-at-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back at the top did not open the sidebar")
    }

    func testPlayAllOpensThePlayerAndComesBack() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        assertFocused("watchLater.playAll")
        press(.select)
        waitFor("player")
        closePlayer()
        libraryWaitForFocus(on: "watchLater.playAll")
    }

    func testSelectPlaysAVideoAndComesBack() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.down)
        press(.left, times: 2)
        assertFocused("video.BV1mock0021")
        press(.select)
        waitFor("player")
        closePlayer()
        libraryWaitForFocus(on: "video.BV1mock0021")
    }

    func testUnwatchedFilterHidesWatchedVideos() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.left, times: 2)
        XCTAssertTrue(libraryFocusIsWithin("watchLater.filter"))
        press(.select)
        settle(1)
        attachScreenshot("filter-menu")
        XCTAssertTrue(libraryMenuItem("未看完").waitForExistence(timeout: 3), "the filter menu did not open")
        press(.down)
        press(.select)
        settle(1.5)
        XCTAssertFalse(element("video.BV1mock0019").exists, "a watched video is still listed under 未看完")
        XCTAssertTrue(element("video.BV1mock0021").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '11 个视频'")).firstMatch.exists)
        attachScreenshot("unwatched")
    }

    /// 移除: the card fades out and the next one moves into its place with focus.
    func testRemoveFillsTheGapAndFocusesTheNextCard() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.down)
        press(.left, times: 2)
        assertFocused("video.BV1mock0021")
        longPressSelect()
        waitFor("menu.removeWatchLater", timeout: 5)
        attachScreenshot("menu")
        press(.down, times: 4)
        XCTAssertEqual(libraryFocusedMenuItem, "menu.removeWatchLater")
        press(.select)
        waitFor("toast", timeout: 5)
        attachScreenshot("confirmed")
        libraryWaitForFocus(on: "video.BV1mock0007")
        XCTAssertFalse(element("video.BV1mock0021").exists, "the removed card is still there")
        attachScreenshot("removed")
    }

    /// The last card of a row: the first card of the next row moves up into its place and takes focus
    /// (the other cards that change rows fade out and in instead of flying across the grid).
    func testRemovingTheLastCardOfARowFocusesTheOneThatMovesUp() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.down)
        assertFocused("video.BV1mock0019")
        longPressSelect()
        waitFor("menu.removeWatchLater", timeout: 5)
        press(.down, times: 4)
        XCTAssertEqual(libraryFocusedMenuItem, "menu.removeWatchLater")
        press(.select)
        waitFor("toast", timeout: 5)
        attachScreenshot("confirmed")
        libraryWaitForFocus(on: "video.BV1mock0014")
        settle(1)
        let moved = element("video.BV1mock0014").frame, before = element("video.BV1mock0007").frame
        // Lifted by focus, the card that moved up reaches a little past the row's edges.
        XCTAssertEqual(moved.minY, before.minY, accuracy: 30, "the next row's first card did not move up")
        attachScreenshot("moved-up")
    }

    func testClearWatchedAsksFirst() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.left)
        assertFocused("watchLater.clearWatched")
        press(.select)
        libraryFocusConfirmation("清除", openedBy: "watchLater.clearWatched")
        attachScreenshot("clear-confirmation")
        press(.select)
        waitFor("toast", timeout: 5)
        XCTAssertTrue(element("toast").label.contains("3"), "the toast says \(element("toast").label)")
        settle(1)
        for watched in ["video.BV1mock0019", "video.BV1mock0023", "video.BV1mock0022"] {
            XCTAssertFalse(element(watched).exists, "\(watched) is still listed")
        }
        // Nothing is left to clear, so focus does not stay on the button that turned off.
        libraryWaitForFocus(on: "watchLater.playAll")
        attachScreenshot("cleared")
    }

    func testStates() {
        launch(tab: "watchLater", extra: ["-state", "loading"])
        waitFor("watchLater.loading")
        attachScreenshot("loading")

        launch(tab: "watchLater", extra: ["-state", "empty"])
        waitFor("watchLater.empty")
        enterContent()
        XCTAssertEqual(focusedElement.label, "刷新")
        attachScreenshot("empty")

        launch(tab: "watchLater", extra: ["-state", "error"])
        waitFor("watchLater.error")
        enterContent()
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("error")

        launch(tab: "watchLater", extra: ["-loggedOut"])
        waitFor("watchLater.loginRequired")
        enterContent()
        XCTAssertEqual(focusedElement.label, "扫码登录")
        attachScreenshot("logged-out")
    }
}
