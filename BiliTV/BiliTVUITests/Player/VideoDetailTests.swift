import XCTest

/// The video detail page (SPEC 6.15), opened from the long-press menu or `-route video:<bvid>`.
final class VideoDetailTests: BiliTVTestCase {
    func testDefaultFocusIsPlay() {
        launch(route: "video:BV1mock0000")
        waitFor("screen.videoDetail")
        waitFor("videoDetail.play")
        enterContent()
        assertFocused("videoDetail.play")
        attachScreenshot("detail")
    }

    func testMovesFromPlayToTheActionsAndDown() {
        launch(route: "video:BV1mock0000")
        waitFor("videoDetail.play")
        enterContent()
        press(.right)
        assertFocused("player.like")
        press(.left)
        assertFocused("videoDetail.play")
        press(.down)
        assertFocused("player.uploader")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("player.episode."), "focus is on \(focusedIdentifier), not on the 合集 row")
        attachScreenshot("detail-collection")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier), not on a related video")
        attachScreenshot("detail-related")
        press(.down)
        attachScreenshot("detail-comments")
        press(.menu)
        assertFocused("videoDetail.play")
    }

    func testPlayOpensThePlayerAndComesBack() {
        launch(route: "video:BV1mock0000")
        waitFor("videoDetail.play")
        enterContent()
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("videoDetail.play")
    }

    func testLongPressMenuOpensDetailFromHome() {
        launch()
        waitFor("screen.home")
        enterContent()
        longPressSelect()
        waitFor("menu.detail", timeout: 5)
        press(.down, times: 3)
        press(.select)
        waitFor("screen.videoDetail")
        waitFor("videoDetail.play")
        attachScreenshot("from-menu")
    }

    func testMultiPartVideoShowsParts() {
        launch(route: "video:BV1mock0002")
        waitFor("videoDetail.play")
        enterContent()
        press(.down, times: 2)
        assertFocused("player.episode.BV1mock0002#1")
        attachScreenshot("parts")
    }

    func testLoadingAndError() {
        launch(route: "video:BV1mock0000", extra: ["-state", "error"])
        waitFor("screen.videoDetail")
        settle(1.5)
        XCTAssertTrue(app.buttons["重试"].exists, "the error state has no 重试")
        attachScreenshot("error")
        launch(route: "video:BV1mock0000", extra: ["-state", "loading"])
        waitFor("screen.videoDetail")
        settle(1.5)
        attachScreenshot("loading")
    }
}
