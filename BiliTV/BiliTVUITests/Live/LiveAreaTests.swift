import XCTest

/// A live area: the sub-area row, the grid, and the refusal logged-out viewers get.
final class LiveAreaTests: BiliTVTestCase {
    func testAnAreaChipOpensTheAreaAndMenuComesBack() {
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
        assertFocused("liveArea.sub.0")
        attachScreenshot("area")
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
        assertFocused("liveArea.sub.0")
        waitFor("live.7002")
        press(.right)
        assertFocused("liveArea.sub.123")
        press(.select)
        XCTAssertTrue(liveWaitUntil(5) { !self.element("live.7002").exists }, "手工 is still in 户外")
        waitFor("live.7003")
        attachScreenshot("sub-area")
        press(.down)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"), "focus is on \(focusedIdentifier), not in the grid")
        press(.right)
        XCTAssertTrue(focusedIdentifier.hasPrefix("live.70"))
        press(.up)
        assertFocused("liveArea.sub.123")
        press(.left)
        assertFocused("liveArea.sub.0")
    }

    func testTheRefusedListIsExplainedWithItsCode() {
        launch(tab: "live", extra: ["-liveArea", "10", "-loggedOut"])
        waitFor("screen.liveArea")
        XCTAssertTrue(app.staticTexts["分区列表暂时无法获取"].waitForExistence(timeout: 10))
        XCTAssertTrue(liveText(containing: "-352").exists)
        enterContent()
        press(.down)
        XCTAssertEqual(focusedElement.label, "重试")
        attachScreenshot("refused")
    }

    func testAnEmptySubAreaSaysSo() {
        launch(tab: "live", extra: ["-liveArea", "2:83"])
        waitFor("screen.liveArea")
        XCTAssertTrue(app.staticTexts["这个分区现在没有直播"].waitForExistence(timeout: 10))
        enterContent()
        assertFocused("liveArea.sub.83")
        attachScreenshot("empty")
    }

    func testLoadingAndError() {
        launch(tab: "live", extra: ["-liveArea", "10", "-state", "loading"])
        waitFor("screen.liveArea")
        settle(2)
        XCTAssertFalse(element("live.7002").exists)
        attachScreenshot("loading")

        launch(tab: "live", extra: ["-liveArea", "10", "-state", "error"])
        waitFor("screen.liveArea")
        XCTAssertTrue(liveText(containing: "-500").waitForExistence(timeout: 10))
        attachScreenshot("error")
    }
}
