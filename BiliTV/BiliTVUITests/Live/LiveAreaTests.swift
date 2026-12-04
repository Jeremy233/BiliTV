import XCTest

/// A live area: the sub-area filter in the control bar, the grid, and the refusal logged-out viewers get.
final class LiveAreaTests: BiliTVTestCase {
    func testAnAreaOpensOnItsFirstRoomAndMenuComesBack() {
        launch(tab: "live")
        waitFor("shelf.liveFollowed")
        enterContent()
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.area."), "focus is on \(focusedIdentifier), not on an area")
        for _ in 0..<8 where focusedIdentifier != "live.area.10" { press(.right) }
        assertFocused("live.area.10")
        press(.select)
        waitFor("screen.liveArea")
        settle()
        // Watching first: the page opens on its first room, under the filter.
        assertFocused("live.7002")
        XCTAssertTrue(app.staticTexts["生活"].exists, "the area's name is missing")
        attachScreenshot("area")
        press(.up)
        XCTAssertTrue(liveFocusedText.hasPrefix("子分区"), "Up from the grid went to \(liveFocusedText)")
        press(.down)
        let card = focusedIdentifier
        XCTAssertTrue(card.hasPrefix("live.70"), "focus is on \(card), not in the grid")
        press(.select)
        waitFor("player")
        waitForLivePlayback()
        closePlayer()
        assertFocused(card)
        press(.menu)
        waitForDisappearance(of: "screen.liveArea")
        settle()
        assertFocused("live.area.10")
    }

    func testASubAreaNarrowsTheGrid() {
        launch(tab: "live", extra: ["-liveArea", "10"])
        waitFor("screen.liveArea")
        enterContent()
        waitFor("live.7002")
        XCTAssertTrue(liveMenuButton("子分区：全部").exists, "the filter does not say 全部")
        pickSubArea("户外")
        XCTAssertTrue(liveWaitUntil(5) { !self.element("live.7002").exists }, "手工 is still in 户外")
        waitFor("live.7003")
        XCTAssertTrue(liveMenuButton("子分区：户外").exists, "the filter does not say 户外")
        attachScreenshot("sub-area")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid")
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"))
        press(.up)
        XCTAssertTrue(liveFocusedText.hasPrefix("子分区"), "Up from the grid went to \(liveFocusedText)")
    }

    func testTheRefusedListIsExplainedWithItsCode() {
        launch(tab: "live", extra: ["-liveArea", "10", "-loggedOut"])
        waitFor("screen.liveArea")
        XCTAssertTrue(app.staticTexts["分区列表暂时无法获取"].waitForExistence(timeout: 10))
        XCTAssertTrue(liveText(containing: "-352").exists)
        enterContent()
        for _ in 0..<2 where focusedElement.label != "重试" { press(.down) }
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("refused")
    }

    /// An empty sub-area offers the whole area, its one way on.
    func testAnEmptySubAreaOffersTheWholeArea() {
        launch(tab: "live", extra: ["-liveArea", "2:83"])
        waitFor("screen.liveArea")
        XCTAssertTrue(app.staticTexts["这个分区现在没有直播"].waitForExistence(timeout: 10))
        enterContent()
        for _ in 0..<2 where focusedElement.label != "看全部" { press(.down) }
        XCTAssertEqual(focusedElement.label, "看全部")
        attachScreenshot("empty")
        press(.select)
        waitFor("live.7015")
        XCTAssertTrue(liveMenuButton("子分区：全部").exists, "the filter does not say 全部")
    }

    func testLoadingAndError() {
        launch(tab: "live", extra: ["-liveArea", "10", "-state", "loading"])
        waitFor("screen.liveArea")
        // While the rooms load, focus waits on the filter, not in the sidebar (SPEC 4).
        enterContent()
        XCTAssertTrue(liveFocusedText.hasPrefix("子分区"), "focus is on \(liveFocusedText) while loading")
        settle(2)
        XCTAssertFalse(element("live.7002").exists)
        attachScreenshot("loading")

        launch(tab: "live", extra: ["-liveArea", "10", "-state", "error"])
        waitFor("screen.liveArea")
        XCTAssertTrue(liveText(containing: "-500").waitForExistence(timeout: 10))
        attachScreenshot("error")
    }

    /// Opens the sub-area filter and picks `name` in its menu.
    private func pickSubArea(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 where !liveFocusedText.hasPrefix("子分区") { press(.up) }
        XCTAssertTrue(liveFocusedText.hasPrefix("子分区"), "focus did not reach the filter", file: file, line: line)
        press(.select)
        XCTAssertTrue(liveMenuItem(name).waitForExistence(timeout: 5), "the menu has no \(name)", file: file, line: line)
        attachScreenshot("sub-area-menu")
        XCTAssertTrue(liveFocusMenuItem(name), "focus did not reach \(name) in the menu", file: file, line: line)
        press(.select)
        settle(1)
    }
}
