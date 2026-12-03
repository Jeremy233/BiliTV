import XCTest

/// The uploader page and the collection page with mock data. 山海纪行 (mid 101) is live and not
/// followed by the mock account; 103 is followed.
final class UploaderTests: BiliTVTestCase {
    private func openUploader(_ mid: Int = 101, extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        launch(route: "uploader:\(mid)", extra: extra)
        waitFor("screen.uploader", file: file, line: line)
        enterContent(file: file, line: line)
    }

    private var focusedLabel: String { focusedElement.exists ? focusedElement.label : "" }

    func testHeaderTakesFocus() {
        openUploader()
        assertFocused("uploader.follow")
        XCTAssertTrue(focusedLabel.contains("关注"), "the follow button says '\(focusedLabel)'")
        attachScreenshot("header")
        press(.right)
        assertFocused("uploader.live")
        attachScreenshot("live-button")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("uploader.live")
    }

    func testVideosGrid() {
        openUploader()
        press(.down)
        XCTAssertEqual(focusedLabel, "投稿", "Down from the header should reach the selected segment")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)'")
        attachScreenshot("videos")
        press(.right)
        let lockup = focusedIdentifier
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(lockup)
        press(.down, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "the grid ends early: focus is on '\(focusedIdentifier)'")
        attachScreenshot("videos-scrolled")
    }

    func testSortMenu() {
        openUploader()
        press(.down, times: 2)
        let first = focusedIdentifier
        press(.up)
        // Found by its text: the shared FilterMenuButton is a Menu, whose button has no label or identifier.
        let sort = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "排序")).firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 5))
        for _ in 0..<3 where !sort.hasFocus { press(.right) }
        XCTAssertTrue(sort.hasFocus, "focus is on '\(focusedIdentifier)' \(focusedLabel), not on the sort menu")
        press(.select)
        settle(1)
        attachScreenshot("sort-menu")
        press(.down)
        press(.select)
        settle(1)
        XCTAssertTrue(sort.label.contains("最多播放"), "the sort menu says '\(sort.label)'")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        XCTAssertNotEqual(focusedIdentifier, first, "a new order should show other videos")
    }

    func testCollections() {
        openUploader()
        press(.down)
        press(.right)
        XCTAssertEqual(focusedLabel, "合集和系列")
        waitFor("collection.season-5000")
        press(.down)
        assertFocused("collection.season-5000")
        attachScreenshot("collections")
        press(.right)
        let card = focusedIdentifier
        press(.select)
        waitFor("screen.collection")
        assertFocused("collection.playAll")
        attachScreenshot("collection")
        press(.menu)
        waitForDisappearance(of: "screen.collection")
        settle()
        assertFocused(card)
    }

    func testCollectionPage() {
        launch(route: "uploader:101", extra: ["-collection", "5003"])
        waitFor("screen.collection")
        enterContent()
        assertFocused("collection.playAll")
        attachScreenshot("collection")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)'")
        attachScreenshot("collection-grid")
        press(.up)
        assertFocused("collection.playAll")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("collection.playAll")
    }

    func testSeriesPage() {
        launch(route: "uploader:101", extra: ["-collection", "series:6000"])
        waitFor("screen.collection")
        enterContent()
        attachScreenshot("series")
    }

    func testFollowAndUnfollow() {
        openUploader()
        assertFocused("uploader.follow")
        press(.select)
        waitFor("toast", timeout: 3)
        settle()
        assertFocused("uploader.follow")
        XCTAssertTrue(focusedLabel.contains("已关注"), "the button says '\(focusedLabel)' after following")
        attachScreenshot("followed")
        press(.select)
        settle(1)
        attachScreenshot("unfollow-confirmation")
        // The dialog opens on 再想想; 取消关注 is to its right.
        let unfollow = app.buttons["取消关注"].firstMatch
        XCTAssertTrue(unfollow.waitForExistence(timeout: 3), "no confirmation before unfollowing")
        for _ in 0..<2 where !unfollow.hasFocus { press(.right) }
        XCTAssertTrue(unfollow.hasFocus, "focus is on '\(focusedLabel)', not on 取消关注")
        press(.select)
        settle()
        assertFocused("uploader.follow")
        XCTAssertFalse(focusedLabel.contains("已关注"), "the button says '\(focusedLabel)' after unfollowing")
    }

    func testFollowedUploader() {
        openUploader(103)
        assertFocused("uploader.follow")
        XCTAssertTrue(focusedLabel.contains("已关注"), "the mock account follows 103; the button says '\(focusedLabel)'")
        XCTAssertFalse(element("uploader.live").exists, "103 is not live")
        attachScreenshot("followed-uploader")
    }

    func testFollowLoggedOutOpensLogin() {
        openUploader(extra: ["-loggedOut"])
        assertFocused("uploader.follow")
        press(.select)
        waitFor("screen.login")
    }

    func testStates() {
        openUploader(extra: ["-state", "empty"])
        press(.down, times: 2)
        attachScreenshot("empty")
        launch(route: "uploader:101", extra: ["-state", "error"])
        waitFor("screen.uploader")
        enterContent()
        XCTAssertEqual(focusedLabel, "重试")
        attachScreenshot("error")
        launch(route: "uploader:101", extra: ["-state", "loading"])
        waitFor("screen.uploader")
        settle(3)
        attachScreenshot("loading")
    }
}
