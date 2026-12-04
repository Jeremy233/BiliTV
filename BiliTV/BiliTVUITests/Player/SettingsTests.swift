import XCTest

/// 设置 (SPEC 6.17): every group, a menu row, a switch, and the account row in both states.
final class SettingsTests: BiliTVTestCase {
    /// In a `Form` focus lands on the row's cell, and the identifier is on the control inside it.
    private var focusedRow: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.identifier.isEmpty { return focused.identifier }
        let inner = focused.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'settings.'")).firstMatch
        return inner.exists ? inner.identifier : ""
    }

    private func assertRow(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(focusedRow, identifier, "wrong row has focus", file: file, line: line)
    }

    /// Presses Down until the row `identifier` has focus.
    private func moveDown(to identifier: String, max: Int = 16, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<max where focusedRow != identifier { press(.down) }
        assertRow(identifier, file: file, line: line)
    }

    func testEachGroup() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        attachScreenshot("account")
        for group in ["quality", "danmaku", "subtitles", "network", "about"] {
            moveDown(to: "settings.\(group)")
            settle(0.8)
            attachScreenshot(group)
        }
    }

    func testDefaultFocusIsTheAccount() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        assertRow("settings.account")
        let account = element("settings.account")
        XCTAssertTrue(account.label.contains("阿澄"), "the account row says \(account.label)")
    }

    /// 默认画质 pushes its choices; picking one comes back with the new value.
    func testQualityChoices() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        moveDown(to: "settings.quality")
        let before = element("settings.quality").label
        press(.select)
        settle(1)
        XCTAssertTrue(app.buttons["4K"].exists, "the quality choices did not open")
        attachScreenshot("quality-choices")
        press(.down, times: 2)
        press(.select)
        settle(1)
        assertRow("settings.quality")
        XCTAssertNotEqual(element("settings.quality").label, before, "the quality did not change")
        attachScreenshot("quality-changed")
        // Settings persist on the shared simulators: put the default back.
        press(.select)
        settle(1)
        press(.up, times: 8)
        press(.select)
        settle(1)
        XCTAssertEqual(element("settings.quality").label, before, "the quality was not restored")
    }

    func testDanmakuSwitch() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        moveDown(to: "settings.danmaku")
        let before = element("settings.danmaku").label
        press(.select)
        settle(0.5)
        XCTAssertNotEqual(element("settings.danmaku").label, before, "the switch did not change")
        press(.select)
    }

    func testLoggedOutOffersLogin() {
        launch(tab: "settings", extra: ["-loggedOut"])
        waitFor("screen.settings")
        enterContent()
        let account = element("settings.account")
        XCTAssertTrue(account.label.contains("扫码登录"), "the account row says \(account.label)")
        attachScreenshot("logged-out")
        press(.select)
        waitFor("screen.login")
    }
}
