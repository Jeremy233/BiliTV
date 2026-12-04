import XCTest

/// Navigation that crosses features: a screen that was itself pushed pushes again.
final class NavigationTests: BiliTVTestCase {
    /// On the uploader page (a pushed screen) the shared video menu's 查看详情 pushes the detail
    /// screen, and Menu walks back the way it came.
    func testPushFromAPushedScreen() {
        launch(route: "uploader:101")
        waitFor("screen.uploader")
        enterContent()
        for _ in 0..<6 where !focusedIdentifier.hasPrefix("video.") { press(.down) }
        let video = focusedIdentifier
        XCTAssertTrue(video.hasPrefix("video."), "no video took focus on the uploader page")

        longPressSelect()
        waitFor("menu.detail", timeout: 5)
        for _ in 0..<5 where !element("menu.detail").hasFocus { press(.down) }
        press(.select)
        waitFor("screen.videoDetail")
        attachScreenshot("detail-from-uploader")

        press(.menu)
        waitForDisappearance(of: "screen.videoDetail")
        waitFor("screen.uploader")
        settle()
        assertFocused(video)
    }
}
