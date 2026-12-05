import XCTest

/// The index (`-tab pgc -pgcIndex <filters>`): filter menus, the sort menu and a six-column grid
/// that loads more as focus moves down.
final class PGCIndexTests: BiliTVTestCase {
    private func open(_ filters: String) {
        launch(tab: "pgc", extra: ["-pgcIndex", filters])
        waitFor("screen.pgcIndex")
    }

    /// Opened with 地区 = 日本: the filter says so and focus is on the first poster.
    func testOpensWithFilterApplied() {
        open("area=2")
        waitFor("index.filter.area")
        XCTAssertTrue(pgcText(of: "index.filter.area").contains("日本"), pgcText(of: "index.filter.area"))
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
        attachScreenshot("filtered")
    }

    /// Picking a value in a filter menu reloads the grid and leaves focus on that filter.
    func testFilterMenuKeepsFocus() {
        open("all")
        enterContent()
        let first = focusedIdentifier
        press(.up)
        for _ in 0..<4 where !pgcHasFocus(within: "index.filter.area") { press(.right) }
        pgcAssertFocus(within: "index.filter.area")
        press(.select)
        settle(1)
        attachScreenshot("filter-menu")
        press(.down, times: 2)
        press(.select)
        settle(1.5)
        pgcAssertFocus(within: "index.filter.area")
        XCTAssertFalse(pgcText(of: "index.filter.area").contains("全部"), pgcText(of: "index.filter.area"))
        press(.down)
        XCTAssertNotEqual(focusedIdentifier, first, "the grid did not change")
        attachScreenshot("filter-changed")
    }

    /// Moving down loads the next pages; a poster opens its season and Menu comes back to it.
    func testGridPagesAndOpensSeason() {
        open("all")
        enterContent()
        press(.down, times: 4)
        let poster = focusedIdentifier
        XCTAssertTrue(poster.hasPrefix("season."), "focus is on \(poster)")
        attachScreenshot("paged")
        press(.select)
        waitFor("season.follow")
        press(.menu)
        waitForDisappearance(of: "season.follow")
        assertFocused(poster)
    }

    /// Nothing matches: a message and 清除筛选, which brings the seasons back.
    func testEmptyResultOffersToClearFilters() {
        open("area=3&is_finish=0&year=[2018,2019)")
        let clear = waitFor("index.clear")
        enterContent()
        attachScreenshot("empty")
        XCTAssertTrue(clear.exists)
        for _ in 0..<3 where focusedIdentifier != "index.clear" { press(.down) }
        assertFocused("index.clear")
        press(.select)
        settle(1.5)
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "focus is on \(focusedIdentifier)")
    }

    func testLoadingState() {
        launch(tab: "pgc", extra: ["-pgcIndex", "all", "-state", "loading"])
        waitFor("screen.pgcIndex")
        settle(2)
        XCTAssertFalse(element("index.sort").exists)
        attachScreenshot("loading")
    }

    func testErrorState() {
        launch(tab: "pgc", extra: ["-pgcIndex", "all", "-state", "error"])
        waitFor("screen.pgcIndex")
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 10))
        enterContent()
        attachScreenshot("error")
    }
}
