import XCTest

/// 历史记录 with the mock history (`MockCatalog.libraryHistory`). 今天 holds, in order:
/// BV1mock0000, episode 980008, BV1mock0002, live 7000 (row 1) and BV1mock0003, BV1mock0013 (row 2);
/// 昨天 starts with BV1mock0001. The ControlBar carries 今天 on the left, 类型 and 清空 on the right.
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
        // Up from the first row reaches the ControlBar: 类型 is the control nearest the first column.
        press(.up)
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "Up from the first row went to \(focusedIdentifier)")
        attachScreenshot("controls")
        press(.right)
        assertFocused("history.clear")
        // Straight down from 清空, the last column.
        press(.down)
        assertFocused("live.7000")
        // Down from the last row of 今天 reaches 昨天, even where nothing is straight below.
        press(.left, times: 3)
        assertFocused("video.BV1mock0000")
        press(.down, times: 2)
        assertFocused("video.BV1mock0001")
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first column did not open the sidebar")
    }

    /// SPEC 4: Back from far down the page first goes back to the top, then opens the sidebar.
    func testBackGoesToTheTopFirst() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.down, times: 4)
        XCTAssertFalse(focusedIdentifier.isEmpty || focusedIdentifier.hasPrefix("tab."))
        XCTAssertFalse(element("history.type").isHittable, "the page did not scroll down")
        attachScreenshot("scrolled")
        press(.menu)
        settle(1)
        assertFocused("video.BV1mock0000")
        XCTAssertTrue(element("history.type").isHittable, "the page is not back at its top")
        attachScreenshot("back-at-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back at the top did not open the sidebar")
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

    /// 从历史中移除: the card fades out, the next one moves into its place and takes focus.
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
        // The toast confirms at once; the card leaves once the menu has handed focus back to it.
        waitFor("toast", timeout: 5)
        attachScreenshot("confirmed")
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
        press(.up)
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "Up from the first card went to \(focusedIdentifier), not to 类型")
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
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "focus left the type menu: \(focusedIdentifier)")
        attachScreenshot("type-live")
    }

    /// A type with nothing left says so under the ControlBar, whose type menu stays, and leads back to 全部.
    func testEmptyTypeLeadsBackToAll() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.up)
        XCTAssertTrue(libraryFocusIsWithin("history.type"), "Up from the first card went to \(focusedIdentifier)")
        press(.select)
        XCTAssertTrue(libraryMenuItem("直播").waitForExistence(timeout: 3), "the type menu did not open")
        press(.down, times: 3)
        press(.select)
        waitFor("live.7000")
        settle(1)
        press(.down)
        // 直播 holds two rooms, one watched today and one earlier: take both out.
        for room in ["live.7000", "live.7003"] {
            libraryWaitForFocus(on: room)
            longPressSelect()
            waitFor("menu.removeHistory", timeout: 5)
            press(.select)
            waitForDisappearance(of: room, timeout: 5)
        }
        waitFor("history.empty")
        XCTAssertTrue(app.staticTexts["没有直播的观看记录"].exists, "the empty state does not name the type")
        XCTAssertTrue(element("history.type").exists, "the type menu went away with the list")
        settle(1)
        attachScreenshot("empty-type")
        for _ in 0..<3 where focusedElement.label != "查看全部" { press(.down) }
        XCTAssertEqual(focusedElement.label, "查看全部")
        press(.select)
        waitFor("video.BV1mock0000")
    }

    func testClearAsksFirstThenEmptiesTheList() {
        launch(tab: "history")
        waitFor("screen.history")
        enterContent()
        press(.up)
        if focusedIdentifier != "history.clear" { press(.right) }
        assertFocused("history.clear")
        press(.select)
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
        settle(1)
        XCTAssertEqual(focusedElement.label, "刷新", "focus is not on the empty state's button")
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
