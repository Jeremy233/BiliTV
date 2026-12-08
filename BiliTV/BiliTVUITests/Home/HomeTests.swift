import XCTest

/// The home screen with the remote: the hero and the first row that drives it, the focus path down
/// through the shelves into the grid and back, Back and ⏯, playback, the long-press menus, and every
/// state.
///
/// Mock data (`Services/Home/HomeMocks.swift`): the first row holds `video.BV1mock0000`…`0004` and
/// `episode.9701`; the shelves hold ids containing `follow`, `later` and `live.70xx`; grid ids contain `rec`.
final class HomeTests: BiliTVTestCase {
    /// The titles of the first five items of the first row (`MockCatalog.videos`).
    private let titles = ["在世界尽头的火山岛住七天", "阿尔卑斯的清晨，一个人走完十四公里", "凌晨三点的城市，还醒着的人",
                          "把一碗面拆开讲：汤头、碱水和火候", "极光猎人日记：零下三十度等一道绿光"]

    /// Focus starts on the first item of the first row and the hero shows it. The hero follows focus
    /// along the row once focus rests, and ends with the episode; Left from the first item opens the sidebar.
    func testHeroFollowsFirstRow() {
        launch()
        waitFor("home.hero")
        enterContent()
        assertFocused("video.BV1mock0000")
        XCTAssertEqual(heroTitle, titles[0])
        assertPageAtTop()
        attachScreenshot("hero-first")
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        assertHeroArrives(at: titles[2])
        assertPageAtTop()
        attachScreenshot("hero-third")
        press(.left)
        assertFocused("video.BV1mock0001")
        press(.right, times: 4)
        assertFocused("episode.9701")
        assertHeroArrives(at: "星海旅人 第二季")
        attachScreenshot("hero-episode")
        press(.right)
        assertFocused("episode.9701")
        press(.left, times: 5)
        assertFocused("video.BV1mock0000")
        press(.left)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Left from the first item went to \(focusedIdentifier), not the sidebar")
    }

    /// Skimming along the first row and leaving it before focus rests leaves the hero as it was, and
    /// below the first row the hero no longer changes.
    func testSkimmingLeavesTheHero() {
        launch()
        waitFor("home.hero")
        enterContent()
        assertFocused("video.BV1mock0000")
        remote.press(.right)
        settle(0.15)
        remote.press(.right)
        settle(0.15)
        remote.press(.down)
        settle(1.5)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from the first row went to \(focusedIdentifier)")
        XCTAssertEqual(heroTitle, titles[0], "the hero followed focus that never rested on its item")
        attachScreenshot("below-first-row")
    }

