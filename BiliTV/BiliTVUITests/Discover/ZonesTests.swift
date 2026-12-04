import XCTest

/// 分区 (SPEC 6.4): the tiles, a zone's feed and the 超高清 and 视频播客 pages.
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
