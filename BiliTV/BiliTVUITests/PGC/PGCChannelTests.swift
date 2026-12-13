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
    /// stage to the next season; Left turns it back, and from the first season goes to the sidebar.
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
        // On the first season Left goes on from 播放 to the sidebar, not around to the last season.
        press(.left, times: 2)
        assertFocused("pgc.play")
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first season's 播放 went to \(focusedIdentifier)")
        XCTAssertEqual(element("pgc.featured").label, first, "Left turned the stage around")
    }

    /// Right from the last button of a season that cannot play here turns to one that can, and focus
    /// lands on its 播放, which could not take focus a moment before.
    func testTurningToASeasonThatPlaysFocusesPlay() {
        open()
        press(.right, times: 3)
        // The second season is region-locked: 追番 has focus.
        pgcAssertFocus(within: "pgc.follow")
        let second = element("pgc.featured").label
        press(.right, times: 2)
        XCTAssertNotEqual(element("pgc.featured").label, second, "Right did not turn the stage")
        assertFocused("pgc.play")
        attachScreenshot("featured-third")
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
        // Up from a poster on the right of the ranking still comes back to 播放.
        press(.up, times: 2)
        assertFocused("pgc.play")
    }

    /// Up from the featured area reaches the channel picker without switching channel; moving along
    /// it switches channel.
    func testChannelPickerSwitchesChannel() {
        open()
        let anime = element("pgc.featured").label
        press(.up)
        settle(1)
        XCTAssertEqual(element("pgc.featured").label, anime, "moving up to the picker switched the channel")
        attachScreenshot("picker")
        press(.right)
        settle(1.5)
        XCTAssertNotEqual(element("pgc.featured").label, anime, "the channel did not change")
        attachScreenshot("guochuang")
        press(.down)
        XCTAssertTrue(["pgc.play", "pgc.follow", "pgc.info"].contains { pgcHasFocus(within: $0) }, "focus is on \(focusedIdentifier)")
    }

    /// The picker keeps the channel on screen when focus comes back to it from a later channel:
    /// it lands on that channel's segment, not on the nearest one.
    func testPickerKeepsALaterChannel() {
        open(["-pgcChannel", "documentary"])
        let documentary = element("pgc.featured").label
        press(.up)
        settle(1.5)
        XCTAssertEqual(element("pgc.featured").label, documentary, "coming up to the picker switched the channel")
        press(.down)
        XCTAssertTrue(["pgc.play", "pgc.follow"].contains { pgcHasFocus(within: $0) }, "focus is on \(focusedIdentifier)")
    }

    /// SPEC 4: Back from a shelf goes back to the top of the page first (focus on the featured
    /// season's first button); only Back from there opens the sidebar.
    func testBackFromAShelfGoesToTheTopFirst() {
        open()
        let first = focusedIdentifier
        press(.down, times: 2)
        waitFor("shelf.ranking")
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        press(.menu)
        settle(1)
        XCTAssertFalse(focusedIdentifier.hasPrefix("tab."), "Back from a shelf opened the sidebar")
        XCTAssertEqual(focusedIdentifier, first, "Back from a shelf did not go to the top")
        attachScreenshot("back-to-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back from the top did not open the sidebar")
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

    /// Nothing to show: focus goes to 重新加载, not to the picker (SPEC 4).
    func testEmptyState() {
        launch(tab: "pgc", extra: ["-state", "empty"])
        waitFor("screen.pgc")
        waitFor("pgc.reload")
        enterContent()
        assertFocused("pgc.reload")
        attachScreenshot("empty")
    }

    /// A failed channel: focus goes to 重试, not to the picker (SPEC 4).
    func testErrorState() {
        launch(tab: "pgc", extra: ["-state", "error"])
        waitFor("screen.pgc")
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        enterContent()
        XCTAssertTrue(retry.hasFocus, "focus is on \(focusedIdentifier), not on 重试")
        attachScreenshot("error")
    }
}
