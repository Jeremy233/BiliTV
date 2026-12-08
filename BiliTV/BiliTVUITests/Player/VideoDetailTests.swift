import XCTest

/// The video detail page (SPEC 6.15), opened from the long-press menu or `-route video:<bvid>`.
/// BV1mock0000 is the first video of the mock 合集 去地球的尽头; BV1mock0002 has four parts.
final class VideoDetailTests: BiliTVTestCase {
    private func openDetail(_ bvid: String = "BV1mock0000", extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        launch(route: "video:\(bvid)", extra: extra)
        waitFor("screen.videoDetail", file: file, line: line)
        waitFor("videoDetail.play", file: file, line: line)
        enterContent(file: file, line: line)
    }

    /// Presses Down until something with this prefix has focus, at most `times` times.
    private func moveDown(to prefix: String, times: Int = 3, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<times where !focusedIdentifier.hasPrefix(prefix) { press(.down) }
        XCTAssertTrue(focusedIdentifier.hasPrefix(prefix), "focus is on '\(focusedIdentifier)', not on \(prefix)…", file: file, line: line)
    }

    func testDefaultFocusIsPlay() {
        openDetail()
        assertFocused("videoDetail.play")
        attachScreenshot("detail")
    }

    /// From 播放, Right walks the actions and Up reaches the uploader; Down goes to the AI summary,
    /// the 合集 (landing on the video on screen), the related videos and the comments; Back from
    /// there returns to 播放 at the top, and once more leaves the page.
    func testFocusPathsAndBack() {
        openDetail()
        press(.right)
        assertFocused("videoDetail.like")
        attachScreenshot("like-focused")
        press(.right, times: 3)
        assertFocused("videoDetail.watchLater")
        press(.left, times: 4)
        assertFocused("videoDetail.play")
        press(.up)
        assertFocused("videoDetail.uploader")
        attachScreenshot("uploader-focused")
        press(.right)
        assertFocused("videoDetail.follow")
        press(.left)
        press(.down)
        assertFocused("videoDetail.play")
        press(.down)
        assertFocused("videoDetail.summary.0")
        attachScreenshot("summary")
        moveDown(to: "videoDetail.episode.", times: 4)
        assertFocused("videoDetail.episode.BV1mock0000")
        attachScreenshot("collection")
        press(.right)
        assertFocused("videoDetail.episode.BV1mock0011")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)', not on a related video")
        attachScreenshot("related")
        moveDown(to: "videoDetail.comment.")
        attachScreenshot("comments")
        press(.menu)
        assertFocused("videoDetail.play")
        attachScreenshot("back-to-top")
        press(.menu)
        waitForDisappearance(of: "screen.videoDetail")
    }

    /// BV1mock0001 has no AI summary, 合集 or parts: the related videos come right under the top. Up
    /// from one far to the right, under no button, goes back to 播放.
    func testUpFromAVideoOnTheRightReachesPlay() {
        openDetail("BV1mock0001")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on '\(focusedIdentifier)', not on a related video")
        press(.right, times: 4)
        let far = focusedIdentifier
        XCTAssertTrue(far.hasPrefix("video."), "focus is on '\(far)', not on a related video")
        attachScreenshot("far-right")
        press(.up)
        assertFocused("videoDetail.play")
    }

    func testPlayOpensThePlayerAndComesBack() {
        openDetail()
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("videoDetail.play")
    }

    /// A section of the AI summary plays from its time; Back from the player lands on it again.
    func testSummaryPlaysFromItsTime() {
        openDetail()
        press(.down)
        assertFocused("videoDetail.summary.0")
        press(.right)
        assertFocused("videoDetail.summary.1")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("videoDetail.summary.1")
    }

    /// Another video of the 合集 plays from its row; Back from the player lands on it again.
    func testEpisodePlays() {
        openDetail()
        moveDown(to: "videoDetail.episode.", times: 5)
        press(.right)
        assertFocused("videoDetail.episode.BV1mock0011")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("videoDetail.episode.BV1mock0011")
    }

    /// The description shows three lines; Select shows all of it (SPEC 6.15), and Back closes it.
    func testDescriptionOpensWhole() {
        openDetail()
        press(.up, times: 2)
        assertFocused("videoDetail.description")
        press(.select)
        waitFor("videoDetail.descriptionSheet")
        attachScreenshot("description")
        press(.menu)
        waitForDisappearance(of: "videoDetail.descriptionSheet")
        assertFocused("videoDetail.description")
    }

    func testUploaderOpensAndFocusReturns() {
        openDetail()
        press(.up)
        assertFocused("videoDetail.uploader")
        press(.select)
        waitFor("screen.uploader")
        attachScreenshot("uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused("videoDetail.uploader")
    }

    func testFollowTheUploader() {
        openDetail()
        press(.up)
        press(.right)
        assertFocused("videoDetail.follow")
        XCTAssertEqual(focusedElement.label, "关注")
        press(.select)
        waitFor("toast", timeout: 3)
        settle()
        assertFocused("videoDetail.follow")
        XCTAssertEqual(focusedElement.label, "已关注")
        attachScreenshot("followed")
    }

    /// Holding Select on 点赞 offers 一键三连; it lights 点赞, 投币 and 收藏.
    func testTripleFromTheLikeButton() {
        openDetail()
        press(.right)
        assertFocused("videoDetail.like")
        longPressSelect()
        waitFor("videoDetail.triple", timeout: 5)
        attachScreenshot("triple-menu")
        press(.select)
        waitFor("toast", timeout: 3)
        settle()
        XCTAssertTrue(element("videoDetail.favorite").label.contains("已收藏"), "收藏 says '\(element("videoDetail.favorite").label)'")
        attachScreenshot("tripled")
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

    /// 设置 › 播放 › 选择视频后 set to 进入详情页: a video selected in a row opens its detail page, and
    /// 播放 there plays it; Back from the player comes back to 播放. 继续观看 still resumes at once.
    func testSelectingAVideoCanOpenItsDetailPage() {
        launch(extra: ["-settings.videoOpening", "detail"])
        waitFor("home.hero")
        enterContent()
        press(.down)
        let card = focusedIdentifier
        XCTAssertTrue(card.contains("follow"), "focus is on \(card), not in 关注更新")
        press(.select)
        waitFor("screen.videoDetail")
        waitFor("videoDetail.play")
        XCTAssertFalse(element("player").exists, "the video played instead of opening its page")
        settle(1)
        assertFocused("videoDetail.play")
        attachScreenshot("detail-from-a-row")
        press(.select)
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 30)
        closePlayer()
        assertFocusArrives(on: "videoDetail.play")
        press(.menu)
        waitForDisappearance(of: "screen.videoDetail")
        assertFocusArrives(on: card)
        // 继续观看 resumes without the page.
        press(.up)
        press(.select)
        waitFor("player")
        XCTAssertFalse(element("screen.videoDetail").exists, "继续观看 opened a detail page")
    }

    func testMultiPartVideoShowsParts() {
        openDetail("BV1mock0002")
        press(.down)
        assertFocused("videoDetail.episode.BV1mock0002#1")
        attachScreenshot("parts")
    }

    func testSignedOut() {
        openDetail(extra: ["-loggedOut"])
        assertFocused("videoDetail.play")
        moveDown(to: "videoDetail.comment.", times: 5)
        attachScreenshot("signed-out-comments")
        press(.menu)
        assertFocused("videoDetail.play")
        press(.right)
        press(.select)
        waitFor("screen.login")
    }

    /// Frames straight after the page opens, after Down into the rows and after Back to the top, to
    /// look for anything that blinks, pops or jumps (SPEC 3.5).
    func testMotionFrames() {
        launch(route: "video:BV1mock0000")
        burst("open", count: 6)
        waitFor("videoDetail.play")
        enterContent()
        settle(2)
        remote.press(.down)
        burst("down", count: 4)
        settle(2)
        remote.press(.menu)
        burst("back", count: 4)
    }

    private func burst(_ name: String, count: Int) {
        for frame in 0..<count { attachScreenshot("\(name)-\(frame)") }
    }

    func testLoadingAndError() {
        launch(route: "video:BV1mock0000", extra: ["-state", "error"])
        waitFor("screen.videoDetail")
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "the error state has no 重试")
        enterContent()
        XCTAssertTrue(retry.hasFocus, "focus is on '\(focusedIdentifier)', not on 重试")
        attachScreenshot("error")
        launch(route: "video:BV1mock0000", extra: ["-state", "loading"])
        waitFor("screen.videoDetail")
        settle(1.5)
        attachScreenshot("loading")
    }
}
