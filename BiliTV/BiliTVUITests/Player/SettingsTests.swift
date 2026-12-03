import XCTest

/// 设置 (SPEC 6.17): every group, a menu row, a switch, and the account row in both states.
final class SettingsTests: BiliTVTestCase {
    func testEachGroup() {
        for group in ["account", "playback", "danmaku", "subtitles", "network", "about"] {
            launch(tab: "settings", extra: ["-settingsGroup", group])
            waitFor("screen.settings")
            enterContent()
            settle(1)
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
        launch(tab: "settings", extra: ["-settingsGroup", "playback"])
        waitFor("screen.settings")
        enterContent()
        assertFocused("settings.quality")
        press(.select)
        settle(1)
        attachScreenshot("quality-menu")
        XCTAssertTrue(app.buttons["4K"].exists, "the quality menu did not open")
        press(.menu)
    }

    func testDanmakuSwitch() {
        launch(tab: "settings", extra: ["-settingsGroup", "danmaku"])
        waitFor("screen.settings")
        enterContent()
        assertFocused("settings.danmaku")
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