    /// Down from the first row through every shelf into the grid, and Up all the way back to the item
    /// the hero shows, with the page back at its top.
    func testFocusPathDownAndUp() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.right)
        assertFocused("video.BV1mock0001")
        assertHeroArrives(at: titles[1])
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from the first row went to \(focusedIdentifier)")
        attachScreenshot("shelf-following")
        press(.up)
        assertFocused("video.BV1mock0001")
        assertPageAtTop()
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.contains("later"), "focus is on \(focusedIdentifier), not in 稍后再看")
        attachScreenshot("shelf-watch-later")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "focus is on \(focusedIdentifier), not on a live avatar")
        attachScreenshot("live-avatar")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        attachScreenshot("grid")
        press(.down, times: 2)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        attachScreenshot("grid-scrolled")
        press(.up, times: 3)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "Up from the grid went to \(focusedIdentifier)")
        press(.up)
        XCTAssertTrue(focusedIdentifier.contains("later"), "Up from the live row went to \(focusedIdentifier)")
        press(.up)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Up from 稍后再看 went to \(focusedIdentifier)")
        press(.up)
        assertFocused("video.BV1mock0001")
        XCTAssertEqual(heroTitle, titles[1])
        assertPageAtTop()
        attachScreenshot("back-in-first-row")
    }

    /// Down pressed quickly from the middle of a long live shelf (thirty streamers: the shelf is lazy)
    /// goes on into the grid.
    func testQuickDownFromALongLiveRowReachesTheGrid() {
        launch(extra: ["-homeManyLive"])
        waitFor("home.hero")
        enterContent()
        press(.down, times: 3)
        press(.right, times: 4)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live."), "focus is on \(focusedIdentifier), not on a live avatar")
        for _ in 0..<3 { remote.press(.down) }
        settle(1.5)
        attachScreenshot("quick-down-from-long-live-row")
        XCTAssertTrue(focusedIdentifier.contains("rec"), "quick Down from the live row stopped on \(focusedIdentifier)")
    }

    /// Down flicked as fast as a thumb goes (`pressQuickly`) gets into the grid, from the live row and
    /// from the first row. It can stop a few rows short of where the same presses made one at a time
    /// go: the grid is lazy, and builds its rows only as the page scrolls toward them. Built whole, the
    /// grid kept up with the flick but scrolled worse on the Apple TV and kept more memory
    /// (ARCHITECTURE.md, Focus).
    func testFlickedDownReachesTheGrid() {
        for (shelves, presses) in [(3, 3), (0, 6), (0, 9)] {
            launch()
            waitFor("home.hero")
            enterContent()
            press(.down, times: shelves)
            pressQuickly(.down, times: presses)
            settle(2)
            attachScreenshot("flicked-\(shelves)-\(presses)")
            XCTAssertTrue(focusedIdentifier.contains("rec"), "\(presses) Downs flicked after \(shelves) stopped on \(focusedIdentifier), not in the grid")
        }
    }

    /// Up from the start of a shelf lands on the item the hero shows, not on the item straight above.
    func testUpFromShelfLandsOnHeroItem() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.right, times: 2)
        assertFocused("video.BV1mock0002")
        press(.down)
        press(.left, times: 2)
        assertFocused("video.BV1mock0005follow5")
        press(.up)
        assertFocused("video.BV1mock0002")
    }

    /// SPEC 4: Back below the first row brings focus back to the item the hero shows, with the page at
    /// its top; only the next Back opens the sidebar.
    func testBackReturnsToFirstRowBeforeTheSidebar() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.right)
        assertHeroArrives(at: titles[1])
        press(.down, times: 5)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        press(.menu)
        settle(0.6)
        assertFocused("video.BV1mock0001")
        assertPageAtTop()
        attachScreenshot("back-to-first-row")
        XCTAssertEqual(app.state, .runningForeground)
        press(.menu)
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back in the first row went to \(focusedIdentifier), not the sidebar")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Select resumes the focused item in the player; Menu comes back to the same item.
    func testFirstRowPlaysAndReturns() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.right)
        press(.select)
        waitFor("player")
        attachScreenshot("player")
        closePlayer()
        assertFocused("video.BV1mock0001")
        attachScreenshot("returned")
    }

    /// The long-press menu of a first-row video has 从头播放, which plays.
    func testFirstRowMenuRestarts() {
        launch()
        waitFor("home.hero")
        enterContent()
        longPressSelect()
        waitFor("menu.restart", timeout: 5)
        XCTAssertTrue(element("menu.detail").exists)
        attachScreenshot("first-row-menu")
        press(.down, times: 4)
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused("video.BV1mock0000")
    }

    /// The long-press menu of an episode in the first row leads to its season and has 从头播放.
    func testEpisodeMenu() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.right, times: 5)
        assertFocused("episode.9701")
        longPressSelect()
        waitFor("menu.season", timeout: 5)
        XCTAssertTrue(element("menu.restart").exists)
        attachScreenshot("episode-menu")
        press(.menu)
        settle()
        assertFocused("episode.9701")
    }

    /// 不感兴趣 in the grid folds the card away; the next one takes its place and focus.
    func testNotInterestedCollapsesAndFills() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.down, times: 4)
        let dismissed = focusedIdentifier
        XCTAssertTrue(dismissed.contains("rec"), "focus is on \(dismissed), not in the grid")
        longPressSelect()
        waitFor("menu.dislike", timeout: 5)
        attachScreenshot("grid-menu")
        press(.down, times: 4)
        press(.select)
        waitFor("toast", timeout: 3)
        settle(1)
        XCTAssertFalse(element(dismissed).exists, "\(dismissed) is still on screen")
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus went to \(focusedIdentifier)")
        attachScreenshot("grid-dismissed")
    }

    /// 不感兴趣 on the last card of a row: the next card moves up from the row below into its place
    /// and keeps focus. (When the grid's first rows were built apart from the rest, it was rebuilt
    /// as it moved up, and focus fell back to the top of the page.)
    func testNotInterestedAtTheEndOfARow() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.down, times: 7)
        press(.right, times: 3)
        let dismissed = focusedIdentifier
        XCTAssertEqual(dismissed, "video.BV1mock0020rec1-20", "focus is not on the last card of the grid's fourth row")
        longPressSelect()
        waitFor("menu.dislike", timeout: 5)
        press(.down, times: 4)
        press(.select)
        waitFor("toast", timeout: 3)
        settle(1)
        XCTAssertFalse(element(dismissed).exists, "\(dismissed) is still on screen")
        attachScreenshot("dismissed-at-the-end-of-a-row")
        assertFocused("video.BV1mock0021rec1-21")
    }

    /// A live avatar plays its room; Menu comes back to the avatar.
    func testLiveAvatarPlaysRoom() {
        launch()
        waitFor("shelf.live")
        enterContent()
        press(.down, times: 3)
        let avatar = focusedIdentifier
        XCTAssertTrue(avatar.hasPrefix("live."), "focus is on \(avatar)")
        press(.select)
        waitFor("player")
        closePlayer()
        assertFocused(avatar)
    }

    /// The trailing card of 关注更新 opens 动态; Menu comes back to it.
    func testShelfTrailingCardOpensList() {
        launch()
        waitFor("shelf.following")
        enterContent()
        press(.down)
        press(.right, times: 12)
        assertFocused("home.followingAll")
        attachScreenshot("following-all")
        press(.select)
        waitFor("screen.following")
        press(.menu)
        waitForDisappearance(of: "screen.following")
        settle()
        assertFocused("home.followingAll")
    }

    /// ⏯ in the first row brings a new batch; down in the grid it goes back to the item the hero shows.
    func testPlayPause() {
        launch()
        waitFor("home.hero")
        enterContent()
        press(.playPause)
        waitFor("toast", timeout: 3)
        attachScreenshot("shuffled")
        assertFocused("video.BV1mock0000")
        press(.down, times: 5)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "focus is on \(focusedIdentifier), not in the grid")
        press(.playPause)
        settle(1)
        assertFocused("video.BV1mock0000")
        assertPageAtTop()
        attachScreenshot("back-to-top")
    }

    // MARK: - States

    /// Signed out: recommendations in the first row, 扫码登录 under the hero's text, no shelves that need
    /// an account. Up from the row reaches 扫码登录 and Down comes back to the item the hero shows.
    func testLoggedOut() {
        launch(extra: ["-loggedOut"])
        waitFor("home.login")
        enterContent()
        let first = focusedIdentifier
        XCTAssertTrue(first.contains("rec"), "default focus is on \(first), not on the first recommendation")
        XCTAssertFalse(element("shelf.following").exists)
        XCTAssertFalse(element("shelf.watchLater").exists)
        attachScreenshot("logged-out")
        press(.right, times: 2)
        let third = focusedIdentifier
        settle(1)
        press(.up)
        assertFocused("home.login")
        attachScreenshot("logged-out-login")
        press(.down)
        assertFocused(third)
    }

    /// Nothing to resume: the next section in the layout, 关注更新, is the first row, and 稍后再看 comes
    /// after it.
    func testNothingToResumeTheNextSectionLeads() {
        launch(extra: ["-homeNoResume"])
        waitFor("home.hero")
        enterContent()
        XCTAssertTrue(focusedIdentifier.contains("follow"), "the first row shows \(focusedIdentifier), not 关注更新")
        XCTAssertTrue(heroKicker.hasPrefix("关注更新"), "the hero says \(heroKicker)")
        XCTAssertFalse(element("shelf.following").exists, "关注更新 is both the first row and a shelf")
        attachScreenshot("no-resume")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("later"), "Down from the first row went to \(focusedIdentifier)")
    }

    /// 为你推荐 first: recommendations in the first row, 继续观看 as a row under it, and no grid, as
    /// 为你推荐 is not last. 不感兴趣 there brings the next card into the gap with focus and the hero on
    /// it; ⏯ brings a new batch into the row.
    func testRecommendationsLeading() {
        launch(extra: ["-homeLayout", "recommended,resume,following,watchLater,live"])
        waitFor("home.hero")
        enterContent()
        let first = focusedIdentifier
        XCTAssertTrue(first.contains("rec"), "the first row shows \(first), not a recommendation")
        XCTAssertTrue(heroKicker.hasPrefix("为你推荐"), "the hero says \(heroKicker)")
        attachScreenshot("recommended-first")
        longPressSelect()
        waitFor("menu.dislike", timeout: 5)
        press(.down, times: 4)
        press(.select)
        settle(1.5)
        XCTAssertFalse(element(first).exists, "\(first) is still in the first row")
        let next = focusedIdentifier
        XCTAssertTrue(next.contains("rec"), "focus went to \(next)")
        XCTAssertTrue(isInFirstRow(next), "\(next) is not in the first row")
        press(.playPause)
        settle(1.5)
        XCTAssertTrue(isInFirstRow(focusedIdentifier), "after 换一批 focus is on \(focusedIdentifier), not in the first row")
        XCTAssertNotEqual(focusedIdentifier, next, "the first row did not get a new batch")
        press(.down)
        XCTAssertTrue(element("shelf.resume").exists, "继续观看 is not a row under the first")
        XCTAssertTrue(isIn("shelf.resume", focusedIdentifier), "Down from the first row went to \(focusedIdentifier), not 继续观看")
        XCTAssertFalse(element("home.recommendations").exists, "为你推荐 is not last but the grid is there")
        attachScreenshot("resume-as-row")
    }

    /// 为你推荐 in the middle: a row of recommendations ending in 换一批, with the sections after it
    /// below it; sections turned off do not show.
    func testRecommendationsAsARow() {
        launch(extra: ["-homeLayout", "resume,recommended,following,~watchLater,~live"])
        waitFor("home.hero")
        enterContent()
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("rec"), "Down from the first row went to \(focusedIdentifier), not 为你推荐")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from 为你推荐 went to \(focusedIdentifier), not 关注更新")
        XCTAssertFalse(element("shelf.watchLater").exists, "稍后再看 is off but shows")
        XCTAssertFalse(element("shelf.live").exists, "正在直播 is off but shows")
        XCTAssertFalse(element("home.recommendations").exists, "为你推荐 is a row and a grid")
        attachScreenshot("recommended-row")
        press(.up)
        press(.right, times: 13)
        assertFocused("home.recommendedShuffle")
    }

    /// The shelves arriving after the first row and the recommendations (as the followed uploaders'
    /// feed often does): until they are in, nothing below the first row takes focus, so Down cannot
    /// go on into the grid and have the shelves appear above it, throwing the page back up.
    func testLateShelvesHoldWhatIsBelowThem() {
        launch(extra: ["-homeSlowShelves", "12", "-homePatience", "30"])
        waitFor("home.hero")
        enterContent()
        let first = focusedIdentifier
        XCTAssertFalse(element("home.recommendations").exists, "the grid shows before the shelves above it")
        press(.down)
        XCTAssertEqual(focusedIdentifier, first, "Down left the first row before the rows under it were in")
        attachScreenshot("waiting-for-shelves")
        waitFor("shelf.following", timeout: 15)
        settle(1)
        // Down with nothing to focus below scrolled the page to the placeholders; the shelves come in
        // where they were, and focus has not moved.
        assertFocused(first)
        attachScreenshot("shelves-in")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from the first row went to \(focusedIdentifier)")
    }

    /// Shelves that take longer than the page waits (5 s) are left out, and the grid comes up under
    /// the first row. When they do arrive with focus in the grid, nothing moves; they take their
    /// place once focus is back in the first row.
    func testShelvesLaterThanThePageWaitsComeInAtTheTop() {
        launch(extra: ["-homeSlowShelves", "14"])
        waitFor("home.hero")
        enterContent()
        let deadline = Date().addingTimeInterval(10)
        while !element("home.recommendations").exists, Date() < deadline { settle(0.5) }
        XCTAssertFalse(element("shelf.following").exists)
        press(.down)
        let inGrid = focusedIdentifier
        XCTAssertTrue(inGrid.contains("rec"), "Down from the first row went to \(inGrid), not the grid")
        // The shelves arrive while focus is in the grid.
        settle(10)
        assertFocused(inGrid)
        XCTAssertFalse(element("shelf.following").exists, "the late shelves came in above focus")
        press(.menu)
        settle(1)
        XCTAssertTrue(element("shelf.following").waitForExistence(timeout: 3), "the late shelves did not come in at the top")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "Down from the first row went to \(focusedIdentifier)")
    }

    func testLoading() {
        launch(extra: ["-state", "loading"])
        waitFor("screen.home")
        waitFor("home.loading")
        settle(2)
        attachScreenshot("loading")
    }

    func testError() {
        launch(extra: ["-state", "error"])
        waitFor("home.error")
        enterContent()
        XCTAssertTrue(app.buttons["重试"].exists)
        attachScreenshot("error")
    }

    func testEmpty() {
        launch(extra: ["-state", "empty"])
        waitFor("home.empty")
        enterContent()
        attachScreenshot("empty")
    }

    // MARK: - Helpers

    /// The line over the hero's title: "继续观看 · …", "关注更新 · …", "为你推荐".
    private var heroKicker: String {
        let texts = element("home.hero").staticTexts.allElementsBoundByIndex.map(\.label)
        guard let index = texts.firstIndex(where: { ["继续观看", "关注更新", "稍后再看", "为你推荐"].contains($0) }) else { return "" }
        return texts[index...].prefix(3).joined(separator: " ")
    }

    /// The title the hero shows, on one line.
    private var heroTitle: String {
        element("home.heroTitle").label.replacingOccurrences(of: "\n", with: "")
    }

    /// The hero shows `title` once focus has rested on its item (0.6 s, then a 0.35 s fade).
    private func assertHeroArrives(at title: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while heroTitle != title, Date() < deadline { settle(0.2) }
        XCTAssertEqual(heroTitle, title, "the hero does not show the focused item", file: file, line: line)
    }

    /// The page is at its top, with the hero's text in view: the first row's covers start 540 pt from
    /// the top of the screen, as at launch.
    private func assertPageAtTop(file: StaticString = #filePath, line: UInt = #line) {
        let top = element("video.BV1mock0000").frame.minY
        XCTAssertEqual(top, 540, accuracy: 12, "the first row starts at y \(top): the page is not at its top", file: file, line: line)
    }

    private func isInFirstRow(_ identifier: String) -> Bool { isIn("home.firstRow", identifier) }

    private func isIn(_ container: String, _ identifier: String) -> Bool {
        element(container).descendants(matching: .any).matching(identifier: identifier).firstMatch.exists
    }
}
