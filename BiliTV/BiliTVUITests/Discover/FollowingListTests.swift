import XCTest

/// 关注列表 (SPEC 6.11): six avatars to a row, paged, each opening the uploader. Opened here with
/// `-followingList`, which pushes it from 动态.
final class FollowingListTests: BiliTVTestCase {
    private func open(_ extra: [String] = []) {
        launch(tab: "following", extra: ["-followingList"] + extra)
        waitFor("screen.followingList")
    }

    func testFocusStartsOnTheFirstAccount() {
        open()
        enterContent()
        assertFocused("user.101")
        waitForDiscoverText("共 128 位")
        attachScreenshot("default")
    }

    func testMovesAndOpensTheUploader() {
        open()
        enterContent()
        press(.right)
        assertFocused("user.102")
        press(.down)
        assertFocused("user.108")
        press(.left)
        assertFocused("user.107")
        press(.select)
        waitFor("screen.uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused("user.107")
        press(.up)
        assertFocused("user.101")
    }

    /// Fifty accounts a page: going down the rows loads the next page.
    func testLoadsTheNextPage() {
        open()
        enterContent()
        press(.down, times: 9)
        assertDiscoverFocus(startsWith: "user.")
        XCTAssertTrue(element("user.1055").waitForExistence(timeout: 5), "the second page did not load")
        attachScreenshot("page-2")
    }

    /// A push from a pushed screen, the way the user gets there: 动态, the 关注列表 button at the
    /// right of its control bar, an account, the uploader's page; Menu twice comes back to the button.
    func testOpensAnUploaderFromTheListPushedByFollowing() {
        launch(tab: "following")
        waitFor("screen.following")
        enterContent()
        press(.down)
        press(.right, times: 3)
        press(.up, times: 2)
        assertFocused("following.list")
        press(.select)
        waitFor("screen.followingList")
        assertFocused("user.101")
        press(.right)
        press(.select)
        waitFor("screen.uploader")
        attachScreenshot("uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused("user.102")
        press(.menu)
        waitForDisappearance(of: "screen.followingList")
        settle()
        assertFocused("following.list")
    }

    /// Menu goes back to 动态, to the button that opened the list.
    func testMenuGoesBack() {
        open()
        enterContent()
        press(.menu)
        waitForDisappearance(of: "screen.followingList")
        waitFor("screen.following")
    }

    func testSignedOut() {
        open(["-loggedOut"])
        waitForDiscoverText("需要登录")
        enterContent()
        XCTAssertEqual(discoverFocusedLabel, "扫码登录")
        attachScreenshot("signed-out")
    }

    func testLoading() {
        open(["-state", "loading"])
        settle(2)
        attachScreenshot("loading")
    }

    func testEmpty() {
        open(["-state", "empty"])
        waitForDiscoverText("还没有关注任何人")
        enterContent()
        XCTAssertEqual(discoverFocusedLabel, "刷新")
        attachScreenshot("empty")
    }

    func testError() {
        open(["-state", "error"])
        waitForDiscoverText(containing: "错误码 -500")
        enterContent()
        XCTAssertEqual(discoverFocusedLabel, "重试")
        attachScreenshot("error")
    }
}
