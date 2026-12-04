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

    /// The sidebar's 动态 entry carries the number of new items (the mocks report 12), and opening
    /// 动态 clears it.
    func testNewItemsCountOnTheSidebar() {
        launch()
        waitFor("screen.home")
        let tab = element("tab.following")
        let shows = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '12'"), object: tab)
        XCTAssertEqual(XCTWaiter().wait(for: [shows], timeout: 12), .completed, "the count is not on the tab: \(tab.label)")
        attachScreenshot("sidebar-count")
    }
}
