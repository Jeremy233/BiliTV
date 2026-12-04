import XCTest

/// 追番追剧 (`-tab bangumi`) against the mock account's lists. The first season of 追番 (9000) is
/// being watched at 第 5 话 of 12 and is followed by 9015.
final class BangumiFollowTests: BiliTVTestCase {
    private func open(_ extra: [String] = []) {
        launch(tab: "bangumi", extra: extra)
        waitFor("screen.bangumi")
    }

    /// Focus starts on the first poster; Select opens its season and Menu comes back to it.
    func testGridOpensSeasonAndReturns() {
        open()
        waitFor("season.9000")
        enterContent()
        assertFocused("season.9000")
        attachScreenshot("grid")
        press(.right)
        assertFocused("season.9015")
        press(.left)
        press(.select)
        waitFor("season.play")
        press(.menu)
        waitForDisappearance(of: "season.play")
        assertFocused("season.9000")
    }

    /// Up reaches 追番 / 追剧; 追剧 shows the other list.
    func testKindPickerSwitchesList() {
        open()
        waitFor("season.9000")
        enterContent()
        press(.up)
        press(.right)
        settle(1.5)
        press(.down)
        assertFocused("season.9022")
        attachScreenshot("drama")
    }

    /// The status menu narrows the list to one status.
    func testStatusMenuFilters() {
        open(["-bangumiStatus", "want"])
        waitFor("season.9012")
        enterContent()
        waitFor("bangumi.status")
        XCTAssertTrue(pgcText(of: "bangumi.status").contains("想看"), pgcText(of: "bangumi.status"))
        XCTAssertFalse(element("season.9000").exists, "a season being watched is listed under 想看")
        attachScreenshot("want-to-watch")
    }

    /// Holding Select offers the lists and 取消追番; unfollowing folds the poster away and focus
    /// lands on the one that takes its place.
    func testLongPressUnfollows() {
        open()
        waitFor("season.9000")
        enterContent()
        longPressSelect()
        waitFor("menu.unfollow", timeout: 5)
        attachScreenshot("menu")
        for _ in 0..<5 where !pgcHasFocus(within: "menu.unfollow") { press(.down) }
        pgcAssertFocus(within: "menu.unfollow")
        press(.select)
        waitFor("toast", timeout: 3)
        settle(1)
        waitForDisappearance(of: "season.9000", timeout: 5)
        assertFocusArrives(on: "season.9015")
        attachScreenshot("unfollowed")
    }

    /// SPEC 4: Back from a lower row goes to the first poster at the top; only Back from the top
    /// row opens the sidebar.
    func testBackFromALowerRowGoesToTheTopFirst() {
        open()
        waitFor("season.9000")
        enterContent()
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        XCTAssertNotEqual(focusedIdentifier, "season.9000")
        press(.menu)
        settle(1)
        assertFocused("season.9000")
        attachScreenshot("back-to-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back from the top row did not open the sidebar")
    }

    func testSignedOutAsksToSignIn() {
        open(["-loggedOut"])
        XCTAssertTrue(app.buttons["扫码登录"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("signed-out")
        press(.select)
        waitFor("screen.login")
    }

    func testLoadingState() {
        open(["-state", "loading"])
        waitFor("bangumi.status")
        settle(2)
        XCTAssertFalse(element("season.9000").exists)
        attachScreenshot("loading")
    }

    func testEmptyListOffersTheIndex() {
        open(["-state", "empty"])
        waitFor("bangumi.browse")
        enterContent()
        for _ in 0..<3 where focusedIdentifier != "bangumi.browse" { press(.down) }
        assertFocused("bangumi.browse")
        attachScreenshot("empty")
        press(.select)
        waitFor("screen.pgcIndex")
    }

    func testErrorState() {
        open(["-state", "error"])
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("error")
    }
}
