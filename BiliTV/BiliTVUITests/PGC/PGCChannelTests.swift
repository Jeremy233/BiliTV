import XCTest

/// 番剧影视 (`-tab pgc`) against the PGC mocks: the featured area, the channel picker, the shelves,
/// and the ways into the timetable, the index and a season.
final class PGCChannelTests: BiliTVTestCase {
    private func open(_ extra: [String] = []) {
        launch(tab: "pgc", extra: extra)
        waitFor("screen.pgc")
        waitFor("pgc.featured")
        enterContent()
    }

    /// Focus starts on 播放 of the first featured season; Right walks its buttons, then turns the
    /// stage to the next season; Left turns it back.
    func testFeaturedAreaPagesWithLeftAndRight() {
        open()
        assertFocused("pgc.play")
        let first = element("pgc.featured").label
        attachScreenshot("featured")
        press(.right)
        pgcAssertFocus(within: "pgc.follow")
        press(.right)
        assertFocused("pgc.info")
        press(.right)
        let second = element("pgc.featured").label
        XCTAssertNotEqual(second, first, "Right did not turn the stage")
        // The second season is region-locked: its play button cannot take focus, 追番 does.
        pgcAssertFocus(within: "pgc.follow")
        XCTAssertFalse(element("pgc.play").isEnabled)
        attachScreenshot("featured-second")
        press(.left)
        XCTAssertEqual(element("pgc.featured").label, first, "Left did not turn the stage back")
        assertFocused("pgc.info")
    }

    /// Down goes through 我的追番 to the ranking; Up comes back to the featured buttons.
    func testDownReachesRankedPosters() {
        open()
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        XCTAssertTrue(element("shelf.following").exists)
        attachScreenshot("my-follows")
        press(.down)
        waitFor("shelf.ranking")
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        press(.right)
        attachScreenshot("ranked")
        press(.up, times: 2)
        XCTAssertTrue(["pgc.play", "pgc.follow", "pgc.info"].contains { pgcHasFocus(within: $0) },
                      "focus is on \(focusedIdentifier), not in the featured area")
    }

    /// Up from the featured area reaches the channel picker; moving along it switches channel.
    func testChannelPickerSwitchesChannel() {
        open()
        let anime = element("pgc.featured").label
        press(.up)
        press(.right)
        settle(1.5)
        XCTAssertNotEqual(element("pgc.featured").label, anime, "the channel did not change")
        attachScreenshot("guochuang")
        press(.down)
        XCTAssertTrue(["pgc.play", "pgc.follow", "pgc.info"].contains { pgcHasFocus(within: $0) }, "focus is on \(focusedIdentifier)")
    }

    func testPlayOpensPlayerAndReturns() {
        open()
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("pgc.play")
    }

    func testInfoOpensSeasonAndReturns() {
        open()
        press(.right, times: 2)
        assertFocused("pgc.info")
        press(.select)
        waitFor("season.play")
        press(.menu)
        waitForDisappearance(of: "season.play")
        assertFocused("pgc.info")
    }

    /// Holding Select on a poster of 我的追番 (which plays on Select) offers 查看详情.
    func testLongPressOpensSeasonDetail() {
        open()
        press(.down)
        let poster = focusedIdentifier
        longPressSelect()
        waitFor("menu.seasonDetail", timeout: 5)
        attachScreenshot("menu")
        press(.select)
        waitFor("season.play")
        press(.menu)
        waitForDisappearance(of: "season.play")
        assertFocused(poster)
    }

    /// 今天更新 ends with the timetable; the page ends with the index.
    func testTimetableAndIndexEntries() {
        open()
        press(.down, times: 3)
        waitFor("shelf.today")
        for _ in 0..<10 where focusedIdentifier != "pgc.timetable" { press(.right) }
        assertFocused("pgc.timetable")
        press(.select)
        waitFor("screen.pgcTimetable")
        press(.menu)
        waitForDisappearance(of: "screen.pgcTimetable")
        assertFocused("pgc.timetable")
        for _ in 0..<4 where focusedIdentifier != "pgc.index" { press(.down) }
        assertFocused("pgc.index")
        attachScreenshot("index-entry")
        press(.select)
        waitFor("screen.pgcIndex")
    }

    /// A channel without a timetable, opened directly: 我的追剧 and no 今天更新.
    func testMovieChannel() {
        open(["-pgcChannel", "movie"])
        XCTAssertTrue(pgcHasFocus(within: "pgc.play") || pgcHasFocus(within: "pgc.follow"), "focus is on \(focusedIdentifier)")
        attachScreenshot("movie")
        XCTAssertFalse(element("shelf.today").exists)
        press(.down)
        XCTAssertTrue(element("shelf.following").exists)
        press(.down)
        attachScreenshot("movie-ranked")
    }

    /// Signed out there is no 我的追番; everything else is there.
    func testSignedOut() {
        open(["-loggedOut"])
        XCTAssertFalse(element("shelf.following").exists)
        press(.down)
        waitFor("shelf.ranking")
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        attachScreenshot("signed-out")
    }

    func testLoadingState() {
        launch(tab: "pgc", extra: ["-state", "loading"])
        waitFor("screen.pgc")
        enterContent()
        attachScreenshot("loading")
        XCTAssertFalse(element("pgc.featured").exists)
    }

    func testEmptyState() {
        launch(tab: "pgc", extra: ["-state", "empty"])
        waitFor("screen.pgc")
        waitFor("pgc.reload")
        enterContent()
        attachScreenshot("empty")
    }

    func testErrorState() {
        launch(tab: "pgc", extra: ["-state", "error"])
        waitFor("screen.pgc")
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("error")
    }
}
