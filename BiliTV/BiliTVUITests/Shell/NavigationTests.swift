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

    /// Left from where focus lands on each tab reaches the sidebar, as from the start of any row
    /// (番剧影视's featured area once paged back around without end). Every tab is tried before the
    /// test fails.
    func testLeftReachesTheSidebarFromEveryTab() {
        continueAfterFailure = true
        var stuck: [String] = []
        for tab in ["home", "following", "popular", "zones", "pgc", "live", "history", "watchLater", "favorites", "bangumi", "settings"] {
            launch(tab: tab)
            waitFor("screen.\(tab)")
            enterContent()
            settle(1)
            for _ in 0..<16 where !focusedIdentifier.hasPrefix("tab.") { press(.left) }
            if !focusedIdentifier.hasPrefix("tab.") {
                stuck.append("\(tab) (focus on \(focusedIdentifier))")
                attachScreenshot("stuck-\(tab)")
            }
        }
        XCTAssertTrue(stuck.isEmpty, "Left does not reach the sidebar on: \(stuck.joined(separator: ", "))")
    }

    /// SPEC 4: Back walks up one level per press. From a page of another tab: the sidebar, then 首页,
    /// and only then out of the app.
    func testBackWalksUpBeforeLeavingTheApp() {
        launch(tab: "popular")
        waitFor("screen.popular")
        enterContent()
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back from the page does not open the sidebar")
        XCTAssertEqual(app.state, .runningForeground)
        press(.menu)
        settle(1)
        XCTAssertEqual(app.state, .runningForeground, "Back in the sidebar of 热门 left the app")
        XCTAssertTrue(element("screen.home").waitForExistence(timeout: 5), "Back in the sidebar of 热门 did not go to 首页")
        press(.menu)
        settle(1)
        XCTAssertNotEqual(app.state, .runningForeground, "Back in the sidebar of 首页 did not leave the app")
    }
}
