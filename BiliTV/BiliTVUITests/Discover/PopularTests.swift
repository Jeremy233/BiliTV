import XCTest

/// 热门 (SPEC 6.3): the five segments in the control bar, the 期数 menus of 每周必看 and 音乐榜, the
/// 分类 menu of 排行榜 with its posters, and the states.
final class PopularTests: BiliTVTestCase {
    private let firstHot = "video.BV1mock0000hot0"

    private func open(_ segment: String? = nil, _ extra: [String] = []) {
        launch(tab: "popular", extra: (segment.map { ["-popularSegment", $0] } ?? []) + extra)
        waitFor("screen.popular")
        enterContent()
    }

    /// Presses Down until the menu that is open has focus on the item `label`, and picks it. A menu
    /// item's title is a static text inside the focused cell.
    private func pickMenuItem(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 where !focusedElement.staticTexts[label].exists { press(.down) }
        XCTAssertTrue(focusedElement.staticTexts[label].exists, "the menu has no item \(label)", file: file, line: line)
        press(.select)
    }

    func testFocusStartsOnTheFirstVideo() {
        open()
        assertFocused(firstHot)
        attachScreenshot("hot")
    }

    func testMovesFromTheFirstVideo() {
        open()
        press(.right)
        assertDiscoverFocus(startsWith: "video.")
        press(.down)
        assertDiscoverFocus(startsWith: "video.")
        press(.left)
        assertDiscoverFocus(startsWith: "video.")
        press(.up)
        assertFocused(firstHot)
        press(.up)
        assertDiscoverSegment("综合热门")
        press(.down)
        assertFocused(firstHot)
        // The picker keeps Left to itself; the first column opens the sidebar.
        openSidebar()
        assertFocused("tab.popular")
    }

    func testSelectPlaysAndFocusComesBack() {
        open()
        press(.right)
        let video = focusedIdentifier
        press(.select)
        waitFor("player")
        closePlayer()
        waitForFocus()
        assertFocused(video)
    }

    func testLongPressMenu() {
        open()
        longPressSelect()
        waitFor("menu.watchLater", timeout: 5)
        attachScreenshot("menu")
        press(.menu)
        waitForDisappearance(of: "menu.watchLater", timeout: 5)
        assertFocused(firstHot)
    }

    /// SPEC 4: further down the page, Back first goes to the top of the page; from there it opens
    /// the sidebar.
    func testBackGoesToTheTopFirst() {
        open()
        press(.down, times: 3)
        assertDiscoverFocus(startsWith: "video.")
        XCTAssertNotEqual(focusedIdentifier, firstHot)
        press(.menu)
        assertFocused(firstHot)
        attachScreenshot("back-to-top")
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back at the top does not open the sidebar")
    }

    /// A segment keeps its place: after looking at two others, Down lands on the item focus left
    /// from, not on the item nearest the picker.
    func testSegmentKeepsItsPlace() {
        open()
        press(.down)
        press(.right)
        press(.up)
        let left = focusedIdentifier
        XCTAssertEqual(left, "video.BV1mock0001hot1")
        press(.up)
        assertDiscoverSegment("综合热门")
        press(.right)
        assertDiscoverSegment("每周必看")
        settle(1)
        attachScreenshot("weekly-from-picker")
        press(.right)
        assertDiscoverSegment("入站必刷")
        settle(1)
        press(.left, times: 2)
        assertDiscoverSegment("综合热门")
        settle(1)
        press(.down)
        assertFocused(left)
    }

    /// 每周必看: the issue's title and week over its videos, and the 期数 menu at the right of the
    /// control bar, reached from the last column; picking an older issue loads it.
    func testWeeklyIssueMenu() {
        open("weekly")
        assertDiscoverFocus(startsWith: "video.")
        waitForDiscoverLabel(containing: "第 401 期")
        attachScreenshot("weekly")
        press(.right, times: 3)
        press(.up)
        assertDiscoverMenuFocused("popular.issues")
        press(.select)
        // Menu items are cells, not buttons, in the accessibility tree.
        let older = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "第 400 期")).firstMatch
        XCTAssertTrue(older.waitForExistence(timeout: 5), "the issue menu did not open")
        attachScreenshot("issue-menu")
        pickMenuItem(older.label)
        settle(1)
        XCTAssertEqual(discoverMenuTitle("popular.issues"), "期数：第 400 期")
        press(.down)
        assertDiscoverFocus(startsWith: "video.BV1mock")
        XCTAssertTrue(focusedIdentifier.contains("w400-"), "Down did not land in issue 400: \(focusedIdentifier)")
        attachScreenshot("issue-400")
    }

    /// 入站必刷: each video says what it achieved.
    func testMustWatch() {
        open("mustWatch")
        assertDiscoverFocus(startsWith: "video.")
        waitForDiscoverText(containing: "弹幕数突破百万")
        attachScreenshot("must-watch")
    }

    /// 音乐榜: the songs ranked with their numerals, the issue in the control bar.
    func testMusicChart() {
        open("music")
        assertDiscoverFocus(startsWith: "video.")
        XCTAssertEqual(focusedElement.value as? String, "第 1 名")
        waitForDiscoverText("海边的信")
        XCTAssertEqual(discoverMenuTitle("popular.issues"), "期数：第 233 期")
        attachScreenshot("music")
    }

    /// 排行榜: three to a row with the rank beside each; the 分类 menu switches rankings, and the
    /// film ranking shows posters that open the season.
    func testRankingTabsAndPosters() {
        open("ranking")
        assertDiscoverFocus(startsWith: "video.")
        XCTAssertEqual(focusedElement.value as? String, "第 1 名")
        attachScreenshot("ranking")
        press(.right, times: 2)
        press(.up)
        assertDiscoverMenuFocused("popular.ranking")
        press(.select)
        settle(1)
        attachScreenshot("ranking-menu")
        pickMenuItem("电影")
        settle(1)
        XCTAssertEqual(discoverMenuTitle("popular.ranking"), "分类：电影")
        press(.down)
        assertDiscoverFocus(startsWith: "season.")
        let poster = focusedIdentifier
        attachScreenshot("film-ranking")
        press(.select)
        waitFor("screen.season")
        press(.menu)
        waitForDisappearance(of: "screen.season")
        settle()
        assertFocused(poster)
    }

    func testFilmRankingFromLaunch() {
        open("ranking", ["-rankingTab", "movie"])
        assertFocused("season.9000")
        press(.right)
        assertFocused("season.9001")
        press(.down)
        assertDiscoverFocus(startsWith: "season.")
        attachScreenshot("film-ranking")
    }

    func testLoadingState() {
        launch(tab: "popular", extra: ["-state", "loading"])
        waitFor("screen.popular")
        enterContent()
        assertDiscoverSegment("综合热门")
        attachScreenshot("loading")
    }

    func testEmptyState() {
        open(nil, ["-state", "empty"])
        waitForDiscoverText("暂时没有热门视频")
        assertDiscoverSegment("综合热门")
        press(.down)
        XCTAssertEqual(discoverFocusedLabel, "刷新")
        attachScreenshot("empty")
    }

    func testErrorState() {
        open(nil, ["-state", "error"])
        waitForDiscoverText(containing: "错误码 -500")
        assertDiscoverSegment("综合热门")
        press(.down)
        XCTAssertEqual(discoverFocusedLabel, "重试")
        attachScreenshot("error")
    }
}
