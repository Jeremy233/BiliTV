import XCTest

/// 直播 tab: the followed shelf, the area row, the recommended grid and their states.
final class LiveHomeTests: BiliTVTestCase {
    func testDefaultFocusIsTheFirstFollowedRoom() {
        launch(tab: "live")
        waitFor("screen.live")
        waitFor("shelf.liveFollowed")
        enterContent()
        assertFocused("live.7006")
        attachScreenshot("home")
    }

    func testFocusMovesThroughTheShelfTheAreasAndTheGrid() {
        launch(tab: "live")
        waitFor("shelf.liveFollowed")
        enterContent()
        press(.right)
        assertFocused("live.7007")
        press(.right)
        assertFocused("live.7007")   // the end of the shelf
        press(.left)
        assertFocused("live.7006")
        press(.down)
        let area = focusedIdentifier
        XCTAssertTrue(area.hasPrefix("live.area."), "focus is on \(area), not on an area")
        attachScreenshot("areas")
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.area."))
        XCTAssertNotEqual(focusedIdentifier, area, "Right did not move along the areas")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid")
        attachScreenshot("grid")
        let inGrid = focusedIdentifier
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"))
        XCTAssertNotEqual(focusedIdentifier, inGrid, "Right did not move along the grid")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid's second row")
        press(.up, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.area."), "focus is on \(focusedIdentifier), not on an area")
        press(.up)
        XCTAssertTrue(["live.7006", "live.7007"].contains(focusedIdentifier), "focus is on \(focusedIdentifier), not on the shelf")
        openSidebar()
        assertFocused("tab.live")
    }

    func testARoomOpensFromTheGridAndMenuComesBackToIt() {
        launch(tab: "live")
        waitFor("shelf.liveFollowed")
        enterContent()
        press(.down, times: 2)
        let card = focusedIdentifier
        XCTAssertTrue(card.hasPrefix("live.70"), "focus is on \(card), not in the grid")
        press(.select)
        waitFor("player")
        waitForLivePlayback()
        attachScreenshot("room")
        closePlayer()
        assertFocused(card)
        attachScreenshot("returned")
    }

    func testLongPressOffersTheStreamerAndTheArea() {
        launch(tab: "live")
        waitFor("shelf.liveFollowed")
        enterContent()
        let card = focusedIdentifier
        longPressSelect()
        waitFor("menu.uploader", timeout: 5)
        waitFor("menu.liveArea", timeout: 5)
        attachScreenshot("menu")
        press(.down)
        press(.select)
        waitFor("screen.liveArea")
        attachScreenshot("area")
        press(.menu)
        waitForDisappearance(of: "screen.liveArea")
        settle()
        assertFocused(card)
    }

    func testLoggedOutThereIsNoFollowedShelf() {
        launch(tab: "live", extra: ["-loggedOut"])
        waitFor("screen.live")
        enterContent()
        XCTAssertFalse(element("shelf.liveFollowed").exists)
        // Without the followed shelf, focus starts on the first recommended room.
        assertFocused("live.7000")
        attachScreenshot("logged-out")
        press(.up)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.area."), "focus is on \(focusedIdentifier), not on an area")
    }

    /// The followed list's shape is unverified: when it does not decode, its shelf says so and offers a
    /// retry, and the rest of the live home works.
    func testAFollowedListThatFailsLeavesTheRestWorking() {
        launch(tab: "live", extra: ["-liveScenario", "followedFails"])
        waitFor("screen.live")
        XCTAssertTrue(liveText(containing: "关注的直播没有加载出来").waitForExistence(timeout: 10))
        waitFor("live.followedRetry")
        enterContent()
        assertFocused("live.7000")
        attachScreenshot("followed-failed")
        press(.up, times: 2)
        assertFocused("live.followedRetry")
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid")
    }

    /// The grid pages on; for a logged-out viewer the third page needs login, and the list says so.
    func testTheGridLoadsMoreAndEndsWithALoginInvitation() {
        launch(tab: "live", extra: ["-loggedOut"])
        waitFor("screen.live")
        enterContent()
        press(.down, times: 5)
        XCTAssertTrue(liveWaitUntil(10) { self.element("live.7015").exists }, "the second page did not load")
        press(.down, times: 4)
        let invitation = liveText(containing: "扫码登录后可以看到更多直播")
        XCTAssertTrue(invitation.waitForExistence(timeout: 10), "the list does not end with the login invitation")
        press(.down)
        XCTAssertEqual(focusedElement.label, "扫码登录")
        attachScreenshot("login-for-more")
    }

    /// Back walks up one level at a time (SPEC 4): from deep in the grid to the first room at the top,
    /// and only from there to the sidebar.
    func testBackGoesToTheTopBeforeTheSidebar() {
        launch(tab: "live")
        waitFor("shelf.liveFollowed")
        enterContent()
        assertFocused("live.7006")
        press(.down, times: 4)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid")
        XCTAssertNotEqual(focusedIdentifier, "live.7006")
        attachScreenshot("scrolled")
        press(.menu)
        settle(1)
        assertFocused("live.7006")
        attachScreenshot("back-at-top")
        press(.menu)
        settle(1)
        assertFocused("tab.live")
    }

    /// The same signed out, from six rows down the grid: the first room is the grid's own, which had
    /// scrolled far out of view. Back once did nothing there, however often it was pressed.
    func testBackFromDeepInTheGridSignedOut() {
        launch(tab: "live", extra: ["-loggedOut"])
        waitFor("screen.live")
        enterContent()
        settle(1)
        let first = focusedIdentifier
        XCTAssertTrue(first.hasPrefix("live."), "focus starts on \(first), not on a room")
        press(.down, times: 6)
        XCTAssertNotEqual(focusedIdentifier, first)
        press(.menu)
        settle(1.5)
        assertFocused(first)
        press(.menu)
        settle(1)
        assertFocused("tab.live")
    }

    func testLoadingShowsSkeletons() {
        launch(tab: "live", extra: ["-state", "loading"])
        waitFor("screen.live")
        settle(2)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'live.'")).firstMatch.exists)
        attachScreenshot("loading")
    }

    func testEmptyOffersARefresh() {
        launch(tab: "live", extra: ["-state", "empty"])
        waitFor("screen.live")
        XCTAssertTrue(app.staticTexts["现在没有推荐的直播"].waitForExistence(timeout: 5))
        enterContent()
        XCTAssertEqual(focusedElement.label, "刷新")
        attachScreenshot("empty")
    }

    func testErrorSaysWhyWithTheCodeAndOffersRetry() {
        launch(tab: "live", extra: ["-state", "error"])
        waitFor("screen.live")
        XCTAssertTrue(liveText(containing: "-500").waitForExistence(timeout: 5))
        enterContent()
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("error")
    }
}
