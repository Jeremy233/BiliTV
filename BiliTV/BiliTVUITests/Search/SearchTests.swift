import XCTest

/// 搜索 with mock data: the empty-query screen, results of every kind, the filters, and the states.
/// Typing on the on-screen keyboard is slow, so most tests start from `-searchQuery`.
final class SearchTests: BiliTVTestCase {
    private static let resultPrefixes = ["video.", "season.", "live.", "user."]

    /// Opens the search tab, optionally with a query and a segment, and puts focus on the keyboard.
    private func openSearch(query: String? = nil, segment: String? = nil, state: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        var extra: [String] = []
        if let query { extra += ["-searchQuery", query] }
        if let segment { extra += ["-searchSegment", segment] }
        if let state { extra += ["-state", state] }
        launch(tab: "search", extra: extra)
        waitFor("screen.search", file: file, line: line)
        enterContent(file: file, line: line)
        XCTAssertTrue(keyboardHasFocus, "focus is on \(focusedElement.debugDescription), not on the keyboard", file: file, line: line)
    }

    private var keyboardHasFocus: Bool { focusedElement.elementType == .keyboard }

    private var resultHasFocus: Bool { Self.resultPrefixes.contains { focusedIdentifier.hasPrefix($0) } }

    /// The label of what has focus: segments of the segmented control have no identifier.
    private var focusedLabel: String { focusedElement.exists ? focusedElement.label : "" }

