import XCTest

/// 稍后再看 with the mock list (`MockCatalog.libraryWatchLater`), four to a row:
/// BV1mock0012, 0021, 0007, 0019 (watched) / 0014, 0016, 0011, 0023 (watched) / 0018, 0009, 0020, 0022 (watched) / 0017, 0010.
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
        press(.right)
        XCTAssertTrue(libraryFocusIsWithin("watchLater.filter"), "Right from 播放全部 went to \(focusedIdentifier)")
        press(.right)
        assertFocused("watchLater.clearWatched")
        press(.left, times: 2)
        assertFocused("watchLater.playAll")
        press(.down)
        assertFocused("video.BV1mock0012")
        press(.right)
        assertFocused("video.BV1mock0021")
        press(.down)
        assertFocused("video.BV1mock0016")
        press(.left)
        assertFocused("video.BV1mock0014")
        press(.up, times: 2)
        assertFocused("watchLater.playAll")
        press(.down)
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first column did not open the sidebar")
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
        press(.right)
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
        press(.right)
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

    /// 移除: the card collapses and the next one moves into its place with focus.
    func testRemoveFillsTheGapAndFocusesTheNextCard() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.down)
        press(.right)
        assertFocused("video.BV1mock0021")
        longPressSelect()
        waitFor("menu.removeWatchLater", timeout: 5)
        attachScreenshot("menu")
        press(.down, times: 4)
        XCTAssertEqual(libraryFocusedMenuItem, "menu.removeWatchLater")
        press(.select)
        waitFor("toast", timeout: 5)
        libraryWaitForFocus(on: "video.BV1mock0007")
        XCTAssertFalse(element("video.BV1mock0021").exists, "the removed card is still there")
        attachScreenshot("removed")
    }

    func testClearWatchedAsksFirst() {
        launch(tab: "watchLater")
        waitFor("screen.watchLater")
        enterContent()
        press(.right, times: 2)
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
