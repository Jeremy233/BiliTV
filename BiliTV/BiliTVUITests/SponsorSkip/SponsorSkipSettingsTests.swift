import XCTest

/// 空降助手 in 设置 › 播放 (SPEC 6.20): off by default; turning it on shows the disclosure first; once
/// on, the handling mode and the kinds of segment. Settings persist on the shared simulators, so each
/// test starts from a known state (`-sponsorSkip`) and leaves 空降助手 off and automatic.
final class SponsorSkipSettingsTests: BiliTVTestCase {
    private let disclosure = "片段数据来自第三方社区数据库，开启后会把正在播放的视频编号发送给该服务。"

    /// In a `Form` focus lands on the row's cell, and the identifier is on the control inside it.
    private var focusedRow: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.identifier.isEmpty { return focused.identifier }
        let inner = focused.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'settings.' OR identifier BEGINSWITH 'sponsorSkip.'")).firstMatch
        return inner.exists ? inner.identifier : ""
    }

    private func moveDown(to identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<16 where focusedRow != identifier { press(.down) }
        XCTAssertEqual(focusedRow, identifier, "wrong row has focus", file: file, line: line)
    }

    private func moveUp(to identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<16 where focusedRow != identifier { press(.up) }
        XCTAssertEqual(focusedRow, identifier, "wrong row has focus", file: file, line: line)
    }

    /// Opens 空降助手 from the 播放 group.
    private func openSponsorSkip(_ state: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(tab: "settings", extra: ["-sponsorSkip", state])
        waitFor("screen.settings")
        enterContent()
        moveDown(to: "settings.sponsorSkip", file: file, line: line)
        press(.select)
        waitFor("sponsorSkip.enabled", file: file, line: line)
        settle(1)
    }

    /// The confirmation: a sheet with the title, the message, and 取消 and 开启 side by side.
    private var dialog: XCUIElement { app.sheets.firstMatch }

    /// Focuses a button of the confirmation. (Each of its buttons holds a button of the same name.)
    private func focusDialogButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = dialog.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the dialog has no \(title)", file: file, line: line)
        for _ in 0..<2 where !button.hasFocus { press(.left) }
        for _ in 0..<2 where !button.hasFocus { press(.right) }
        XCTAssertTrue(button.hasFocus, "\(title) does not take focus", file: file, line: line)
    }

    func testTurningOnShowsTheDisclosureFirst() {
        openSponsorSkip("off")
        XCTAssertEqual(focusedRow, "sponsorSkip.enabled")
        XCTAssertTrue(element("sponsorSkip.enabled").label.contains("关"), "空降助手 is not off")
        XCTAssertTrue(app.staticTexts[disclosure].exists, "the disclosure is not on the screen")
        XCTAssertFalse(element("sponsorSkip.mode.automatic").exists, "the options show while it is off")
        attachScreenshot("off")

        // 取消 leaves it off.
        press(.select)
        focusDialogButton("取消")
        XCTAssertTrue(dialog.staticTexts[disclosure].exists, "the dialog does not say what is sent")
        press(.select)
        settle(1)
        XCTAssertTrue(element("sponsorSkip.enabled").label.contains("关"), "取消 turned it on")

        // 开启, after the same disclosure.
        press(.select)
        focusDialogButton("开启")
        attachScreenshot("disclosure")
        press(.select)
        settle(1)
        XCTAssertTrue(element("sponsorSkip.enabled").label.contains("开"), "开启 did not turn it on")
        XCTAssertTrue(element("sponsorSkip.mode.automatic").exists, "the handling mode is missing")
        XCTAssertTrue(element("sponsorSkip.category.sponsor").label.contains("开"), "赞助广告 is not picked by default")
        for other in ["selfpromo", "intro", "outro", "interaction"] {
            XCTAssertTrue(element("sponsorSkip.category.\(other)").label.contains("关"), "\(other) is picked by default")
        }
        attachScreenshot("on")

        // Off again, without asking; the row in 播放 follows.
        press(.select)
        settle(1)
        XCTAssertTrue(element("sponsorSkip.enabled").label.contains("关"), "it did not turn off")
        press(.menu)
        settle(1)
        XCTAssertEqual(focusedRow, "settings.sponsorSkip")
        XCTAssertTrue(element("settings.sponsorSkip").label.contains("关"), "the row says \(element("settings.sponsorSkip").label)")
    }

    func testHandlingModeAndKinds() {
        openSponsorSkip("auto")
        moveDown(to: "sponsorSkip.mode.button")
        press(.select)
        moveDown(to: "sponsorSkip.category.intro")
        press(.select)
        XCTAssertTrue(element("sponsorSkip.category.intro").label.contains("开"), "片头 was not picked")
        attachScreenshot("button-mode-and-intro")
        press(.select)
        XCTAssertTrue(element("sponsorSkip.category.intro").label.contains("关"), "片头 was not unpicked")
        moveUp(to: "sponsorSkip.enabled")
        press(.menu)
        settle(1)
        XCTAssertTrue(element("settings.sponsorSkip").label.contains("只显示“跳过”按钮"),
                      "the row says \(element("settings.sponsorSkip").label)")
        attachScreenshot("row-button-mode")

        // Back to automatic.
        press(.select)
        waitFor("sponsorSkip.enabled")
        settle(1)
        moveDown(to: "sponsorSkip.mode.automatic")
        press(.select)
        moveUp(to: "sponsorSkip.enabled")
        press(.menu)
        settle(1)
        XCTAssertTrue(element("settings.sponsorSkip").label.contains("自动跳过"), "the row says \(element("settings.sponsorSkip").label)")
    }
}
