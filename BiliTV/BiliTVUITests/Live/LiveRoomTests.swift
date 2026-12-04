import XCTest

/// The live room: playing on entry, the controls, quality and line, channel surfing, the rooms with
/// nothing to play, and recovery from what live streams do (mocks: `-liveScenario`).
final class LiveRoomTests: BiliTVTestCase {
    func testTheRoomPlaysOnEntryWithDanmakuAndSuperChats() {
        launchLiveRoom(7000)
        enterContent()
        assertFocused("player.surface")
        waitForLivePlayback()
        settle(2)
        attachScreenshot("playing")
        waitFor("player.superChat", timeout: 30)
        attachScreenshot("super-chat")
    }

    func testAnyKeyBringsTheControlsAndMenuHidesThemBeforeLeaving() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        assertFocused("player.danmaku")
        attachScreenshot("controls")
        press(.right)
        assertFocused("player.quality")
        press(.right)
        assertFocused("player.line")
        press(.right)
        assertFocused("player.line")
        press(.left, times: 2)
        assertFocused("player.danmaku")
        press(.up)
        assertFocused("player.follow")
        attachScreenshot("follow")
        press(.down)
        XCTAssertTrue(["player.danmaku", "player.quality", "player.line"].contains(focusedIdentifier))
        press(.menu)
        waitForDisappearance(of: "player.danmaku", timeout: 3)
        assertFocused("player.surface")
        press(.menu)
        waitForDisappearance(of: "player")
    }

    func testTheControlsLeaveByThemselves() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.right)
        waitFor("player.danmaku")
        settle(6.5)
        XCTAssertFalse(element("player.danmaku").exists, "the controls are still up")
        assertFocused("player.surface")
    }

    func testTheQualityMenuSwitchesWithoutLeavingTheRoom() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        press(.right)
        assertFocused("player.quality")
        XCTAssertEqual(element("player.quality").label, "原画")
        press(.select)
        let blueRay = menuItem("player.quality.400", label: "蓝光")
        XCTAssertTrue(blueRay.waitForExistence(timeout: 5), "the quality menu did not open")
        attachScreenshot("quality-menu")
        // Menu closes the menu and leaves focus on its item.
        press(.menu)
        waitForDisappearance(of: "player.quality.400", timeout: 3)
        assertFocused("player.quality")
        XCTAssertTrue(element("player.danmaku").exists, "Menu closed the controls with the menu")
        press(.select)
        XCTAssertTrue(blueRay.waitForExistence(timeout: 5))
        for _ in 0..<4 where !blueRay.hasFocus { press(.down) }
        XCTAssertTrue(blueRay.hasFocus, "focus did not reach 蓝光")
        press(.select)
        XCTAssertTrue(liveWaitUntil(20) { self.element("player.quality").exists && self.element("player.quality").label == "蓝光" },
                      "the quality did not change to 蓝光")
        XCTAssertTrue(element("player").exists)
        attachScreenshot("quality-changed")
    }

    func testTheLineMenuSwitchesWithoutLeavingTheRoom() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        press(.right, times: 2)
        assertFocused("player.line")
        XCTAssertEqual(element("player.line").label, "线路 1")
        press(.select)
        let second = menuItem("player.line.2", label: "线路 2")
        XCTAssertTrue(second.waitForExistence(timeout: 5), "the line menu did not open")
        attachScreenshot("line-menu")
        for _ in 0..<4 where !second.hasFocus { press(.down) }
        XCTAssertTrue(second.hasFocus, "focus did not reach 线路 2")
        press(.select)
        XCTAssertTrue(liveWaitUntil(20) { self.element("player.line").exists && self.element("player.line").label == "线路 2" },
                      "the line did not change")
        XCTAssertTrue(element("player").exists)
    }

    func testDanmakuTurnOffAndOn() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.select)
        let danmaku = waitFor("player.danmaku")
        XCTAssertEqual(danmaku.value as? String, "开")
        press(.select)
        XCTAssertEqual(danmaku.value as? String, "关")
        attachScreenshot("danmaku-off")
        press(.select)
        XCTAssertEqual(danmaku.value as? String, "开")
    }

    func testFollowingTheStreamer() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        press(.up)
        assertFocused("player.follow")
        XCTAssertEqual(element("player.follow").label, "关注")
        press(.select)
        waitFor("toast", timeout: 3)
        XCTAssertTrue(liveWaitUntil(3) { self.element("player.follow").label == "已关注" })
        attachScreenshot("followed")
    }

    /// Logged out, 关注 opens the QR login over the room. The mock login completes by itself after
    /// about twelve seconds; the login then closes and the room is still there.
    func testFollowingWhileLoggedOutAsksForTheLogin() {
        launchLiveRoom(7000, extra: ["-loggedOut"])
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        press(.up)
        assertFocused("player.follow")
        press(.select)
        waitFor("screen.login", timeout: 5)
        attachScreenshot("login")
        waitForDisappearance(of: "screen.login", timeout: 40)
        XCTAssertTrue(element("player").exists, "the room closed with the login")
    }

    func testPauseAndPlayGoesBackToLive() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.playPause)
        waitFor("player.paused", timeout: 3)
        attachScreenshot("paused")
        press(.playPause)
        waitForDisappearance(of: "player.paused", timeout: 3)
        waitForLivePlayback()
    }

    /// Up and Down surf the grid the room came from; a banner names the room being tuned to.
    func testChannelSurfingThroughTheGrid() {
        launch(tab: "live", extra: ["-danmaku", "on"])
        waitFor("shelf.liveFollowed")
        enterContent()
        press(.down, times: 2)
        assertFocused("live.7000")
        press(.select)
        waitFor("player")
        waitForLivePlayback()
        let surface = element("player.surface")
        XCTAssertEqual(surface.label, "通关前的最后一夜：独立游戏马拉松")

        remote.press(.down)
        let banner = waitFor("player.banner", timeout: 3)
        XCTAssertTrue(banner.label.contains("海边电台"), "the banner says \(banner.label)")
        attachScreenshot("banner")
        XCTAssertTrue(liveWaitUntil(20) { surface.exists && surface.label == "下雨天的老歌点播，陪你到天亮" }, "did not switch to the next room")
        waitForLivePlayback()
        attachScreenshot("next-room")
        waitForDisappearance(of: "player.banner", timeout: 5)

        // A quick run of presses skips rooms and tunes in only where it stops.
        remote.press(.down)
        remote.press(.down)
        XCTAssertTrue(liveWaitUntil(3) { self.element("player.banner").label.contains("山野直播间") }, "the banner did not move two rooms on")
        XCTAssertTrue(liveWaitUntil(20) { surface.exists && surface.label == "海拔四千米，等一场日照金山" }, "did not land two rooms on")
        waitForLivePlayback()

        remote.press(.up)
        XCTAssertTrue(liveWaitUntil(20) { surface.exists && surface.label == "从一块原木到一把椅子 · 第三天" }, "Up did not go back")
        waitForLivePlayback()
        closePlayer()
        assertFocused("live.7000")
    }

    func testARoomOpenedOnItsOwnHasNoNeighbours() {
        launchLiveRoom(7000)
        enterContent()
        waitForLivePlayback()
        press(.down)
        XCTAssertFalse(element("player.banner").exists)
        // Down is then a key like any other: it brings the controls.
        waitFor("player.danmaku", timeout: 3)
    }

    func testAnOfflineRoomShowsTheStreamerAndTheSameArea() {
        launchLiveRoom(7090)
        let state = waitFor("player.unavailable")
        XCTAssertTrue(state.label.contains("主播不在"), "the room says \(state.label)")
        XCTAssertTrue(state.label.contains("书页沙沙"))
        waitFor("shelf.liveRecommendations")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not on a recommendation")
        attachScreenshot("offline")
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"))
        press(.select)
        waitForDisappearance(of: "player.unavailable")
        waitForLivePlayback()
        attachScreenshot("recommendation-playing")
    }

    func testMissingAndRestrictedRoomsSayWhy() {
        launchLiveRoom(7404)
        let missing = waitFor("player.unavailable")
        XCTAssertTrue(missing.label.contains("直播间不存在"), "the room says \(missing.label)")
        waitFor("shelf.liveRecommendations")
        attachScreenshot("missing")

        launchLiveRoom(7091)
        let blocked = waitFor("player.unavailable")
        XCTAssertTrue(blocked.label.contains("无法观看"), "the room says \(blocked.label)")
        XCTAssertTrue(blocked.label.contains("地区"))
        attachScreenshot("restricted")
    }

    func testLoggedOutViewersSeeHigherQualitiesLocked() {
        launchLiveRoom(7000, extra: ["-loggedOut"])
        enterContent()
        waitForLivePlayback()
        press(.select)
        waitFor("player.danmaku")
        press(.right)
        XCTAssertEqual(element("player.quality").label, "超清")
        press(.select)
        let original = menuItem("player.quality.10000", label: "原画")
        XCTAssertTrue(original.waitForExistence(timeout: 5), "the quality menu did not open")
        XCTAssertTrue(app.staticTexts["登录后可用"].exists || original.label.contains("登录后可用"), "原画 says \(original.label)")
        XCTAssertFalse(original.isEnabled)
        attachScreenshot("quality-locked")
    }

    func testLoadingAndErrorStates() {
        launchLiveRoom(7000, extra: ["-state", "loading"])
        let status = waitFor("player.status")
        XCTAssertTrue(status.label.contains("正在进入直播间"))
        attachScreenshot("loading")

        launchLiveRoom(7000, extra: ["-state", "error"])
        waitFor("player.retry")
        enterContent()
        assertFocused("player.retry")
        XCTAssertTrue(liveText(containing: "-500").exists)
        attachScreenshot("error")
    }

    /// An item of a system menu of the controls: by its identifier, or by its title when the system
    /// does not pass identifiers into its menus.
    private func menuItem(_ identifier: String, label: String) -> XCUIElement {
        let byIdentifier = element(identifier)
        if byIdentifier.waitForExistence(timeout: 3) { return byIdentifier }
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    // MARK: - Recovery

    func testABadLineFallsBackToTheNextLine() {
        launchLiveRoom(7000, extra: ["-liveScenario", "badLine"])
        enterContent()
        waitForLivePlayback()
        press(.select)
        XCTAssertEqual(waitFor("player.line").label, "线路 2")
    }

    func testABadRenditionFallsBackToTheNextRendition() {
        launchLiveRoom(7000, extra: ["-liveScenario", "badVariant"])
        enterContent()
        waitForLivePlayback()
        press(.select)
        XCTAssertEqual(waitFor("player.line").label, "线路 1")
    }

    func testExpiredAddressesAreFetchedAgain() {
        launchLiveRoom(7000, extra: ["-liveScenario", "expired"])
        enterContent()
        waitForLivePlayback()
    }

    func testAStalledLineIsLeftForTheNext() {
        launchLiveRoom(7000, extra: ["-liveScenario", "stall"])
        enterContent()
        // The first line never answers: after the start limit the room moves on to the second.
        waitForLivePlayback(timeout: 40)
        press(.select)
        XCTAssertEqual(waitFor("player.line").label, "线路 2")
    }

    /// Addresses that are about to expire are renewed behind the picture: playback never stops, and
    /// the renewed addresses (with a third line in the mock) take over.
    func testAddressesAreRenewedBeforeTheyExpire() {
        launchLiveRoom(7000, extra: ["-liveScenario", "renew"])
        enterContent()
        waitForLivePlayback()
        let surface = element("player.surface")
        for _ in 0..<16 {
            settle(1)
            XCTAssertEqual(surface.value as? String, "正在播放", "playback was interrupted")
        }
        press(.select)
        press(.right, times: 2)
        assertFocused("player.line")
        press(.select)
        XCTAssertTrue(menuItem("player.line.3", label: "线路 3").waitForExistence(timeout: 5), "the renewed addresses have no third line")
        attachScreenshot("renewed-lines")
    }

    /// An offline room keeps listening: when the streamer goes live, the room starts playing by itself.
    func testAnOfflineRoomStartsPlayingWhenTheStreamerGoesLive() {
        launchLiveRoom(7090, extra: ["-liveScenario", "starts"])
        waitFor("player.unavailable")
        attachScreenshot("waiting")
        XCTAssertTrue(element("player.surface").waitForExistence(timeout: 30), "the room did not start")
        waitForLivePlayback()
        attachScreenshot("started")
    }

    func testATitleChangeShowsInTheRoom() {
        launchLiveRoom(7000, extra: ["-liveScenario", "retitle"])
        enterContent()
        waitForLivePlayback()
        let surface = element("player.surface")
        XCTAssertTrue(liveWaitUntil(20) { surface.label == "观众点歌时间：今晚只唱你们点的歌" }, "the title did not change")
    }

    func testTheStreamerStoppingTurnsTheRoomOffline() {
        launchLiveRoom(7000, extra: ["-liveScenario", "ends"])
        enterContent()
        waitForLivePlayback()
        let state = waitFor("player.unavailable", timeout: 25)
        XCTAssertTrue(state.label.contains("主播不在"), "the room says \(state.label)")
        attachScreenshot("ended")
    }
}
