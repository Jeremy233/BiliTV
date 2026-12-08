import XCTest

/// The player with mock data (SPEC 6.14): the poster, the three transport items, the info tabs, the
/// triple, the sheets, the end of a video, episodes, the error states, and where Back and focus go.
/// Mock playback streams Apple's public HLS sample (98 s), so these tests need the network.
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

    /// A text of the player that starts with `prefix`: the title area's subtitle ends with the picture.
    private func text(startingWith prefix: String) -> XCUIElement {
        player.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// The system shows the transport bar when playback starts and hides it a few seconds later;
    /// contextual actions (从头播放, 跳过片头, 下一集) show only once it is gone.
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
        // When the bar was already up, the second Down went on into the first tab's content (the
        // system's tab row itself does not report focus).
        let tabs = ["章节", "简介", "选集", "推荐", "评论"]
        for _ in 0..<2 where !element(marker).exists && focusedElement.exists && !tabs.contains(focusedElement.label) { press(.up) }
        for _ in 0..<6 where !element(marker).exists {
            press(.right)
            settle(1.2)
        }
        guard !element(marker).exists else { return }
        attachScreenshot("no-\(marker)")
        let focused = focusedElement
        XCTFail("the tab with \(marker) did not open; focus is on \(focusedIdentifier) \(focused.exists ? focused.label : "")",
                file: file, line: line)
    }

    /// From 简介's tab row down to 点赞: the uploader's row comes first.
    private func downToActions(file: StaticString = #filePath, line: UInt = #line) {
        press(.down)
        assertFocused("player.uploader", file: file, line: line)
        press(.down)
        assertFocused("player.like", file: file, line: line)
    }

    /// Shows the transport bar and moves right along its items until the one called `title` has focus.
    private func focusTransportItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        press(.up)
        settle(1)
        for _ in 0..<4 where !focusedElement.label.contains(title) { press(.right) }
        XCTAssertTrue(focusedElement.label.contains(title), "focus is on \(focusedElement.label), not on \(title)", file: file, line: line)
    }

    // MARK: - The way in

    /// The poster (SPEC 3.5): the cover a little darkened, the title where the transport bar will
    /// show it; "正在加载" joins it when loading takes a while. Then the picture fades in.
    func testThePosterWhileLoading() {
        launch(route: "play:BV1mock0000", extra: ["-playerDelay", "8"])
        let poster = waitFor("player.loading", timeout: 10)
        XCTAssertTrue(poster.staticTexts["在世界尽头的火山岛住七天"].waitForExistence(timeout: 6), "the poster has no title")
        settle(0.5)
        attachScreenshot("poster")
        XCTAssertTrue(poster.staticTexts["正在加载"].waitForExistence(timeout: 6), "the poster does not say it is loading")
        settle(0.5)
        attachScreenshot("poster-waiting")
        waitForDisappearance(of: "player.loading", timeout: 40)
        settle(1)
        attachScreenshot("first-frame")
    }

    // MARK: - Transport bar

    /// Three labelled items (SPEC 6.14): 弹幕, the quality playing, 更多; the title area's subtitle
    /// ends with the picture.
    func testPlaysWithTheControlBar() {
        play()
        press(.up)
        settle(1)
        XCTAssertTrue(player.staticTexts["在世界尽头的火山岛住七天"].exists, "the title is missing from the transport bar")
        XCTAssertTrue(text(startingWith: "去地球的尽头 · 第 1 集 · 4K 60 · 杜比视界").exists, "the subtitle with the picture is missing")
        attachScreenshot("control-bar")
        focusTransportItem("弹幕")
        press(.right)
        XCTAssertTrue(focusedElement.label.contains("杜比视界"), "the second item is \(focusedElement.label), not the quality playing")
        press(.right)
        XCTAssertTrue(focusedElement.label.contains("更多"), "the third item is \(focusedElement.label), not 更多")
        attachScreenshot("control-bar-more")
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

    /// The danmaku on screen, as the debug build says: count, and whether they can be seen. Faded
    /// out, the view is not in the element tree at all.
    private var danmaku: (count: Int, shown: Bool) {
        let view = element("player.danmakuView")
        guard view.exists else { return (0, false) }
        let parts = (view.value as? String ?? "").split(separator: " ")
        return (Int(parts.first ?? "") ?? 0, parts.last == "shown")
    }

    /// A subtitle line coming or going leaves the danmaku where they are. The mock subtitles change
    /// every five seconds with a gap between lines; each change used to take every comment off the
    /// screen at once.
    func testSubtitleLinesLeaveTheDanmakuOnScreen() {
        play(extra: ["-danmaku", "on", "-subtitles", "on"])
        let deadline = Date().addingTimeInterval(20)
        while danmaku.count < 5, Date() < deadline { settle(0.5) }
        XCTAssertGreaterThanOrEqual(danmaku.count, 5, "the danmaku did not come")
        var counts: [Int] = []
        let end = Date().addingTimeInterval(12)
        while Date() < end {
            counts.append(danmaku.count)
            settle(0.3)
        }
        XCTAssertGreaterThanOrEqual(counts.min() ?? 0, 3, "the danmaku went off the screen as the subtitles changed: \(counts)")
        attachScreenshot("danmaku-with-subtitles")
    }

    /// Danmaku step back while an info tab is open, also after moving along the tab row, and come
    /// back when the panel closes, each time.
    func testDanmakuComeBackAfterTheInfoTabs() {
        play(extra: ["-danmaku", "on"])
        XCTAssertTrue(danmaku.shown, "the danmaku are hidden before any tab opened")
        for round in 1...2 {
            openInfoTab(showing: "player.like")
            settle(1)
            XCTAssertFalse(danmaku.shown, "round \(round): the danmaku show over an open tab")
            press(.up)
            for button in [XCUIRemote.Button.right, .left, .right, .left] { press(button); settle(0.8) }
            // Back until the panel has closed (from the tab row it can take two), and no further:
            // one more closes the player.
            for _ in 0..<3 where element("player.like").exists { press(.menu); settle(1.2) }
            XCTAssertFalse(element("player.like").exists, "round \(round): the panel did not close")
            XCTAssertTrue(player.exists, "round \(round): Back closed the player, not the panel")
            // Closed from the tab row, the system never tells the tab it went: the danmaku come back
            // with the control bar going at the latest.
            waitForTheBarToHide()
            attachScreenshot("round-\(round)-closed")
            XCTAssertTrue(danmaku.shown, "round \(round): the danmaku stayed hidden after the panel closed")
        }
    }

    /// 弹幕 is a switch: one press turns danmaku off, the next on again; the item shows which.
    func testDanmakuMenu() {
        play(extra: ["-danmaku", "on"])
        attachScreenshot("danmaku")
        focusTransportItem("弹幕")
        XCTAssertEqual(focusedElement.label, "弹幕：开")
        press(.select)
        settle(1.5)
        XCTAssertEqual(focusedElement.label, "弹幕：关", "the switch did not turn danmaku off")
        attachScreenshot("danmaku-off")
        press(.select)
        settle(1)
        XCTAssertEqual(focusedElement.label, "弹幕：开", "the switch did not turn danmaku on again")
    }

    /// 画质 is titled with the quality playing and lists the others with a tick on it.
    func testQualityMenu() {
        play()
        focusTransportItem("杜比视界")
        press(.select)
        settle(1.5)
        XCTAssertTrue(app.staticTexts["1080P 60帧"].waitForExistence(timeout: 5), "the quality menu did not open")
        attachScreenshot("quality-menu")
        press(.menu)
    }

    /// 更多 holds, in order, 倍速, 字幕, 播放方式, 弹幕设置, 空降助手, 人像防挡, 统计信息; 倍速 changes the speed.
    /// 更多 opens the app's list over the picture. A choice in 倍速 applies and comes back to the
    /// list with focus on 倍速; 弹幕设置 is a list of its own, and a choice there comes back to it;
    /// Back goes up one level at a time, from the list closes the panel, and the player plays on.
    func testMoreMenu() {
        play()
        focusTransportItem("更多")
        press(.select)
        waitFor("player.more", timeout: 5)
        settle(0.8)
        for row in ["speed", "subtitles", "playMode", "sleepTimer", "danmaku", "sponsorSkip", "danmakuMask", "stats"] {
            XCTAssertTrue(element("player.more.\(row)").exists, "更多 has no \(row)")
        }
        assertFocused("player.more.speed")
        attachScreenshot("more-menu")
        press(.select)
        waitFor("player.more.speed.0", timeout: 3)
        settle(0.6)
        assertFocused("player.more.speed.2")
        attachScreenshot("speed-menu")
        press(.down, times: 2)
        press(.select)
        settle(0.8)
        assertFocused("player.more.speed")
        XCTAssertTrue(element("player.more.speed").label.contains("1.5×"), "倍速 says \(element("player.more.speed").label)")
        attachScreenshot("back-in-more")
        for _ in 0..<6 where focusedIdentifier != "player.more.danmaku" { press(.down) }
        press(.select)
        settle(0.8)
        assertFocused("player.more.area")
        press(.down)
        press(.select)
        settle(0.6)
        let chosen = focusedIdentifier
        XCTAssertTrue(chosen.hasPrefix("player.more.fontScale."), "字号 did not open: focus is on \(chosen)")
        press(.down)
        press(.select)
        settle(0.8)
        assertFocused("player.more.fontScale")
        attachScreenshot("back-in-danmaku")
        press(.menu)
        settle(0.8)
        assertFocused("player.more.danmaku")
        press(.menu)
        waitForDisappearance(of: "player.more", timeout: 5)
        XCTAssertTrue(player.exists, "Back from 更多 closed the player")
        // The setting changed in the panel is the one 设置 keeps: put it back.
        focusTransportItem("更多")
        press(.select)
        waitFor("player.more", timeout: 5)
        settle(0.8)
        for _ in 0..<6 where focusedIdentifier != "player.more.danmaku" { press(.down) }
        press(.select)
        settle(0.8)
        press(.down)
        press(.select)
        settle(0.6)
        press(.up)
        press(.select)
        settle(0.6)
    }

    // MARK: - Info panel

    func testIntroTabAndTripleRing() {
        play()
        openInfoTab(showing: "player.like")
        attachScreenshot("intro")
        downToActions()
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

    /// What the debug build says is over the picture: "danmaku shown 12 · dim off".
    private var overlayState: String { element("player.overlay").value as? String ?? "(no overlay)" }

    /// Danmaku step back and the picture dims while an info tab is open; both come back when the
    /// panel closes, by Back or by Up from the tab row. As the panel closes, the system moves the tab
    /// into a hidden container under the player and makes it appear there: counting appearances kept
    /// the danmaku hidden on the Apple TV once 简介 had been open.
    func testDanmakuComeBackAfterThePanel() {
        play(extra: ["-danmaku", "on"])
        XCTAssertTrue(overlayState.hasPrefix("danmaku shown"), "while playing: \(overlayState)")
        openInfoTab(showing: "player.like")
        settle(1)
        XCTAssertTrue(overlayState.hasPrefix("danmaku hidden") && overlayState.hasSuffix("dim on"), "with 简介 open: \(overlayState)")
        press(.menu)
        settle(1.5)
        XCTAssertTrue(overlayState.hasPrefix("danmaku shown") && overlayState.hasSuffix("dim off"), "after Back: \(overlayState)")
        // Once more, over to 选集 (the picture stays dim from one tab to the next), closed with Up.
        openInfoTab(showing: "player.like")
        press(.right)
        settle(1)
        XCTAssertTrue(element("player.episode.BV1mock0011").exists, "选集 did not open")
        XCTAssertTrue(overlayState.hasSuffix("dim on"), "with 选集 open: \(overlayState)")
        press(.up)
        settle(1.5)
        XCTAssertTrue(overlayState.hasPrefix("danmaku shown") && overlayState.hasSuffix("dim off"), "after Up: \(overlayState)")
        attachScreenshot("danmaku-back")
    }

    /// Danmaku keep crossing while subtitles come and go. They used to lay their lanes out again, and
    /// clear the screen, each time a line appeared or went: every few seconds in a talk. The mock
    /// subtitles change every 5 s with a short gap between lines.
    func testDanmakuStayAsSubtitlesChange() {
        play(extra: ["-danmaku", "on", "-subtitles", "on"])
        settle(10)
        var counts: [Int] = []
        for _ in 0..<12 {
            // "danmaku shown 12 · dim off"
            let words = overlayState.split(separator: " ")
            counts.append(words.count > 2 ? Int(words[2]) ?? -1 : -1)
            settle(0.4)
        }
        XCTAssertGreaterThanOrEqual(counts.min() ?? -1, 4, "danmaku on screen while the subtitles changed: \(counts)")
    }

    /// 选集 and 推荐 hold one row of covers, and their glass card is as tall as the row with its insets
    /// (all the card holds). Past two dozen episodes the row is lazy, and a lazy row took the whole
    /// area under the tab row: on the Apple TV the glass of a 38-video 合集 ran down to the bottom of
    /// the screen. One launch per tab, as the mock video is short.
    func testRowTabsFitTheirCard() {
        let cases = [("play:BV1mock0011", "player.episode.BV1mock0011", "player.episodes"),
                     ("play:ep91001", "player.episode.ep91001", "player.episodes"),   // 26 episodes
                     ("play:BV1mock0011", "player.related", "player.related")]
        for (route, marker, row) in cases {
            play(route)
            openInfoTab(showing: marker)
            settle(1)
            let height = waitFor(row, timeout: 5).frame.height
            attachScreenshot("card-\(marker)")
            XCTAssertLessThan(height, 600, "the card of \(row) is \(height) pt tall")
        }
    }

    /// 简介's uploader row, over the actions: 关注 follows at once, and the uploader opens their page
    /// with the player closing over it. Back from that page is the page the video was played from,
    /// with focus on its card. The video is played from a card, as a person would: started with
    /// `-route`, the sidebar still has focus under the player, and Back there leaves the app.
    func testUploaderRowFollowsAndOpensTheUploadersPage() {
        launch()
        waitFor("screen.home")
        enterContent()
        let card = focusedIdentifier
        press(.select)
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 30)
        settle(2)
        openInfoTab(showing: "player.like")
        press(.down)
        assertFocused("player.uploader")
        XCTAssertLessThan(element("player.uploader").frame.maxY, element("player.like").frame.minY, "the uploader is not above the actions")
        attachScreenshot("uploader-focused")
        press(.right)
        assertFocused("player.followUploader")
        XCTAssertFalse(element("player.followUploader").label.contains("已关注"), "the mock uploader is followed already")
        press(.select)
        waitFor("toast", timeout: 4)
        XCTAssertTrue(element("player.followUploader").label.contains("已关注"), "关注 says \(element("player.followUploader").label)")
        attachScreenshot("followed")
        press(.left)
        assertFocused("player.uploader")
        press(.select)
        waitFor("screen.uploader", timeout: 8)
        waitForDisappearance(of: "player", timeout: 8)
        settle(1)
        XCTAssertTrue(waitForFocus(), "nothing has focus on the uploader's page")
        XCTAssertFalse(focusedIdentifier.hasPrefix("tab."), "focus went to the sidebar, not into the uploader's page")
        attachScreenshot("uploader-page")
        press(.menu)
        waitForDisappearance(of: "screen.uploader", timeout: 8)
        waitFor("screen.home", timeout: 8)
        assertFocusArrives(on: card)
    }

    /// Signed out, 关注 asks for the QR login inside the player.
    func testFollowingTheUploaderSignedOutAsksForTheLogin() {
        play(extra: ["-loggedOut"])
        openInfoTab(showing: "player.like")
        press(.down)
        press(.right)
        assertFocused("player.followUploader")
        press(.select)
        waitFor("screen.login", timeout: 8)
        press(.menu)
        waitForDisappearance(of: "screen.login")
        assertFocused("player.followUploader")
    }

    /// 简介 opened a second time looks as it did the first time: the card under the tab row, its
    /// title at the top, 点赞 under it. (On the Apple TV the second opening showed the card pushed
    /// up past the top of the screen, with only the row of actions left in view.)
    func testIntroOpensTheSameTheSecondTime() {
        play()
        openInfoTab(showing: "player.like")
        settle(1)
        // Waited for: on a busy machine the panel's elements drop out of the snapshot for a moment.
        let titleFirst = waitFor("player.like", timeout: 5).frame
        attachScreenshot("first-open")
        downToActions()
        attachScreenshot("first-like")
        // Back closes the panel, then the bar; the picture plays on.
        press(.menu)
        settle(1.5)
        attachScreenshot("closed")
        press(.menu)
        settle(2)
        openInfoTab(showing: "player.like")
        settle(1)
        attachScreenshot("second-open")
        let titleSecond = waitFor("player.like", timeout: 5).frame
        XCTAssertEqual(titleSecond.minY, titleFirst.minY, accuracy: 4, "点赞 moved from \(titleFirst) to \(titleSecond) on the second opening")
        press(.down, times: 2)
        settle(1)
        attachScreenshot("second-like")
        XCTAssertGreaterThan(element("player.like").frame.minY, 200, "the actions went up past the tab row: \(element("player.like").frame)")
    }

    /// Every info tab opened, closed and opened again is where it was the first time (the system
    /// caches the tabs; 简介 once came back pushed off the top of the screen). One launch per tab: the
    /// mock video is under two minutes long and would end, and the next one start, before the fourth.
    func testEveryInfoTabOpensTheSameTwice() {
        for marker in ["player.like", "player.episode.BV1mock0011", "player.related", "player.comments.sort"] {
            play("play:BV1mock0011")
            openInfoTab(showing: marker)
            settle(1)
            let first = waitFor(marker, timeout: 5).frame
            press(.menu)
            settle(1.5)
            press(.menu)
            settle(2)
            openInfoTab(showing: marker)
            settle(1)
            attachScreenshot("second-\(marker)")
            let second = waitFor(marker, timeout: 5).frame
            XCTAssertEqual(second.minY, first.minY, accuracy: 4, "\(marker) moved from \(first) to \(second) on the second opening")
        }
    }

    /// The sheets over the panel (收藏, 分享, a comment's replies) open the same the second time,
    /// and Back closes only the sheet each time.
    func testSheetsOpenTheSameTwice() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
        press(.right, times: 2)
        assertFocused("player.favorite")
        var frames: [CGRect] = []
        for _ in 0..<2 {
            press(.select)
            waitFor("favorite.sheet", timeout: 6)
            settle(1)
            frames.append(element("favorite.sheet").frame)
            press(.menu)
            waitForDisappearance(of: "favorite.sheet")
            assertFocused("player.favorite")
        }
        XCTAssertEqual(frames[1].minY, frames[0].minY, accuracy: 4, "收藏 moved from \(frames[0]) to \(frames[1])")
        press(.right, times: 2)
        assertFocused("player.share")
        frames = []
        for _ in 0..<2 {
            press(.select)
            waitFor("share.sheet", timeout: 6)
            settle(1)
            frames.append(element("share.sheet").frame)
            press(.select)
            waitForDisappearance(of: "share.sheet")
            assertFocused("player.share")
        }
        XCTAssertEqual(frames[1].minY, frames[0].minY, accuracy: 4, "分享 moved from \(frames[0]) to \(frames[1])")
        attachScreenshot("after-sheets")
    }

    /// A comment's replies, opened twice from the same comment.
    func testCommentDetailOpensTheSameTwice() {
        play()
        openInfoTab(showing: "player.comments.sort")
        press(.down)
        settle(1)
        let comment = focusedIdentifier
        XCTAssertTrue(comment.hasPrefix("player.comment."), "focus is on \(comment), not on a comment")
        var frames: [CGRect] = []
        for _ in 0..<2 {
            press(.select)
            waitFor("comment.detail", timeout: 6)
            settle(1.5)
            frames.append(element("comment.detail").frame)
            press(.menu)
            waitForDisappearance(of: "comment.detail")
            assertFocused(comment)
        }
        XCTAssertEqual(frames[1].minY, frames[0].minY, accuracy: 4, "the replies moved from \(frames[0]) to \(frames[1])")
    }

    /// The description, under the actions, folds out on Select, and back.
    func testDescriptionExpands() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
        press(.down)
        assertFocused("player.description")
        press(.select)
        settle(1)
        attachScreenshot("description-expanded")
        press(.select)
        settle(1)
        assertFocused("player.description")
    }

    /// 投币 asks how many, and says how many coins the account has.
    func testCoinDialog() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
        press(.right)
        assertFocused("player.coin")
        press(.select)
        XCTAssertTrue(app.staticTexts["你现在有 233.5 个硬币。投出后不能撤回。"].waitForExistence(timeout: 5), "the dialog does not show the coins")
        attachScreenshot("coin-dialog")
        press(.menu)
        settle(1)
        assertFocused("player.coin")
    }

    func testFavouriteFolderPicker() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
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

    /// 分享 shows the short link as a QR code; 完成 comes back to 分享.
    func testShareCode() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
        press(.right, times: 4)
        assertFocused("player.share")
        press(.select)
        waitFor("share.sheet", timeout: 6)
        settle(1.5)
        attachScreenshot("share")
        press(.select)
        waitForDisappearance(of: "share.sheet")
        assertFocused("player.share")
    }

    /// The AI summary is a section of 简介 (SPEC 6.14), under the actions and the description: its
    /// points jump the video.
    func testSummaryTab() {
        play()
        openInfoTab(showing: "player.like")
        XCTAssertTrue(element("player.summary").exists, "简介 has no AI 总结")
        downToActions()
        press(.down, times: 2)      // past the description
        XCTAssertTrue(focusedIdentifier.hasPrefix("player.summary."), "focus is on \(focusedIdentifier), not on a point of the summary")
        settle(1)
        attachScreenshot("summary")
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

    /// Down into 选集 lands on the video playing also when it is not the first of its 合集 (and not
    /// the one straight below the tab).
    func testEpisodesTabStartsOnACurrentVideoAfterTheFirst() {
        play("play:BV1mock0011")
        openInfoTab(showing: "player.episode.BV1mock0011")
        press(.down)
        assertFocused("player.episode.BV1mock0011")
        attachScreenshot("episodes-second")
        press(.left)
        assertFocused("player.episode.BV1mock0000")
    }

    /// A video without a 合集 or parts has no 选集 tab: 简介 is followed by 推荐.
    func testNoEpisodesTabWithoutAList() {
        play("play:BV1mock0001")
        openInfoTab(showing: "player.like")
        press(.right)
        settle(1.2)
        XCTAssertTrue(element("player.related").exists, "the tab after 简介 is not 推荐")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.episode.'")).firstMatch.exists,
                       "a 选集 tab is there")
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
        openInfoTab(showing: "player.comments.sort")
        attachScreenshot("comments")
        press(.down)
        settle(1)
        XCTAssertTrue(focusedIdentifier.hasPrefix("player.comment."), "focus is on \(focusedIdentifier), not on a comment")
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
        assertFocused(comment)
        // Up from the comments reaches 最热 · 最新; moving onto 最新 shows the newest first.
        press(.up, times: 2)
        press(.right)
        settle(2)
        XCTAssertTrue(app.staticTexts["晚风"].exists, "最新 does not start with the newest comment")
        attachScreenshot("comments-newest")
        // Back on 最热 · 最新 (a system control) closes the panel, not the player.
        press(.menu)
        settle(1)
        XCTAssertTrue(player.exists, "Back on the sort control closed the player")
        XCTAssertFalse(element("player.comments.sort").exists, "Back on the sort control did not close the panel")
    }

    // MARK: - The end of a video

    /// Waits for 接下来播放; when it does not come, leaves a picture of what is on screen instead.
    /// (With `-playerSeek end` the card can come before the first frame's poster has gone, or as the
    /// item ends: wait for the card itself.)
    @discardableResult
    private func waitForTheNextUpCard(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let card = element("player.nextUp")
        if !card.waitForExistence(timeout: 45) {
            attachScreenshot("no-next-up")
            XCTFail("player.nextUp did not appear", file: file, line: line)
        }
        return card
    }

    /// 自动连播 on for the run, whatever another test left in the shared simulator's settings: the
    /// argument domain of UserDefaults overrides the stored value without changing it.
    private let autoplay = ["-settings.autoplayNext", "<true/>"]

    /// 接下来播放 shows in the last seconds while the video plays on; Back turns it down, and the
    /// video ends on 播放结束 with 重播 focused.
    func testNextUpCardThenFinished() {
        launch(route: "play:BV1mock0000", extra: ["-playerSeek", "end"] + autoplay)
        waitForTheNextUpCard()
        settle(1)
        attachScreenshot("next-up")
        press(.menu)
        waitFor("player.finished", timeout: 10)
        settle(1)
        attachScreenshot("finished")
        assertFocused("player.replay")
        press(.select)
        waitForDisappearance(of: "player.finished")
    }

    /// Select on 接下来播放 plays the next video. Danmaku step back while the card shows and come back
    /// with the next video.
    func testNextUpPlaysTheNextVideo() {
        launch(route: "play:BV1mock0000", extra: ["-playerSeek", "end"] + autoplay)
        waitForTheNextUpCard()
        XCTAssertTrue(overlayState.hasPrefix("danmaku hidden"), "with 接下来播放 up: \(overlayState)")
        press(.select)
        waitForDisappearance(of: "player.nextUp")
        waitForDisappearance(of: "player.loading", timeout: 30)
        XCTAssertTrue(overlayState.hasPrefix("danmaku shown"), "on the next video: \(overlayState)")
        press(.up)
        settle(1)
        XCTAssertTrue(text(startingWith: "去地球的尽头 · 第 2 集").exists, "the next video of the 合集 did not start")
        attachScreenshot("next-playing")
    }

    /// A "播放全部" list handed in with the request comes before the 合集's next video.
    func testQueueComesBeforeTheCollection() {
        launch(route: "play:BV1mock0000", extra: ["-playerSeek", "end", "-playerQueue", "BV1mock0003"] + autoplay)
        let card = waitForTheNextUpCard()
        XCTAssertTrue(card.label.contains("把一碗面拆开讲"), "the card offers \(card.label)")
        attachScreenshot("next-up-queue")
        press(.select)
        waitForDisappearance(of: "player.nextUp")
        waitForDisappearance(of: "player.loading", timeout: 30)
        press(.up)
        settle(1)
        XCTAssertTrue(player.staticTexts["把一碗面拆开讲：汤头、碱水和火候"].exists, "the list's first video did not start")
    }

    /// In the last fifteen seconds, 下一集 plays the 合集's next video at once.
    func testNextEpisodeButton() {
        play(extra: ["-playerSeek", "80"])
        waitForTheBarToHide()
        attachScreenshot("next-episode")
        press(.select)              // the contextual action has focus while it shows
        waitForDisappearance(of: "player.loading", timeout: 30)
        press(.up)
        settle(1)
        XCTAssertTrue(text(startingWith: "去地球的尽头 · 第 2 集").exists, "下一集 did not play the next video of the 合集")
    }

    /// The elapsed time the transport bar shows ("00:24"), in seconds.
    private func elapsedSeconds() -> Int? {
        let clock = barClock
        guard clock.exists else { return nil }
        let parts = clock.label.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    // Contextual actions (从头播放, 跳过片头, 下一集) are drawn by the system and are not in the
    // element tree: these tests look at them in screenshots and check what Select on them does.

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
        XCTAssertTrue(text(startingWith: "第1话 启航").exists, "the episode is missing from the transport bar")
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

    // MARK: - Logged out

    /// Logged out, the video plays; 点赞 asks for the QR login inside the player, and the comments end
    /// with the note that the rest needs login.
    func testLoggedOut() {
        play(extra: ["-loggedOut"])
        openInfoTab(showing: "player.comments.sort")
        settle(1)
        XCTAssertTrue(app.staticTexts["扫码登录后查看全部评论"].exists, "the login note is missing under the comments")
        attachScreenshot("comments-logged-out")
        for _ in 0..<5 where !element("player.like").exists { press(.left); settle(1.2) }
        downToActions()
        press(.select)
        waitFor("screen.login", timeout: 8)
        attachScreenshot("login-in-player")
        press(.menu)
        waitForDisappearance(of: "screen.login")
        assertFocused("player.like")
    }

    /// The AI 总结 needs login: logged out, 简介 has no summary section.
    func testLoggedOutHasNoSummary() {
        play(extra: ["-loggedOut"])
        openInfoTab(showing: "player.like")
        settle(1)
        XCTAssertFalse(element("player.summary").exists, "AI 总结 shows while logged out")
        attachScreenshot("intro-logged-out")
    }

    // MARK: - Problems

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

    // MARK: - Back, and where focus goes

    /// Back walks out one level at a time (SPEC 4): the info panel, then the controls, then the
    /// player, and focus is back on the card that opened it, never in the sidebar. Also when the
    /// player is left while it loads.
    func testBackReturnsToTheCardThatOpenedThePlayer() {
        // The poster stays up four seconds, long enough to press Back while it loads.
        launch(extra: ["-playerDelay", "4"])
        waitFor("screen.home")
        enterContent()
        press(.right)
        let card = focusedIdentifier
        XCTAssertTrue(card.hasPrefix("video."), "focus is on \(card), not on a video")
        press(.select)
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 40)
        settle(2)
        press(.up)
        press(.down)
        press(.down)
        settle(1.5)
        press(.menu)                // closes the panel
        settle(1)
        XCTAssertTrue(player.exists, "Back on the info panel left the player")
        if barClock.exists {
            press(.menu)            // hides the controls
            settle(1)
            XCTAssertTrue(player.exists, "Back on the controls left the player")
        }
        press(.menu)                // leaves
        waitForDisappearance(of: "player", timeout: 3)
        XCTAssertEqual(app.state, .runningForeground)
        assertFocused(card)
        attachScreenshot("back-on-the-card")

        // Leaving while it loads.
        press(.right)
        let next = focusedIdentifier
        press(.select)
        waitFor("player.loading")
        press(.menu)
        waitForDisappearance(of: "player", timeout: 3)
        assertFocused(next)
    }

    /// Back with focus on a system glass button closes only what that button is in (the glass
    /// buttons are UIKit underneath and skip SwiftUI's own Back handling): the folder picker's 完成,
    /// the share code's 完成. The player stays, and focus is back on the button that opened them.
    func testBackOnASheetsButtonClosesOnlyTheSheet() {
        play()
        openInfoTab(showing: "player.like")
        downToActions()
        press(.right, times: 2)
        assertFocused("player.favorite")
        press(.select)
        waitFor("favorite.sheet", timeout: 6)
        settle(1)
        // (A glass button's identifier is not on the element that reports focus: its label is.)
        for _ in 0..<4 where !["完成", "取消"].contains(focusedElement.label) { press(.down) }
        if focusedElement.label == "取消" { press(.left) }
        XCTAssertEqual(focusedElement.label, "完成", "focus is not on 完成")
        press(.menu)
        waitForDisappearance(of: "favorite.sheet")
        XCTAssertTrue(player.exists, "Back on 完成 closed the player")
        assertFocused("player.favorite")

        press(.right, times: 2)
        assertFocused("player.share")
        press(.select)
        waitFor("share.sheet", timeout: 6)
        settle(1)
        XCTAssertEqual(focusedElement.label, "完成", "focus is not on 完成")
        press(.menu)
        waitForDisappearance(of: "share.sheet")
        XCTAssertTrue(player.exists, "Back on 完成 closed the player")
        assertFocused("player.share")
    }

    /// On 播放结束, Back leaves the player, also with focus on 重播 (a glass button), and focus is
    /// back on the card that opened it.
    func testBackOnTheEndScreenLeavesThePlayer() {
        launch(extra: ["-playerSeek", "end"] + autoplay)
        waitFor("screen.home")
        enterContent()
        let card = focusedIdentifier
        press(.select)
        waitForTheNextUpCard()
        settle(1)
        press(.menu)                // turns the card down
        XCTAssertTrue(player.exists, "Back on 接下来播放 closed the player")
        waitFor("player.finished", timeout: 10)
        settle(1.5)
        assertFocused("player.replay")
        press(.menu)
        waitForDisappearance(of: "player", timeout: 3)
        XCTAssertEqual(app.state, .runningForeground)
        assertFocused(card)
    }

    /// On a failure, Back leaves the player from 重试 (a glass button), and focus is back on the card.
    func testBackOnAnErrorLeavesThePlayer() {
        launch(extra: ["-playerFail"])
        waitFor("screen.home")
        enterContent()
        let card = focusedIdentifier
        press(.select)
        waitFor("player.retry", timeout: 20)
        settle(1)
        assertFocused("player.retry")
        press(.menu)
        waitForDisappearance(of: "player", timeout: 3)
        XCTAssertEqual(app.state, .runningForeground)
        assertFocused(card)
    }

    /// From 播放结束, 返回 closes the player and focus is back on the card.
    func testLeavingFromTheEndReturnsToTheCard() {
        launch(extra: ["-playerSeek", "end"] + autoplay)
        waitFor("screen.home")
        enterContent()
        let card = focusedIdentifier
        press(.select)
        waitForTheNextUpCard()
        settle(1)
        press(.menu)
        waitFor("player.finished", timeout: 10)
        settle(1.5)
        press(.right)
        assertFocused("player.exit")
        press(.select)
        waitForDisappearance(of: "player", timeout: 3)
        assertFocused(card)
        attachScreenshot("back-from-the-end")
    }
}
