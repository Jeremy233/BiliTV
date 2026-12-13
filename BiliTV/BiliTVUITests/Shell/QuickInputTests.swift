import XCTest

/// The remote pressed quickly, as a person in a hurry does: the app must end up where the presses
/// lead, with focus in the content, never stuck between screens.
final class QuickInputTests: BiliTVTestCase {
    /// Select then Back at once, three times: the player opens and closes cleanly, focus is back on
    /// the card, and a fourth Select still plays.
    func testPlayerOpenedAndClosedQuickly() {
        launch()
        waitFor("screen.home")
        enterContent()
        press(.right)
        let lockup = focusedIdentifier
        for _ in 0..<3 {
            remote.press(.select)
            remote.press(.menu)
            settle(1.5)
        }
        settle(1.5)
        XCTAssertFalse(element("player").exists, "the player is still there")
        XCTAssertEqual(focusedIdentifier, lockup, "focus is on \(focusedIdentifier), not back on the card")
        attachScreenshot("after-quick-open-close")
        press(.select)
        waitFor("player")
    }

    /// Down through the sidebar without pausing, then Select: the tab it stops on opens with focus
    /// in its content; Up again quickly and Select: 首页 opens.
    func testSidebarWalkedQuickly() {
        launch()
        waitFor("screen.home")
        enterContent()
        openSidebar()
        assertFocused("tab.home")
        for _ in 0..<4 { remote.press(.down) }
        settle(1)
        let tab = focusedIdentifier
        XCTAssertTrue(tab.hasPrefix("tab."), "focus left the sidebar: \(tab)")
        press(.select)
        settle(3)
        let screen = "screen." + tab.dropFirst("tab.".count)
        waitFor(String(screen))
        attachScreenshot("quick-tab")
        openSidebar()
        for _ in 0..<4 { remote.press(.up) }
        settle(1)
        assertFocused("tab.home")
        press(.select)
        waitFor("screen.home")
        XCTAssertFalse(focusedIdentifier.hasPrefix("tab."), "focus stayed in the sidebar")
    }

    /// The other pages with a grid below other rows (直播, 动态, search results, an uploader): Down
    /// flicked from where focus lands reaches the card the same presses reach one at a time. Every
    /// page is tried before the test fails. Under the search results' two shelves, focus once stopped
    /// in the grid's first row, as on 首页.
    func testFlickedDownOnPagesWithAGridBelow() {
        continueAfterFailure = true
        let pages: [(name: String, tab: String?, route: String?, extra: [String], screen: String)] = [
            ("直播", "live", nil, [], "screen.live"),
            ("动态", "following", nil, [], "screen.following"),
            ("搜索结果", "search", nil, ["-searchQuery", "火山"], "screen.search"),
            ("UP 主", nil, "uploader:101", [], "screen.uploader"),
        ]
        for page in pages {
            func walk(flicked: Bool) -> String {
                launch(tab: page.tab, route: page.route, extra: page.extra)
                waitFor(page.screen)
                enterContent()
                settle(1)
                if flicked { pressQuickly(.down, times: 6) } else { press(.down, times: 6) }
                settle(2)
                return focusedIdentifier
            }
            let slow = walk(flicked: false)
            let flicked = walk(flicked: true)
            attachScreenshot("flicked-\(page.screen)")
            XCTAssertEqual(flicked, slow, "\(page.name): 6 Downs flicked stopped on \(flicked); one at a time they reach \(slow)")
        }
    }

    /// Down flicked along 热门's grid (`pressQuickly`) reaches the card the same presses reach one at
    /// a time, and that card is in view.
    func testPopularGridFlickedReachesWhereSlowPressesDo() {
        func walk(flicked: Bool) -> String {
            launch(tab: "popular")
            waitFor("screen.popular")
            enterContent()
            if flicked { pressQuickly(.down, times: 8) } else { press(.down, times: 8) }
            settle(2)
            return focusedIdentifier
        }
        let slow = walk(flicked: false)
        let flicked = walk(flicked: true)
        attachScreenshot("popular-flicked")
        XCTAssertEqual(flicked, slow, "8 Downs flicked stopped on \(flicked); one at a time they reach \(slow)")
        let focused = focusedElement
        XCTAssertTrue(focused.frame.minY >= 0 && focused.frame.maxY <= 1080, "the focused card is off screen: \(focused.frame)")
    }
}
