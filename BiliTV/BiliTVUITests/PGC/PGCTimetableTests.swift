import XCTest

/// The new-episode timetable (`-tab pgc -pgcTimetable`): seven days with today in the middle. In the
/// mocks today's first three episodes are out and the other three are not.
final class PGCTimetableTests: BiliTVTestCase {
    private func open(_ extra: [String] = []) {
        launch(tab: "pgc", extra: ["-pgcTimetable"] + extra)
        waitFor("screen.pgcTimetable")
    }

    /// Opens on today, with focus on its first episode; a published episode plays and focus returns.
    func testOpensOnTodayAndPlays() {
        open()
        enterContent()
        let first = focusedIdentifier
        XCTAssertTrue(first.hasPrefix("episode."), "focus is on \(first)")
        attachScreenshot("today")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(first)
    }

    /// An episode that is not out yet opens its season instead.
    func testUpcomingEpisodeOpensSeason() {
        open()
        enterContent()
        press(.right, times: 3)
        let card = focusedIdentifier
        attachScreenshot("upcoming")
        press(.select)
        waitFor("season.follow")
        press(.menu)
        waitForDisappearance(of: "season.follow")
        assertFocused(card)
    }

    /// A card plays on Select, so its season is in the long-press menu. Back returns to the card
    /// (the second one, so this is not just the screen's default focus).
    func testLongPressOpensSeason() {
        open()
        enterContent()
        press(.right)
        let card = focusedIdentifier
        longPressSelect()
        waitFor("menu.seasonDetail", timeout: 5)
        attachScreenshot("menu")
        press(.select)
        waitFor("season.follow")
        press(.menu)
        waitForDisappearance(of: "season.follow")
        assertFocused(card)
    }

    /// Up reaches the day picker on today; Right shows the next day; Down goes into it.
    func testDayPickerChangesDay() {
        open()
        enterContent()
        let today = focusedIdentifier
        press(.up)
        XCTAssertTrue(app.buttons["今天"].exists || app.staticTexts["今天"].exists)
        attachScreenshot("picker")
        press(.right)
        settle(1)
        press(.down)
        XCTAssertNotEqual(focusedIdentifier, today, "the day did not change")
        attachScreenshot("next-day")
    }

    func testLoadingState() {
        open(["-state", "loading"])
        settle(2)
        XCTAssertFalse(element("timetable.days").exists)
        attachScreenshot("loading")
    }

    func testEmptyDay() {
        open(["-state", "empty"])
        XCTAssertTrue(app.staticTexts["这一天没有新剧集"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("empty")
    }

    func testErrorState() {
        open(["-state", "error"])
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("error")
    }
}
