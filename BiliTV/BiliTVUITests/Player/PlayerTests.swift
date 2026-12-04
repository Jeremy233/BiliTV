import XCTest

/// The player with mock data: the system player's controls, the info tabs, the triple, the sheets,
/// the end of a video, episodes, and the error states. Mock playback streams Apple's public HLS
/// sample (98 s), so these tests need the network.
final class PlayerTests: BiliTVTestCase {
    /// Plays a video and waits for its first frame.
    @discardableResult
    private func play(_ route: String = "play:BV1mock0000", extra: [String] = []) -> XCUIApplication {
        let app = launch(route: route, extra: extra)
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 30)
        settle(2)
        return app
    }

    /// The player's own elements: the home screen behind it has lockups with the same titles, and
    /// durations that look like the transport bar's clock.
    private var player: XCUIElement { element("player") }

    /// The transport bar's elapsed time ("00:24"). It is in the element tree only while the bar shows.
    private var barClock: XCUIElement {
        player.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^\d{2}:\d{2}$"#)).firstMatch
    }

    /// The system shows the transport bar when playback starts and hides it a few seconds later;
    /// contextual actions (从头播放, 跳过片头) show only once it is gone.
    private func waitForTheBarToHide(file: StaticString = #filePath, line: UInt = #line) {
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: barClock)
        XCTAssertEqual(XCTWaiter().wait(for: [hidden], timeout: 15), .completed, "the transport bar did not hide", file: file, line: line)
        settle(1)
    }

    /// Shows the transport bar, goes down to the info tabs, and moves right until the tab showing
    /// `marker` is open. The system's 章节 tab comes before the app's own.
    private func openInfoTab(showing marker: String, file: StaticString = #filePath, line: UInt = #line) {
        press(.up)
        press(.down)
        press(.down)
        settle(1.5)
        for _ in 0..<7 where !element(marker).exists {
            press(.right)
            settle(1.2)
        }
        XCTAssertTrue(element(marker).exists, "the tab with \(marker) did not open", file: file, line: line)
    }

    func testPlaysWithTheControlBarAndFormatTag() {
        play()
        press(.up)
        settle(1)
        XCTAssertTrue(player.staticTexts["杜比视界 · 4K · 60 帧"].exists, "the format tag is missing")
        XCTAssertTrue(player.staticTexts["在世界尽头的火山岛住七天"].exists, "the title is missing from the transport bar")
        XCTAssertTrue(player.staticTexts["去地球的尽头 · 第 1 集"].exists, "the 合集 subtitle is missing")
        attachScreenshot("control-bar")
    }

    /// The system's 章节 tab comes first when the video has chapters; the 高能 moments are its second group.
    func testChaptersTab() {
        play()
        press(.up)
        press(.down)
        press(.down)
        settle(2)
        XCTAssertTrue(app.staticTexts["火山口的清晨"].exists, "the chapters are missing")
        attachScreenshot("chapters")
    }

    func testSubtitlesMoveUpWithTheControlBar() {
        play(extra: ["-subtitles", "on"])
        settle(3)
        attachScreenshot("subtitles")
        press(.up)
        settle(1.2)
        attachScreenshot("subtitles-with-bar")
    }

    func testDanmakuMenu() {
        play()
        press(.up)
        settle(1)
        press(.select)
        settle(1.5)
        XCTAssertTrue(app.buttons["显示弹幕"].exists || app.staticTexts["显示弹幕"].exists, "the danmaku menu did not open")
        attachScreenshot("danmaku-menu")
        press(.menu)
    }

    func testIntroTabAndTripleRing() {
        play()
        openInfoTab(showing: "player.like")
        attachScreenshot("intro")
        press(.down)
        assertFocused("player.like")
        attachScreenshot("intro-like-focused")
        // Hold Select on 点赞: the ring runs around 点赞, 投币 and 收藏; a frame half-way through.
        var midway: XCUIScreenshot?
        let shot = expectation(description: "midway screenshot")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.85) {
            midway = XCUIScreen.main.screenshot()
            shot.fulfill()
        }
        remote.press(.select, forDuration: 1.9)
        wait(for: [shot], timeout: 5)
        if let midway {
            let attachment = XCTAttachment(screenshot: midway)
            attachment.name = "triple-ring-midway"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        waitFor("toast", timeout: 4)
        XCTAssertTrue(app.staticTexts["三连成功"].exists, "the triple did not land")
        attachScreenshot("triple-done")
        assertFocused("player.like")
    }

    func testFavouriteFolderPicker() {
        play()
        openInfoTab(showing: "player.like")
        press(.down)
        press(.right, times: 2)
        assertFocused("player.favorite")
        press(.select)
        waitFor("favorite.sheet", timeout: 6)
        settle(1)
        attachScreenshot("favourite-picker")
        press(.select)          // tick the first folder
        settle(0.5)
        attachScreenshot("favourite-picked")
        press(.menu)
        waitForDisappearance(of: "favorite.sheet")
        assertFocused("player.favorite")
    }

    func testEpisodesTabStartsOnTheCurrentVideo() {
        play()
        openInfoTab(showing: "player.episode.BV1mock0000")
        press(.down)
        assertFocused("player.episode.BV1mock0000")
        attachScreenshot("episodes")
        press(.right)
        assertFocused("player.episode.BV1mock0011")
        press(.left)
        assertFocused("player.episode.BV1mock0000")
    }

    func testRelatedTab() {
        play()
        // (The home screen behind the player has lockups with the same ids, so look for the row.)
        openInfoTab(showing: "player.related")
        press(.down)
        assertFocused("video.BV1mock0001")
        attachScreenshot("related")
    }

    func testCommentsTabAndADetail() {
        play()
        openInfoTab(showing: "player.comments.hot")
        attachScreenshot("comments")
        press(.down)
        settle(1)
        XCTAssertTrue(focusedIdentifier.hasPrefix("player.comment"), "focus is on \(focusedIdentifier)")
        press(.down)
        let comment = focusedIdentifier
        XCTAssertTrue(comment.hasPrefix("player.comment."), "focus is on \(comment), not on a comment")
        attachScreenshot("comments-focused")
        press(.select)
        waitFor("comment.detail", timeout: 6)
        settle(1.5)
        attachScreenshot("comment-detail")
        press(.menu)
        waitForDisappearance(of: "comment.detail")
    }

    /// The AI 总结 tab's title in the info panel's tab row.
    private var summaryTabs: XCUIElementQuery {
        player.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "AI 总结"))
    }

    func testSummaryTab() {
        play()
        openInfoTab(showing: "player.summary")
        XCTAssertGreaterThan(summaryTabs.count, 0, "the tab row has no AI 总结")
        attachScreenshot("summary")
    }

    func testNextUpCardThenFinished() {
        play(extra: ["-playerSeek", "end"])
        waitFor("player.nextUp", timeout: 25)
        settle(1.5)
        attachScreenshot("next-up")
        press(.menu)
        waitFor("player.finished", timeout: 6)
        settle(1)
        attachScreenshot("finished")
        assertFocused("player.replay")
        press(.select)
        waitForDisappearance(of: "player.finished")
    }

    func testNextUpPlaysTheNextVideo() {
        play(extra: ["-playerSeek", "end"])
        waitFor("player.nextUp", timeout: 25)
        press(.select)
        waitForDisappearance(of: "player.nextUp")
        waitForDisappearance(of: "player.loading", timeout: 30)
        press(.up)
        settle(1)
        XCTAssertTrue(app.staticTexts["去地球的尽头 · 第 2 集"].exists, "the next video of the 合集 did not start")
        attachScreenshot("next-playing")
    }

    /// A "播放全部" list handed in with the request comes before the 合集's next video.
    func testQueueComesBeforeTheCollection() {
        play(extra: ["-playerSeek", "end", "-playerQueue", "BV1mock0003"])
        let card = waitFor("player.nextUp", timeout: 25)
        XCTAssertTrue(card.label.contains("把一碗面拆开讲"), "the card offers \(card.label)")
        attachScreenshot("next-up-queue")
        press(.select)
        waitForDisappearance(of: "player.nextUp")
        waitForDisappearance(of: "player.loading", timeout: 30)
        press(.up)
        settle(1)
        XCTAssertTrue(player.staticTexts["把一碗面拆开讲：汤头、碱水和火候"].exists, "the list's first video did not start")
    }

    /// The elapsed time the transport bar shows ("00:24"), in seconds.
    private func elapsedSeconds() -> Int? {
        let clock = barClock
        guard clock.exists else { return nil }
        let parts = clock.label.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    // Contextual actions (从头播放, 跳过片头) are drawn by the system and are not in the element
    // tree: these tests look at them in screenshots and check what Select on them does.

    func testResumeOffersRestart() {
        play(extra: ["-playerStart", "40"])
        waitForTheBarToHide()
        attachScreenshot("resume-restart")
        press(.select)              // the action has focus while it shows
        settle(1.5)
        press(.up)
        settle(1)
        let elapsed = elapsedSeconds()
        XCTAssertNotNil(elapsed, "no elapsed time on the transport bar")
        XCTAssertLessThan(elapsed ?? 99, 15, "从头播放 did not go back to the start")
        attachScreenshot("restarted")
    }

    func testEpisodeSkipsIntro() {
        play("play:ep90001")
        waitForTheBarToHide()
        attachScreenshot("episode-skip-intro")
        press(.select)
        settle(1.5)
        press(.up)
        settle(1)
        XCTAssertTrue(player.staticTexts["星海旅人 第二季"].exists, "the season title is missing from the transport bar")
        XCTAssertTrue(player.staticTexts["第1话 启航"].exists, "the episode is missing from the transport bar")
        let elapsed = elapsedSeconds()
        XCTAssertNotNil(elapsed, "no elapsed time on the transport bar")
        XCTAssertGreaterThanOrEqual(elapsed ?? 0, 20, "跳过片头 did not skip to the end of the intro")
        attachScreenshot("episode-bar")
        // An episode has no chapters, so the panel opens on the app's 简介, then 选集.
        press(.down)
        press(.down)
        settle(1.5)
        XCTAssertTrue(element("player.follow").exists, "the episode's 简介 did not open")
        attachScreenshot("episode-intro")
        press(.right)
        settle(1.5)
        XCTAssertTrue(element("player.episode.ep90001").exists, "the season's episodes are missing")
        attachScreenshot("episode-list")
    }

    /// Logged out, the video plays; 点赞 asks for the QR login inside the player, and the comments end
    /// with the note that the rest needs login. There is no AI 总结 tab.
    func testLoggedOut() {
        play(extra: ["-loggedOut"])
        openInfoTab(showing: "player.comments.hot")
        settle(1)
        XCTAssertTrue(app.staticTexts["扫码登录后查看全部评论"].exists, "the login note is missing under the comments")
        attachScreenshot("comments-logged-out")
        XCTAssertEqual(summaryTabs.count, 0, "AI 总结 shows while logged out")
        for _ in 0..<5 where !element("player.like").exists { press(.left); settle(1.2) }
        press(.down)
        assertFocused("player.like")
        press(.select)
        waitFor("screen.login", timeout: 8)
        attachScreenshot("login-in-player")
        press(.menu)
        waitForDisappearance(of: "screen.login")
    }

    func testEpisodeThatCannotPlayHere() {
        launch(route: "play:ep90021")
        waitFor("player.problem", timeout: 20)
        settle(1)
        attachScreenshot("episode-unavailable")
        assertFocused("player.close")
        press(.select)
        waitForDisappearance(of: "player")
    }

    func testErrorStateAndRetry() {
        launch(route: "play:BV1mock0000", extra: ["-playerFail"])
        waitFor("player.retry", timeout: 20)
        settle(1)
        attachScreenshot("error")
        assertFocused("player.retry")
        press(.select)
        waitForDisappearance(of: "player.retry")
        waitForDisappearance(of: "player.loading", timeout: 30)
        attachScreenshot("retried")
    }
}
