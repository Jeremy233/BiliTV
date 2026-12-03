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
        assertFocus(startsWith: "video.")
        press(.down)
        assertFocus(startsWith: "video.")
        press(.left)
        assertFocus(startsWith: "video.")
        press(.up)
        assertFocused(firstHot)
        press(.up)
        assertSegmentFocused("综合热门")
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

    /// A segment keeps its place: after looking at two others, Down lands where the user left it.
    func testSegmentKeepsItsPlace() {
        open()
        press(.down)
        press(.right)
        let left = focusedIdentifier
        press(.up, times: 2)
        assertSegmentFocused("综合热门")
        press(.right)
        assertSegmentFocused("每周必看")
        settle(1)
        press(.right)
        assertSegmentFocused("入站必刷")
        settle(1)
        press(.left, times: 2)
        assertSegmentFocused("综合热门")
        settle(1)
        press(.down)
        assertFocused(left)
    }

    /// 每周必看: the issue title with its menu; picking an older issue loads it.
    func testWeeklyIssueMenu() {
        open("weekly")
        assertFocus(startsWith: "video.")
        waitForText("第 401 期")
        attachScreenshot("weekly")
        press(.up)
        assertFocused("popular.issues")
        press(.select)
        settle(1)
        attachScreenshot("issue-menu")
        press(.down)
        press(.select)
        waitForText("第 400 期")
        attachScreenshot("issue-400")
    }

    func testMustWatch() {
        open("mustWatch")
        assertFocus(startsWith: "video.")
        waitForText("这些视频在站内被一遍遍翻出来，每一个都值得一看。")
        attachScreenshot("must-watch")
    }

    func testMusicChart() {
        open("music")
        assertFocus(startsWith: "video.")
        waitForText("全站音乐榜")
        attachScreenshot("music")
    }

    /// 排行榜: the podium and the grid; the tab row switches rankings, and the film ranking shows
    /// posters that open the season.
    func testRankingTabsAndPosters() {
        open("ranking")
        assertFocus(startsWith: "video.")
        attachScreenshot("ranking")
        press(.up)
        assertFocused("rankingTab.all")
        press(.right, times: 4)
        assertFocused("rankingTab.movie")
        press(.select)
        settle(1)
        press(.down)
        assertFocus(startsWith: "season.")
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
        assertFocus(startsWith: "season.")
        attachScreenshot("film-ranking")
    }

    func testLoadingState() {
        launch(tab: "popular", extra: ["-state", "loading"])
        waitFor("screen.popular")
        settle(2)
        attachScreenshot("loading")
        enterContent()
        assertSegmentFocused("综合热门")
    }

    func testEmptyState() {
        open(nil, ["-state", "empty"])
        waitForText("暂时没有热门视频")
        XCTAssertEqual(focusedLabel, "刷新")
        attachScreenshot("empty")
    }

    func testErrorState() {
        open(nil, ["-state", "error"])
        waitForText(containing: "错误码 -500")
        XCTAssertEqual(focusedLabel, "重试")
        attachScreenshot("error")
    }
}
