import XCTest

/// 历史记录 with the mock history (`MockCatalog.libraryHistory`). 今天 holds, in order:
/// BV1mock0000, episode 980008, BV1mock0002, live 7000 (row 1) and BV1mock0003, BV1mock0013 (row 2).
final class HistoryTests: BiliTVTestCase {
    func testDefaultFocusIsTheMostRecentVideo() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        assertFocused("video.BV1mock0000")
        XCTAssertTrue(app.staticTexts["今天"].exists, "no 今天 group")
        XCTAssertTrue(app.staticTexts["电视 · 看到 12:48"].exists, "the card does not say where and how far it was watched")
        attachScreenshot("history")
        press(.down, times: 3)
        XCTAssertTrue(app.staticTexts["昨天"].exists, "no 昨天 group")
        attachScreenshot("yesterday")
    }

    func testFocusMovesInEveryDirection() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.right)
        assertFocused("episode.980008")
        press(.down)
        assertFocused("video.BV1mock0013")
        press(.left)
        assertFocused("video.BV1mock0003")
        press(.up)
        assertFocused("video.BV1mock0000")
        // Up lands on the first control, 类型, whichever card it starts from.
        press(.up)
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "Up from the first row went to \(focusedIdentifier)")
        attachScreenshot("controls")
        press(.right)
        assertFocused("history.clear")
        press(.left)
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video.") || focusedIdentifier.hasPrefix("live."),
                      "Down from the controls went to \(focusedIdentifier)")
        // Down from the last row of 今天 reaches 昨天, even where nothing is straight below.
        press(.left, times: 3)
        assertFocused("video.BV1mock0000")
        press(.down, times: 2)
        assertFocused("video.BV1mock0001")
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first column did not open the sidebar")
    }

    func testSelectResumesAndComesBackToTheSameCard() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        press(.select)
        waitFor("player")
        attachScreenshot("player")
        closePlayer()
        assertFocused("video.BV1mock0002")
    }

    /// 从历史中移除: the card collapses, the next one moves into its place and takes focus.
    func testRemoveFillsTheGapAndFocusesTheNextCard() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        longPressSelect()
        waitFor("menu.removeHistory", timeout: 5)
        attachScreenshot("menu")
        press(.down, times: 4)
        XCTAssertEqual(libraryFocusedMenuItem, "menu.removeHistory")
        press(.select)
        // The toast appears as the card starts to collapse: catch the fill mid-way.
        waitFor("toast", timeout: 5)
        attachScreenshot("collapsing")
        libraryWaitForFocus(on: "live.7000")
        attachScreenshot("removed")
        XCTAssertFalse(element("video.BV1mock0002").exists, "the removed card is still there")
    }

    /// The last card of a group hands focus back to the card before it.
    func testRemovingTheLastCardOfAGroupFocusesTheOneBefore() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.down)
        press(.right)
        assertFocused("video.BV1mock0013")
        longPressSelect()
        waitFor("menu.removeHistory", timeout: 5)
        press(.down, times: 4)
        press(.select)
        waitFor("toast", timeout: 5)
        libraryWaitForFocus(on: "video.BV1mock0003")
        XCTAssertFalse(element("video.BV1mock0013").exists)
    }

    /// Episodes and live rooms have only the removal in their menu.
    func testEpisodeMenuOffersRemoval() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.right)
        assertFocused("episode.980008")
        longPressSelect()
        waitFor("menu.removeHistory", timeout: 5)
        XCTAssertFalse(element("menu.watchLater").exists, "the video items do not apply to an episode")
        attachScreenshot("episode-menu")
        press(.menu)
        libraryWaitForFocus(on: "episode.980008")
    }

    func testTypeMenuShowsOnlyThatType() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.right, times: 3)
        assertFocused("live.7000")
        press(.up)
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "Up from the last column went to \(focusedIdentifier), not to 类型")
        press(.select)
        settle(1)
        attachScreenshot("type-menu")
        XCTAssertTrue(libraryMenuItem("视频").waitForExistence(timeout: 3), "the type menu did not open")
        // 全部, 视频, 番剧影视, 直播
        press(.down, times: 3)
        press(.select)
        waitFor("live.7000")
        settle(1)
        XCTAssertFalse(element("video.BV1mock0000").exists, "videos are still listed under 直播")
        XCTAssertTrue(element("live.7003").exists)
        attachScreenshot("type-live")
    }

    func testClearAsksFirstThenEmptiesTheList() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.up)
        if focusedIdentifier != "history.clear" { press(.right) }
        assertFocused("history.clear")
        press(.select)
        settle(1)
        attachScreenshot("clear-pressed")
        libraryFocusConfirmation("清空", openedBy: "history.clear")
        attachScreenshot("clear-confirmation")
        // Menu backs out and keeps everything.
        press(.menu)
        libraryWaitForFocus(on: "history.clear")
        XCTAssertTrue(element("video.BV1mock0000").exists, "cancelling the confirmation cleared the history")
        press(.select)
        libraryFocusConfirmation("清空", openedBy: "history.clear")
        press(.select)
        waitFor("history.empty")
        attachScreenshot("cleared")
    }

    func testStates() {
        launch(tab: "history", extra: ["-state", "loading"])
        waitFor("screen.history")
        waitFor("history.loading")
        attachScreenshot("loading")

        launch(tab: "history", extra: ["-state", "empty"])
        waitFor("history.empty")
        enterContent()
        XCTAssertEqual(focusedElement.label, "刷新")
        attachScreenshot("empty")

        launch(tab: "history", extra: ["-state", "error"])
        waitFor("history.error")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '-500'")).firstMatch.exists, "the error has no code")
        enterContent()
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("error")

        launch(tab: "history", extra: ["-loggedOut"])
        waitFor("history.loginRequired")
        enterContent()
        XCTAssertEqual(focusedElement.label, "扫码登录")
        attachScreenshot("logged-out")
        press(.select)
        waitFor("screen.login")
    }
}