    /// The text shown on what has focus. The shared filter menus carry no label of their own, and the
    /// element that reports focus is inside the menu's button.
    private var focusedText: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.label.isEmpty { return focused.label }
        let text = focused.staticTexts.firstMatch
        return text.exists ? text.label : ""
    }

    /// The sort and duration menus are found by their text ("排序：综合排序"): the shared
    /// `FilterMenuButton` is a `Menu`, whose button carries neither a label nor an identifier.
    private func menu(_ title: String) -> XCUIElement {
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// From the keyboard, Down passes the system's suggestion row and lands on a result.
    private func enterResults(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 where !resultHasFocus { press(.down) }
        XCTAssertTrue(resultHasFocus, "focus is on '\(focusedIdentifier)' \(focusedLabel), not on a result", file: file, line: line)
    }

    // MARK: - Before typing

    func testEmptyQueryShowsTrendingAndHistory() {
        openSearch()
        waitFor("search.trending.0")
        waitFor("search.history.0")
        attachScreenshot("empty-query")
        press(.down)
        assertFocused("search.trending.0")
        attachScreenshot("trending-focused")
        press(.down)
        assertFocused("search.trending.1")
        press(.right)
        assertFocused("search.trending.6")
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("search.history."), "Right from 热搜 went to '\(focusedIdentifier)'")
        attachScreenshot("history-focused")
        for _ in 0..<4 where !keyboardHasFocus { press(.up) }
        XCTAssertTrue(keyboardHasFocus, "Up from the history did not reach the keyboard")
    }

    func testTrendingWordSearches() {
        openSearch()
        press(.down)
        assertFocused("search.trending.0")
        press(.select)
        waitFor("shelf.users")
        attachScreenshot("searched-trending")
        enterResults()
    }

    func testClearHistory() {
        openSearch()
        waitFor("search.history.0")
        let clear = waitFor("search.clearHistory")
        press(.down)
        press(.right, times: 2)
        for _ in 0..<4 where !clear.hasFocus { press(.down) }
        XCTAssertTrue(clear.hasFocus, "focus is on '\(focusedIdentifier)', not on 清除搜索历史")
        attachScreenshot("clear-focused")
        press(.select)
        waitFor("toast", timeout: 3)
        waitForDisappearance(of: "search.history.0")
        attachScreenshot("history-cleared")
    }

    // MARK: - Results

    func testOverviewResults() {
        openSearch(query: "火山")
        waitFor("shelf.users")
        attachScreenshot("overview")
        enterResults()
        assertFocused("user.101")
        attachScreenshot("overview-focused")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("season."), "Down from the uploaders went to '\(focusedIdentifier)'")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "Down from the seasons went to '\(focusedIdentifier)'")
        attachScreenshot("overview-videos")
    }

    func testEverySegment() {
        let expected = ["video": "video.", "bangumi": "season.", "film": "season.", "live": "live.", "user": "user."]
        for segment in ["video", "bangumi", "film", "live", "user"] {
            openSearch(query: "火山", segment: segment)
            enterResults()
            XCTAssertTrue(focusedIdentifier.hasPrefix(expected[segment]!), "\(segment): focus is on '\(focusedIdentifier)'")
            attachScreenshot(segment)
        }
    }

    func testVideoPlaysAndFocusReturns() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.right)
        let lockup = focusedIdentifier
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(lockup)
    }

    func testUploaderOpensAndFocusReturns() {
        openSearch(query: "火山", segment: "user")
        enterResults()
        press(.right)
        let card = focusedIdentifier
        press(.select)
        waitFor("screen.uploader")
        attachScreenshot("uploader")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused(card)
    }

    /// The uploader page is pushed; from it, a collection is pushed again.
    func testUploaderThenCollection() {
        openSearch(query: "火山", segment: "user")
        enterResults()
        let card = focusedIdentifier
        press(.select)
        waitFor("screen.uploader")
        assertFocused("uploader.follow")
        press(.down)
        press(.right)
        XCTAssertEqual(focusedLabel, "合集和系列")
        waitFor("collection.season-5000")
        press(.down)
        assertFocused("collection.season-5000")
        press(.select)
        waitFor("screen.collection")
        assertFocused("collection.playAll")
        attachScreenshot("collection")
        press(.menu)
        waitForDisappearance(of: "screen.collection")
        settle()
        assertFocused("collection.season-5000")
        // Back walks up one level at a time: to the top of the uploader page, then out of it.
        press(.menu)
        assertFocused("uploader.follow")
        press(.menu)
        waitForDisappearance(of: "screen.uploader")
        settle()
        assertFocused(card)
    }

    func testSeasonOpens() {
        openSearch(query: "火山", segment: "bangumi")
        enterResults()
        press(.select)
        waitFor("screen.season")
    }

    func testLiveRoomPlays() {
        openSearch(query: "火山", segment: "live")
        enterResults()
        assertFocused("live.7000")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("live.7000")
    }

    /// Each kind keeps its results and the one that last had focus: back from 番剧, Down lands on the
    /// video it left (in the first row, since Up passed through the rows above it).
    func testSegmentsAndFocusMemory() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.right, times: 2)
        let remembered = focusedIdentifier
        XCTAssertTrue(remembered.hasPrefix("video."))
        press(.up)
        XCTAssertEqual(focusedLabel, "视频", "Up from the first row should reach the selected segment")
        attachScreenshot("segment-focused")
        press(.right)
        XCTAssertEqual(focusedLabel, "番剧")
        waitFor("season.9000")
        attachScreenshot("switched")
        press(.left)
        XCTAssertEqual(focusedLabel, "视频")
        press(.down)
        XCTAssertEqual(focusedIdentifier, remembered, "coming back to 视频 should land where it was")
        attachScreenshot("remembered")
    }

    /// The menus sit above the right-hand columns: Up from there reaches them. Choosing an order
    /// replaces the list, and Left from the menu goes back to the selected segment without switching kinds.
    func testSortMenu() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        let first = focusedIdentifier
        press(.right, times: 3)
        press(.up)
        XCTAssertTrue(focusedText.hasPrefix("时长"), "Up from the last column went to '\(focusedIdentifier)' \(focusedText)")
        press(.left)
        XCTAssertTrue(focusedText.hasPrefix("排序"), "Left from 时长 went to '\(focusedIdentifier)' \(focusedText)")
        attachScreenshot("filter-bar")
        press(.select)
        settle(1)
        attachScreenshot("sort-menu")
        press(.down)
        press(.select)
        settle(1)
        XCTAssertTrue(menu("排序：最多播放").exists, "the sort menu does not say 最多播放")
        XCTAssertFalse(element(first).exists, "a new order should show other videos")
        XCTAssertTrue(focusedText.hasPrefix("排序"), "after choosing, focus is on '\(focusedIdentifier)' \(focusedText)")
        press(.left)
        XCTAssertEqual(focusedLabel, "视频", "Left from 排序 should land on the selected segment")
        press(.down)
        XCTAssertTrue(resultHasFocus)
        attachScreenshot("sorted")
    }

    /// Frames straight after moving from 视频 to 番剧 on the control bar: the kinds fade into each
    /// other, nothing slides or blinks (SPEC 3.5).
    func testMotionFrames() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.up)
        XCTAssertEqual(focusedLabel, "视频")
        remote.press(.right)
        for frame in 0..<5 { attachScreenshot("switch-\(frame)") }
    }

    /// The mock pages 20 videos at a time; the seventh row is on the second page.
    func testVideosPageEndlessly() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.down, times: 6)
        XCTAssertTrue(focusedIdentifier.contains("stotalrank2-"), "row 7 should come from page 2, focus is on '\(focusedIdentifier)'")
        attachScreenshot("page-2")
    }

    func testPlayPauseStartsAVideo() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.playPause)
        waitFor("player")
    }

    func testLongPressMenu() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        attachScreenshot("menu")
        press(.select)
        waitFor("toast", timeout: 3)
    }

    // MARK: - States

    /// Nothing found offers one button, which clears the word and goes back to the keyboard.
    func testNoResults() {
        openSearch(query: "不存在的词", state: "empty")
        waitFor("search.noResults")
        attachScreenshot("no-results")
        // Down passes the system's suggestion of the typed word, then reaches the one button.
        for _ in 0..<3 where focusedIdentifier != "search.retype" { press(.down) }
        assertFocused("search.retype")
        press(.select)
        waitForDisappearance(of: "search.noResults")
        settle(1)
        attachScreenshot("retyped")
    }

    /// Back walks up one level at a time (SPEC 4): from deep in the results to the top of them (the
    /// kind of result on the control bar), then out of the page's content.
    func testBackFromResultsGoesToTheTop() {
        openSearch(query: "火山", segment: "video")
        enterResults()
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        press(.menu)
        settle(1)
        attachScreenshot("back-to-top")
        XCTAssertEqual(focusedLabel, "视频",
                       "Back from the results went to '\(focusedIdentifier)' \(focusedLabel) (\(focusedElement.elementType.rawValue))")
        press(.menu)
        settle(1)
        XCTAssertTrue(keyboardHasFocus || focusedIdentifier.hasPrefix("tab."),
                      "Back from the top of the results went to '\(focusedIdentifier)' \(focusedLabel)")
        attachScreenshot("back-again")
    }

    func testError() {
        openSearch(query: "火山", state: "error")
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        attachScreenshot("error")
        for _ in 0..<3 where !retry.hasFocus { press(.down) }
        XCTAssertTrue(retry.hasFocus, "focus is on '\(focusedIdentifier)' \(focusedLabel), not on 重试")
    }

    func testLoading() {
        openSearch(query: "火山", state: "loading")
        settle(2)
        attachScreenshot("loading")
        openSearch(state: "loading")
        settle(2)
        attachScreenshot("loading-trending")
    }
}
