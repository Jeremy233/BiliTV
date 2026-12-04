import XCTest

/// 热门 (SPEC 6.3): the five segments, the issue menu of 每周必看, the ranking tabs with their
/// posters, and the states.
final class PopularTests: BiliTVTestCase {
    private let firstHot = "video.BV1mock0000hot0"

    private func open(_ segment: String? = nil, _ extra: [String] = []) {
        launch(tab: "popular", extra: (segment.map { ["-popularSegment", $0] } ?? []) + extra)
        waitFor("screen.popular")
        enterContent()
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
        press(.right)
        assertDiscoverSegment("入站必刷")
        settle(1)
        press(.left, times: 2)
        assertDiscoverSegment("综合热门")
        settle(1)
        press(.down)
        assertFocused(left)
    }

    /// 每周必看: the issue title with its menu; picking an older issue loads it.
    func testWeeklyIssueMenu() {
        open("weekly")
        assertDiscoverFocus(startsWith: "video.")
        waitForDiscoverText("第 401 期")
        attachScreenshot("weekly")
        // Up reaches the 往期 menu beside the title; its items are the latest issues first.
        press(.up)
        press(.select)
        // Menu items are cells, not buttons, in the accessibility tree.
        let older = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "第 400 期")).firstMatch
        XCTAssertTrue(older.waitForExistence(timeout: 5), "the issue menu did not open")
        attachScreenshot("issue-menu")
        press(.down)
        press(.select)
        waitForDiscoverText("第 400 期")
        attachScreenshot("issue-400")
    }

    func testMustWatch() {
        open("mustWatch")
        assertDiscoverFocus(startsWith: "video.")
        waitForDiscoverText("这些视频在站内被一遍遍翻出来，每一个都值得一看。")
        attachScreenshot("must-watch")
    }

    func testMusicChart() {
        open("music")
        assertDiscoverFocus(startsWith: "video.")
        waitForDiscoverText("全站音乐榜")
        attachScreenshot("music")
    }

    /// 排行榜: the podium and the grid; the tab row switches rankings, and the film ranking shows
    /// posters that open the season.
    func testRankingTabsAndPosters() {
        open("ranking")
        assertDiscoverFocus(startsWith: "video.")
        attachScreenshot("ranking")
        press(.up)
        assertFocused("rankingTab.all")
        press(.right, times: 4)
        assertFocused("rankingTab.movie")
        press(.select)
        settle(1)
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
