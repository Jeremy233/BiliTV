import XCTest

/// 收藏夹 with the mock folders (`MockCatalog.libraryCreatedFolders`, `librarySubscribedFolders`):
/// 我创建的 1001 默认收藏夹 (30), 1002 (8), 1003 (5), 1004 (6), 1005 (4, private), 1006 (empty);
/// 我订阅的合集 2001 (合集), 2002 (someone's folder), 2003 (合集). Videos are three to a row, under a
/// ControlBar with the folder's name on the left and 排序 and 播放全部 on the right.
final class FavoritesTests: BiliTVTestCase {
    func testDefaultFocusIsTheFirstFolder() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        assertFocused("favorites.folder.1001")
        waitFor("video.BV1mock0005")
        XCTAssertTrue(app.staticTexts["我创建的"].exists && app.staticTexts["我订阅的合集"].exists, "the folders are not in two groups")
        attachScreenshot("favorites")
    }

    /// Up and down the folders switches the videos at once; an empty folder says so and Right stays put.
    func testMovingThroughTheFoldersSwitchesTheVideos() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        // The videos cross-fade to the next folder's: catch them on the way.
        remote.press(.down)
        attachScreenshot("switching")
        settle()
        assertFocused("favorites.folder.1002")
        waitFor("video.BV1mock0011", timeout: 5)
        XCTAssertFalse(element("video.BV1mock0005").exists, "the previous folder's videos are still shown")
        attachScreenshot("second-folder")
        press(.down, times: 4)
        assertFocused("favorites.folder.1006")
        waitFor("favorites.folderEmpty", timeout: 5)
        press(.right)
        assertFocused("favorites.folder.1006")
        attachScreenshot("empty-folder")
        press(.up, times: 5)
        assertFocused("favorites.folder.1001")
    }

    /// Right enters the videos at the first one; Left from anywhere in them returns to the same folder.
    func testRightEntersAndLeftReturnsToTheSameFolder() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        press(.down, times: 2)
        assertFocused("favorites.folder.1003")
        waitFor("video.BV1mock0003", timeout: 5)
        press(.right)
        assertFocused("video.BV1mock0003")
        attachScreenshot("in-content")
        press(.right)
        assertFocused("video.BV1mock0014")
        press(.down)
        XCTAssertTrue(["video.BV1mock0015", "video.BV1mock0005"].contains(focusedIdentifier), "Down went to \(focusedIdentifier)")
        // The second row is level with another folder; Left still lands on 1003.
        leaveToTheFolders()
        assertFocused("favorites.folder.1003")
        attachScreenshot("selected-folder")
        press(.right)
        assertFocused("video.BV1mock0003")
        // Up from any video reaches the ControlBar at its primary button.
        press(.up)
        assertFocused("favorites.playAll")
        attachScreenshot("header")
        leaveToTheFolders()
        assertFocused("favorites.folder.1003")
    }

    /// SPEC 4: Back goes up one level at a time: from the videos to their folder, then to the sidebar.
    func testBackFromTheVideosReturnsToTheirFolder() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        waitFor("video.BV1mock0005", timeout: 5)
        press(.select)
        assertFocused("video.BV1mock0005")
        press(.down, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "Down in the videos went to \(focusedIdentifier)")
        XCTAssertFalse(element("favorites.playAll").isHittable, "the videos did not scroll down")
        attachScreenshot("deep-in-the-videos")
        press(.menu)
        libraryWaitForFocus(on: "favorites.folder.1001")
        settle(1)
        XCTAssertTrue(element("favorites.playAll").isHittable, "the videos did not go back to their top")
        attachScreenshot("back-to-the-folder")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back from the folders did not open the sidebar")
    }

    /// Presses Left until focus is back in the folder list (at most three times).
    private func leaveToTheFolders() {
        for _ in 0..<3 where !focusedIdentifier.hasPrefix("favorites.folder.") { press(.left) }
    }

    func testSelectOnAFolderEntersItsVideos() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        press(.down)
        waitFor("video.BV1mock0000", timeout: 5)
        press(.select)
        assertFocused("video.BV1mock0000")
    }

    func testSelectPlaysAndComesBackToTheSameVideo() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        waitFor("video.BV1mock0005", timeout: 5)
        press(.right)
        press(.right)
        assertFocused("video.BV1mock0012")
        press(.select)
        waitFor("player")
        closePlayer()
        libraryWaitForFocus(on: "video.BV1mock0012")
    }

    func testSortChangesTheOrder() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        waitFor("video.BV1mock0005", timeout: 5)
        press(.right)
        press(.up)
        if focusedIdentifier == "favorites.playAll" { press(.left) }
        XCTAssertTrue(libraryFocusIsWithin("favorites.sort"), "focus is on \(focusedIdentifier), not on the sort menu")
        press(.select)
        settle(1)
        attachScreenshot("sort-menu")
        XCTAssertTrue(libraryMenuItem("最多播放").waitForExistence(timeout: 3), "the sort menu did not open")
        press(.down)   // 最多播放
        press(.select)
        waitFor("video.BV1mock0000", timeout: 5)
        settle(1)
        let first = element("video.BV1mock0000").frame, second = element("video.BV1mock0023").frame
        XCTAssertEqual(first.minY, second.minY, accuracy: 2, "the most played videos do not lead")
        XCTAssertLessThan(first.minX, second.minX)
        attachScreenshot("most-played")
    }

    /// 取消收藏: the card fades out, the next moves in with focus, and the folder's count drops.
    func testUnfavoriteFillsTheGap() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        waitFor("video.BV1mock0005", timeout: 5)
        press(.right)
        assertFocused("video.BV1mock0005")
        longPressSelect()
        waitFor("menu.unfavorite", timeout: 5)
        attachScreenshot("menu")
        press(.down, times: 4)
        XCTAssertEqual(libraryFocusedMenuItem, "menu.unfavorite")
        press(.select)
        waitFor("toast", timeout: 5)
        libraryWaitForFocus(on: "video.BV1mock0012")
        XCTAssertFalse(element("video.BV1mock0005").exists, "the removed card is still there")
        XCTAssertTrue(app.staticTexts["29 个视频"].exists, "the folder count did not drop")
        attachScreenshot("removed")
    }

    /// A subscribed 合集 has no sort menu and its videos cannot be taken out.
    func testSubscribedCollectionIsReadOnly() {
        launch(tab: "favorites")
        waitFor("screen.favorites")
        enterContent()
        press(.down, times: 6)
        assertFocused("favorites.folder.2001")
        waitFor("video.BV1mock0004", timeout: 5)
        XCTAssertFalse(element("favorites.sort").exists, "a 合集 offers a sort menu")
        attachScreenshot("collection")
        press(.right)
        assertFocused("video.BV1mock0004")
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        XCTAssertFalse(element("menu.unfavorite").exists, "someone else's 合集 offers 取消收藏")
        attachScreenshot("collection-menu")
        press(.menu)
    }

    func testFolderPage() {
        launch(tab: "favorites", extra: ["-folder", "1002"])
        waitFor("screen.favFolder")
        enterContent()
        libraryWaitForFocus(on: "video.BV1mock0000")
        // No sidebar pill names a pushed page: its title leads the ControlBar.
        XCTAssertTrue(app.staticTexts["想去的地方"].exists, "the page has no title")
        attachScreenshot("folder-page")
        press(.right, times: 3)
        assertFocused("video.BV1mock0021")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        // From a lower row Back goes to the top of the page first; from there it pops the page.
        press(.menu)
        if element("screen.favFolder").exists {
            attachScreenshot("folder-page-top")
            press(.menu)
        }
        waitForDisappearance(of: "screen.favFolder")
        waitFor("screen.favorites")
    }

    func testStates() {
        launch(tab: "favorites", extra: ["-state", "loading"])
        waitFor("favorites.loading")
        attachScreenshot("loading")

        launch(tab: "favorites", extra: ["-state", "empty"])
        waitFor("favorites.empty")
        enterContent()
        XCTAssertEqual(focusedElement.label, "刷新")
        attachScreenshot("empty")

        launch(tab: "favorites", extra: ["-state", "error"])
        waitFor("favorites.error")
        enterContent()
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("error")

        launch(tab: "favorites", extra: ["-loggedOut"])
        waitFor("favorites.loginRequired")
        enterContent()
        XCTAssertEqual(focusedElement.label, "扫码登录")
        attachScreenshot("logged-out")
    }
}
