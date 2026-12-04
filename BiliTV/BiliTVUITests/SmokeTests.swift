import XCTest

/// The shell works end to end with the remote: launch, focus, the sidebar, the player, the gallery.
/// Feature tests follow the same shape; see "End-to-end tests" in docs/design/ARCHITECTURE.md.
final class SmokeTests: BiliTVTestCase {
    func testHomeShowsFocusedLockup() {
        launch()
        waitFor("screen.home")
        waitFor("home.stage")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier), not on a video lockup")
        attachScreenshot("home")
    }

    func testRightAndDownMoveFocus() {
        launch()
        waitFor("screen.home")
        enterContent()
        let first = focusedIdentifier
        press(.right)
        let second = focusedIdentifier
        XCTAssertTrue(second.hasPrefix("video."))
        XCTAssertNotEqual(second, first, "Right did not move focus")
        press(.down)
        let third = focusedIdentifier
        XCTAssertTrue(third.hasPrefix("video."))
        XCTAssertNotEqual(third, second, "Down did not move focus")
        attachScreenshot("moved")
    }

    func testSidebarSwitchesTab() {
        launch()
        waitFor("screen.home")
        enterContent()
        openSidebar()
        assertFocused("tab.home")
        attachScreenshot("sidebar")
        press(.down)
        assertFocused("tab.following")
        press(.select)
        waitFor("screen.following")
        // 动态 starts on its row of people (a live room or an uploader) above the feed.
        XCTAssertTrue(["live.", "user.", "video."].contains { focusedIdentifier.hasPrefix($0) },
                      "focus is on \(focusedIdentifier), not in the new tab")
        attachScreenshot("following")
    }

    func testSelectOpensPlayer() {
        launch()
        waitFor("screen.home")
        enterContent()
        press(.select)
        waitFor("player")
        attachScreenshot("player")
    }

    func testMenuReturnsToTheSameLockup() {
        launch()
        waitFor("screen.home")
        enterContent()
        press(.right)
        let lockup = focusedIdentifier
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(lockup)
        attachScreenshot("returned")
    }

    func testGalleryRoute() {
        launch(route: "gallery")
        waitFor("screen.gallery")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier), not on the first lockup")
        attachScreenshot("gallery")
    }

    /// Walks down the gallery: every kind of lockup takes focus under its identifier, and a toast shows.
    func testGalleryComponents() {
        launch(route: "gallery")
        waitFor("screen.gallery")
        enterContent()
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        attachScreenshot("video-lockup")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier), not on a poster")
        attachScreenshot("poster-lockup")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "focus is on \(focusedIdentifier), not on a live avatar")
        attachScreenshot("avatar-live")
        press(.right, times: 4)
        XCTAssertTrue(focusedIdentifier.hasPrefix("user."), "focus is on \(focusedIdentifier), not on an uploader avatar")
        attachScreenshot("avatar")
        press(.down)
        attachScreenshot("segmented")
        press(.down)
        press(.right, times: 5)   // the last button of the row shows a toast
        attachScreenshot("buttons")
        press(.select)
        waitFor("toast", timeout: 3)
        attachScreenshot("toast")
        press(.down)
        attachScreenshot("states")
        press(.down)
        waitFor("shelf.sample")
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier), not in the shelf")
        attachScreenshot("shelf")
    }

    /// Holding Select opens the video menu; its first item adds to 稍后再看 and confirms with a toast.
    func testLongPressMenu() {
        launch()
        waitFor("screen.home")
        enterContent()
        let lockup = focusedIdentifier
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        attachScreenshot("menu")
        press(.select)
        waitFor("toast", timeout: 3)
        attachScreenshot("toast")
        assertFocused(lockup)
    }

    /// 查看详情 in the video menu pushes the detail screen; Menu comes back to the lockup.
    func testMenuOpensDetail() {
        launch()
        waitFor("screen.home")
        enterContent()
        let lockup = focusedIdentifier
        longPressSelect()
        waitFor("menu.detail", timeout: 5)
        press(.down, times: 3)
        press(.select)
        waitFor("screen.videoDetail")
        attachScreenshot("detail")
        press(.menu)
        waitForDisappearance(of: "screen.videoDetail")
        settle()
        assertFocused(lockup)
    }
}
