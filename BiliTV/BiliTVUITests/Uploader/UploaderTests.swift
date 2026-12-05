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

    /// The text shown on what has focus. The shared filter menu carries no label of its own, and the
    /// element that reports focus is inside the menu's button.
    private var focusedText: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.label.isEmpty { return focused.label }
        let text = focused.staticTexts.firstMatch
        return text.exists ? text.label : ""
    }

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
        // The mock pages 20 videos at a time; the seventh row is on the second page.
        press(.down, times: 6)
        let position = Int(focusedIdentifier.split(separator: "-").last ?? "") ?? 0
        XCTAssertGreaterThanOrEqual(position, 20, "row 7 should come from page 2, focus is on '\(focusedIdentifier)'")
        attachScreenshot("videos-scrolled")
    }

    /// The sort menu sits above the right-hand columns of 投稿: Up from there reaches it.
    func testSortMenu() {
        openUploader()
        press(.down, times: 2)
        let first = focusedIdentifier
        press(.right, times: 3)
        press(.up)
        XCTAssertTrue(focusedText.hasPrefix("排序"), "Up from the last column went to '\(focusedIdentifier)' \(focusedText)")
        press(.select)
        settle(1)
        attachScreenshot("sort-menu")
        press(.down)
        press(.select)
        settle(1)
        let sorted = app.buttons.containing(NSPredicate(format: "label == %@", "排序：最多播放")).firstMatch
        XCTAssertTrue(sorted.exists, "the sort menu does not say 最多播放")
        XCTAssertFalse(element(first).exists, "a new order should show other videos")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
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

    /// Back from the grid returns to the header before it leaves the page (SPEC 4).
    func testBackFromTheGridReturnsToTheHeader() {
        openUploader()
        press(.down, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)'")
        attachScreenshot("videos-row-2")
        press(.menu)
        assertFocused("uploader.follow")
        attachScreenshot("back-to-header")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
    }

    func testCollectionBackFromTheGrid() {
        launch(route: "uploader:101", extra: ["-collection", "5003"])
        waitFor("screen.collection")
        enterContent()
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)'")
        attachScreenshot("collection-row-2")
        press(.menu)
        assertFocused("collection.playAll")
        press(.menu)
        waitForDisappearance(of: "screen.collection")
        waitFor("screen.uploader")
    }

    /// Frames straight after switching 投稿 to 合集和系列: the grids fade into each other, nothing
    /// slides or blinks (SPEC 3.5).
    func testMotionFrames() {
        openUploader()
        press(.down)
        XCTAssertEqual(focusedLabel, "投稿")
        remote.press(.right)
        for frame in 0..<5 { attachScreenshot("switch-\(frame)") }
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

    /// The video menu works on the page; it leaves out "UP 主页", which would lead back here.
    func testLongPressMenu() {
        openUploader()
        press(.down, times: 2)
        let lockup = focusedIdentifier
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        XCTAssertFalse(element("menu.uploader").exists, "the uploader's own page should not offer UP 主页")
        attachScreenshot("menu")
        press(.select)
        waitFor("toast", timeout: 3)
        assertFocused(lockup)
    }

    func testCollectionLongPressMenu() {
        launch(route: "uploader:101", extra: ["-collection", "5003"])
        waitFor("screen.collection")
        enterContent()
        press(.down)
        let lockup = focusedIdentifier
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        attachScreenshot("collection-menu")
        press(.select)
        waitFor("toast", timeout: 3)
        assertFocused(lockup)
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
        // While the profile loads, the follow button is already there to take focus.
        launch(route: "uploader:101", extra: ["-state", "loading"])
        waitFor("screen.uploader")
        enterContent()
        assertFocused("uploader.follow")
        attachScreenshot("loading")
    }
}
