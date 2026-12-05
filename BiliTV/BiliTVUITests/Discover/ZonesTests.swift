import XCTest

/// 分区 (SPEC 6.4): the tiles, a zone's feed with its two orders, and the 超高清 and 视频播客 pages.
final class ZonesTests: BiliTVTestCase {
    private func openTiles() {
        launch(tab: "zones")
        waitFor("screen.zones")
        enterContent()
    }

    /// 超高清 and 视频播客 come first; focus starts on 超高清.
    func testTilesStartWithTheSpecials() {
        openTiles()
        assertFocused("zone.hd")
        attachScreenshot("tiles")
    }

    /// Five tiles to a row, in the site's order.
    func testMovesBetweenTiles() {
        openTiles()
        press(.right)
        assertFocused("zone.video_podcast")
        press(.right)
        assertFocused("zone.1005")
        press(.down)
        assertFocused("zone.1001")
        press(.left)
        assertFocused("zone.1004")
        press(.up)
        assertFocused("zone.video_podcast")
        press(.left)
        assertFocused("zone.hd")
        openSidebar()
        assertFocused("tab.zones")
    }

    /// SPEC 4: further down the tiles, Back first goes to the first tile; from there it opens the
    /// sidebar.
    func testBackGoesToTheTopFirst() {
        openTiles()
        press(.down, times: 3)
        assertFocused("zone.1014")
        press(.menu)
        assertFocused("zone.hd")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back at the top does not open the sidebar")
    }

    /// Back from every lower row brings focus to the first tile. From the sixth, scrolled off the
    /// screen as the page went back to its top, the tile once took focus away with it: nothing had
    /// focus. Every row is tried before the test fails.
    func testBackFromEveryRowGoesToTheFirstTile() {
        continueAfterFailure = true
        for rows in 1...6 {
            openTiles()
            press(.down, times: rows)
            let from = focusedIdentifier
            press(.menu)
            settle(1.5)
            XCTAssertEqual(focusedIdentifier, "zone.hd", "Back from \(from) (\(rows) rows down) left focus on '\(focusedIdentifier)'")
        }
    }

    /// A zone opens its feed; Menu comes back to the tile.
    func testZoneOpensAndFocusComesBack() {
        openTiles()
        press(.right, times: 2)
        assertFocused("zone.1005")
        press(.select)
        waitFor("screen.zone")
        waitForDiscoverText("动画")
        assertDiscoverFocus(startsWith: "video.")
        attachScreenshot("zone")
        press(.menu)
        waitForDisappearance(of: "screen.zone")
        settle()
        assertFocused("zone.1005")
    }

    /// A push from the pushed zone page: the video menu's UP 主页 opens the uploader.
    func testZonePageMenuOpensTheUploader() {
        openTiles()
        press(.right, times: 2)
        press(.select)
        waitFor("screen.zone")
        assertDiscoverFocus(startsWith: "video.")
        let video = focusedIdentifier
        longPressSelect()
        waitFor("menu.uploader", timeout: 5)
        press(.down, times: 2)
        press(.select)
        waitFor("screen.uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused(video)
    }

    func testUltraHDPage() {
        openTiles()
        press(.select)
        waitFor("screen.zone")
        waitForDiscoverText("超高清")
        assertDiscoverFocus(startsWith: "video.")
        attachScreenshot("ultra-hd")
    }

    func testVideoPodcastPage() {
        launch(tab: "zones", extra: ["-zoneSpecial", "video_podcast"])
        waitFor("screen.zone")
        waitForDiscoverText("视频播客")
        enterContent()
        assertDiscoverFocus(startsWith: "video.")
        attachScreenshot("video-podcast")
    }

    func testZonePageMovesPlaysAndMenu() {
        launch(tab: "zones", route: "zone:1005")
        waitFor("screen.zone")
        enterContent()
        let first = focusedIdentifier
        XCTAssertTrue(first.hasPrefix("video."))
        press(.right)
        assertDiscoverFocus(startsWith: "video.")
        press(.down)
        assertDiscoverFocus(startsWith: "video.")
        press(.up)
        press(.left)
        assertFocused(first)
        press(.select)
        waitFor("player")
        closePlayer()
        waitForFocus()
        assertFocused(first)
        longPressSelect()
        waitFor("menu.detail", timeout: 5)
        attachScreenshot("menu")
    }

    /// 排序 at the right of the bar: 最热 is the zone's ranking, and Down lands in it.
    func testZonePageOrder() {
        launch(tab: "zones", route: "zone:1005")
        waitFor("screen.zone")
        enterContent()
        XCTAssertEqual(discoverMenuTitle("zone.order"), "排序：推荐")
        press(.right, times: 3)
        press(.up)
        assertDiscoverMenuFocused("zone.order")
        press(.select)
        settle(1)
        attachScreenshot("order-menu")
        pickDiscoverMenuItem("最热")
        settle(1)
        XCTAssertEqual(discoverMenuTitle("zone.order"), "排序：最热")
        press(.down)
        assertDiscoverFocus(startsWith: "video.")
        XCTAssertTrue(focusedIdentifier.contains("rank-zone1005"), "Down did not land in the ranking: \(focusedIdentifier)")
        attachScreenshot("hottest")
    }

    /// A special page keeps its own order: no 排序 menu.
    func testSpecialPageHasNoOrder() {
        launch(tab: "zones", extra: ["-zoneSpecial", "hd"])
        waitFor("screen.zone")
        enterContent()
        XCTAssertFalse(element("zone.order").exists)
    }

    /// The feed goes on: pressing Down past the first page loads the next.
    func testZonePageLoadsMore() {
        launch(tab: "zones", route: "zone:1005")
        waitFor("screen.zone")
        enterContent()
        press(.down, times: 5)
        assertDiscoverFocus(startsWith: "video.")
        XCTAssertTrue(element("video.BV1mock0018z1005-18").exists || element("video.BV1mock0022z1005-22").exists,
                      "the second page did not load")
        attachScreenshot("scrolled")
    }

    func testZonePageLoading() {
        launch(tab: "zones", route: "zone:1005", extra: ["-state", "loading"])
        waitFor("screen.zone")
        // The skeleton holds focus while the page loads, so Menu still goes back.
        enterContent()
        attachScreenshot("loading")
        press(.menu)
        waitForDisappearance(of: "screen.zone")
    }

    func testZonePageEmpty() {
        launch(tab: "zones", route: "zone:1005", extra: ["-state", "empty"])
        waitFor("screen.zone")
        waitForDiscoverText("这里暂时没有视频")
        enterContent()
        XCTAssertEqual(discoverFocusedLabel, "刷新")
        attachScreenshot("empty")
    }

    func testZonePageError() {
        launch(tab: "zones", route: "zone:1005", extra: ["-state", "error"])
        waitFor("screen.zone")
        waitForDiscoverText(containing: "错误码 -500")
        enterContent()
        XCTAssertEqual(discoverFocusedLabel, "重试")
        attachScreenshot("error")
    }
}
