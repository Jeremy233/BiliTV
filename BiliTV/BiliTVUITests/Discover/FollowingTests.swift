import XCTest

/// 动态 (SPEC 6.2) with the mock account: the control bar, the row of people (three streamers live,
/// then four uploaders with something new, then the rest), the three segments, the feed and its
/// states. In the mock feed of 全部 every fifth item from the third is an episode update.
final class FollowingTests: BiliTVTestCase {
    private let firstPerson = "live.7000"
    private let newest = "video.BV1mock0005dynall5"

    private func open(_ extra: [String] = []) {
        launch(tab: "following", extra: extra)
        waitFor("screen.following")
        enterContent()
    }

    /// Down from the row of people: the newest item of the feed.
    private func enterFeed(file: StaticString = #filePath, line: UInt = #line) {
        press(.down)
        assertFocused(newest, file: file, line: line)
    }

    /// Focus starts on the first person of the row, under the control bar: the page opens at its top.
    func testFocusStartsOnTheFirstPerson() {
        open()
        assertFocused(firstPerson)
        attachScreenshot("default")
    }

    /// Along the row: the live first, then who posted something new. Down reaches the feed, Up the
    /// control bar; Left from the first column opens the sidebar.
    func testMovesFromTheFirstItem() {
        open()
        press(.right, times: 3)
        assertFocused("user.101")
        attachScreenshot("uploader-with-update")
        press(.left, times: 3)
        assertFocused(firstPerson)
        enterFeed()
        press(.right)
        assertDiscoverFocus(startsWith: "video.")
        press(.right)
        assertDiscoverFocus(startsWith: "episode.")
        press(.left, times: 2)
        assertFocused(newest)
        press(.down)
        assertDiscoverFocus(startsWith: "video.")
        press(.up)
        assertFocused(newest)
        press(.up)
        assertDiscoverFocus(startsWith: "live.")
        press(.up)
        assertDiscoverSegment("全部")
        // The picker keeps Left to itself; the first column opens the sidebar.
        press(.down)
        assertDiscoverFocus(startsWith: "live.")
        openSidebar()
        assertFocused("tab.following")
    }

    func testSelectPlaysAndFocusComesBack() {
        open()
        enterFeed()
        press(.select)
        waitFor("player")
        closePlayer()
        waitForFocus()
        assertFocused(newest)
    }

    func testPlayPausePlaysTheFocusedVideo() {
        open()
        enterFeed()
        press(.playPause)
        waitFor("player")
        closePlayer()
        waitForFocus()
        assertFocused(newest)
    }

    /// SPEC 4: further down the page, Back first goes to the first item at the top; from there it
    /// opens the sidebar.
    func testBackGoesToTheTopFirst() {
        open()
        enterFeed()
        press(.down, times: 2)
        assertDiscoverFocus(startsWith: "video.")
        press(.menu)
        assertFocused(firstPerson)
        attachScreenshot("back-to-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back at the top does not open the sidebar")
    }

    /// Moving along the picker switches everything under the bar: 视频 is the feed of videos alone,
    /// 追番追剧 the episodes alone.
    func testSegmentsSwitchTheFeed() {
        open()
        press(.up)
        assertDiscoverSegment("全部")
        press(.right)
        assertDiscoverSegment("视频")
        settle(1)
        XCTAssertFalse(element(firstPerson).exists, "the row of people stays under 视频")
        press(.down)
        assertFocused("video.BV1mock0005dynvideo5")
        attachScreenshot("videos")
        press(.up)
        press(.right)
        assertDiscoverSegment("追番追剧")
        settle(1)
        press(.down)
        assertFocused("episode.800000")
        attachScreenshot("episodes")
        press(.select)
        waitFor("player")
        closePlayer()
        waitForFocus()
        assertFocused("episode.800000")
    }

    /// Each segment keeps where focus was: back in 全部, Down lands on the item focus left from,
    /// not on the item nearest the picker.
    func testSegmentKeepsItsPlace() {
        open()
        press(.right)
        let left = focusedIdentifier
        XCTAssertEqual(left, "live.7001")
        press(.up)
        assertDiscoverSegment("全部")
        press(.right)
        assertDiscoverSegment("视频")
        settle(1)
        press(.left)
        assertDiscoverSegment("全部")
        settle(1)
        press(.down)
        assertFocused(left)
    }

    func testLongPressMenuOfAVideo() {
        open()
        enterFeed()
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        waitFor("menu.uploader")
        attachScreenshot("menu")
        press(.select)
        waitFor("toast", timeout: 3)
        assertFocused(newest)
    }

    /// An episode update plays the episode; its menu opens the season.
    func testEpisodeUpdate() {
        open()
        enterFeed()
        press(.right, times: 2)
        assertDiscoverFocus(startsWith: "episode.")
        let episode = focusedIdentifier
        attachScreenshot("episode")
        longPressSelect()
        waitFor("menu.season", timeout: 5)
        press(.select)
        waitFor("screen.season")
        press(.menu)
        waitForDisappearance(of: "screen.season")
        settle()
        assertFocused(episode)
    }

    func testUploaderOpensTheUploader() {
        open()
        press(.right, times: 3)
        assertFocused("user.101")
        press(.select)
        waitFor("screen.uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused("user.101")
    }

    func testLiveOpensTheRoom() {
        open()
        assertFocused(firstPerson)
        press(.select)
        waitFor("player")
        attachScreenshot("live-room")
        closePlayer()
        waitForFocus()
        assertFocused(firstPerson)
    }

    /// 关注列表 sits at the right of the control bar: Up from the right of the page reaches it.
    func testFollowingListButton() {
        open()
        enterFeed()
        press(.right, times: 3)
        press(.up, times: 2)
        assertFocused("following.list")
        press(.select)
        waitFor("screen.followingList")
        press(.menu)
        waitForDisappearance(of: "screen.followingList")
        settle()
        assertFocused("following.list")
    }

    func testSignedOut() {
        open(["-loggedOut"])
        waitForDiscoverText("需要登录")
        XCTAssertEqual(discoverFocusedLabel, "扫码登录")
        attachScreenshot("signed-out")
        press(.select)
        waitFor("screen.login")
    }

    /// Loading: still skeletons, and the picker to hold focus.
    func testLoadingState() {
        launch(tab: "following", extra: ["-state", "loading"])
        waitFor("screen.following")
        enterContent()
        assertDiscoverSegment("全部")
        attachScreenshot("loading")
    }

    func testEmptyState() {
        open(["-state", "empty"])
        waitForDiscoverText("关注的 UP 主还没有新动态")
        attachScreenshot("empty")
        XCTAssertTrue(element("following.list").exists, "the following list stays reachable")
    }

    /// The failure says why, with its code, and offers 重试.
    func testErrorState() {
        open(["-state", "error"])
        waitForDiscoverText(containing: "错误码 -500")
        XCTAssertTrue(app.buttons["重试"].exists)
        attachScreenshot("error")
    }
}
