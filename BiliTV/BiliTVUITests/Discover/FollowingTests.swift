import XCTest

/// 动态 (SPEC 6.2) with the mock account: the uploader and live rows, the three segments, the feed
/// and its states. In the mock feed of 全部 every fifth item from the third is an episode update.
final class FollowingTests: BiliTVTestCase {
    private let newest = "video.BV1mock0005dynall5"

    private func open(_ extra: [String] = []) {
        launch(tab: "following", extra: extra)
        waitFor("screen.following")
        enterContent()
    }

    /// The newest item has focus: one press plays it.
    func testFocusStartsOnTheNewestVideo() {
        open()
        assertFocused(newest)
        attachScreenshot("default")
    }

    /// Right and Down stay in the feed; Up climbs to the picker, the live row, the uploader row and
    /// the 关注列表 button; Left from the first column opens the sidebar.
    func testMovesFromTheFirstItem() {
        open()
        press(.right)
        assertFocus(startsWith: "video.")
        press(.right)
        assertFocus(startsWith: "episode.")
        press(.left, times: 2)
        assertFocused(newest)
        press(.down)
        assertFocus(startsWith: "video.")
        press(.up)
        assertFocused(newest)
        press(.up)
        assertSegmentFocused("全部")
        press(.up)
        assertFocus(startsWith: "live.")
        attachScreenshot("live-row")
        press(.up)
        assertFocus(startsWith: "user.")
        attachScreenshot("uploader-row")
        press(.up)
        assertFocused("following.list")
        press(.down)
        assertFocus(startsWith: "user.")
        openSidebar()
        assertFocused("tab.following")
    }

    func testSelectPlaysAndFocusComesBack() {
        open()
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(newest)
    }

    func testPlayPausePlaysTheFocusedVideo() {
        open()
        press(.playPause)
        waitFor("player")
        closePlayer()
        assertFocused(newest)
    }

    /// Moving along the picker switches the feed: 视频 has only videos, 追番追剧 only episodes.
    func testSegmentsSwitchTheFeed() {
        open()
        press(.up)
        assertSegmentFocused("全部")
        press(.right)
        assertSegmentFocused("视频")
        settle(1)
        press(.down)
        assertFocused("video.BV1mock0005dynvideo5")
        attachScreenshot("videos")
        press(.up)
        press(.right)
        assertSegmentFocused("追番追剧")
        settle(1)
        press(.down)
        assertFocused("episode.800000")
        attachScreenshot("episodes")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("episode.800000")
    }

    /// Each segment keeps where focus was: back in 全部, Down lands on the item focus left from,
    /// not on the item nearest the picker.
    func testSegmentKeepsItsPlace() {
        open()
        press(.down)
        press(.right)
        press(.up)
        let left = focusedIdentifier
        XCTAssertEqual(left, "video.BV1mock0006dynall6")
        press(.up)
        assertSegmentFocused("全部")
        press(.right)
        assertSegmentFocused("视频")
        settle(1)
        press(.left)
        assertSegmentFocused("全部")
        settle(1)
        press(.down)
        assertFocused(left)
    }

    func testLongPressMenuOfAVideo() {
        open()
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
        press(.right, times: 2)
        assertFocus(startsWith: "episode.")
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

    func testUploaderRowOpensTheUploader() {
        open()
        press(.up, times: 3)
        assertFocus(startsWith: "user.")
        let uploader = focusedIdentifier
        press(.select)
        waitFor("screen.uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused(uploader)
    }

    func testLiveRowOpensTheRoom() {
        open()
        press(.up, times: 2)
        assertFocus(startsWith: "live.")
        let room = focusedIdentifier
        press(.select)
        waitFor("player")
        attachScreenshot("live-room")
        closePlayer()
        assertFocused(room)
    }

    func testFollowingListButton() {
        open()
        press(.up, times: 4)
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
        waitForText("登录后查看动态")
        XCTAssertEqual(focusedLabel, "扫码登录")
        attachScreenshot("signed-out")
        press(.select)
        waitFor("screen.login")
    }

    /// Loading: skeletons, and the picker to hold focus.
    func testLoadingState() {
        launch(tab: "following", extra: ["-state", "loading"])
        waitFor("screen.following")
        settle(2)
        attachScreenshot("loading")
        enterContent()
        assertSegmentFocused("全部")
    }

    func testEmptyState() {
        open(["-state", "empty"])
        waitForText("关注的 UP 主还没有新动态")
        attachScreenshot("empty")
        XCTAssertTrue(element("following.list").exists, "the following list stays reachable")
    }

    /// The failure says why, with its code, and offers 重试.
    func testErrorState() {
        open(["-state", "error"])
        waitForText(containing: "错误码 -500")
        XCTAssertTrue(app.buttons["重试"].exists)
        attachScreenshot("error")
    }
}
