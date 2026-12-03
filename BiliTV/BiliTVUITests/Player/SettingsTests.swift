import XCTest

/// 设置 (SPEC 6.17): every group, a menu row, a switch, and the account row in both states.
final class SettingsTests: BiliTVTestCase {
    /// Presses Down until `identifier` has focus.
    private func moveDown(to identifier: String, max: Int = 16, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<max where focusedIdentifier != identifier { press(.down) }
        assertFocused(identifier, file: file, line: line)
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
        assertFocused("settings.account")
        let account = element("settings.account")
        XCTAssertTrue(account.label.contains("阿澄"), "the account row says \(account.label)")
    }

    func testQualityMenu() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        moveDown(to: "settings.quality")
        press(.select)
        settle(1)
        attachScreenshot("quality-menu")
        XCTAssertTrue(app.buttons["4K"].exists, "the quality menu did not open")
        press(.menu)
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
