import XCTest

/// The QR login (SPEC 6.16). `-loginState` holds it in one state; without it the mock flow runs:
/// waiting, scanned after about 6 s, success after about 12 s.
final class LoginTests: BiliTVTestCase {
    private func status() -> String { element("login.status").label }

    /// Waits until the status line says `text`.
    private func waitForStatus(_ text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let says = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element("login.status"))
        XCTAssertEqual(XCTWaiter().wait(for: [says], timeout: timeout), .completed, "the status says \(status()), not \(text)",
                       file: file, line: line)
    }

    /// Opens 设置 signed out, with focus on 扫码登录.
    private func openSignedOutSettings(file: StaticString = #filePath, line: UInt = #line) {
        launch(tab: "settings", extra: ["-loggedOut"])
        waitFor("settings.signIn", file: file, line: line)
        enterContent(file: file, line: line)
        assertFocused("settings.signIn", file: file, line: line)
    }

    /// Focuses a button of the open confirmation (取消 comes first and has focus).
    private func focusDialogButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.sheets.firstMatch.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the confirmation has no \(title)", file: file, line: line)
        for _ in 0..<2 where !button.hasFocus { press(.left) }
        for _ in 0..<2 where !button.hasFocus { press(.right) }
        XCTAssertTrue(button.hasFocus, "\(title) does not take focus", file: file, line: line)
    }

    func testEveryHeldState() {
        let states: [(String, String)] = [
            ("waiting", "等待扫码"),
            ("scanned", "已扫码，请在手机上确认"),
            ("expired", "二维码已过期，正在刷新…"),
        ]
        for (state, text) in states {
            launch(route: "login", extra: ["-loginState", state])
            waitFor("screen.login")
            waitFor("login.qr")
            waitForStatus(text)
            enterContent()
            assertFocused("login.refresh")
            settle(0.8)
            attachScreenshot(state)
        }

        launch(route: "login", extra: ["-loginState", "success"])
        waitFor("screen.login")
        waitFor("login.welcome", timeout: 10)
        XCTAssertTrue(app.staticTexts["欢迎回来，阿澄"].exists, "no greeting")
        settle(1)
        attachScreenshot("success")
    }

    func testLoadingAndFailure() {
        launch(route: "login", extra: ["-loginState", "waiting", "-state", "loading"])
        waitFor("screen.login")
        waitForStatus("正在获取二维码")
        settle(0.8)
        attachScreenshot("loading")

        launch(route: "login", extra: ["-loginState", "waiting", "-state", "error"])
        waitFor("screen.login")
        waitFor("login.retry")
        waitForStatus("-500")
        enterContent()
        assertFocused("login.retry")
        settle(0.8)
        attachScreenshot("failed")
    }

    /// From a page's signed-out state through the whole mock flow: the sheet greets, closes by
    /// itself, and the page underneath shows the account, with focus on its first row.
    func testLoginFromALoggedOutPage() {
        openSignedOutSettings()
        press(.select)
        waitFor("screen.login")
        attachScreenshot("sheet")
        waitForStatus("已扫码，请在手机上确认", timeout: 12)
        attachScreenshot("scanned")
        waitFor("login.welcome", timeout: 12)
        attachScreenshot("welcome")
        waitForDisappearance(of: "screen.login", timeout: 8)
        waitFor("settings.following")
        settle(1)
        XCTAssertTrue(element("settings.account").label.contains("阿澄"), "the account says \(element("settings.account").label)")
        assertFocused("settings.following")
        attachScreenshot("settings-after-login")
    }

    /// 取消 and Back both close the sheet, and focus is back on the row that opened it (SPEC 4).
    func testCancelClosesTheSheet() {
        openSignedOutSettings()
        press(.select)
        waitFor("screen.login")
        enterContent()
        press(.right)
        assertFocused("login.cancel")
        press(.select)
        waitForDisappearance(of: "screen.login")
        settle(0.6)
        assertFocused("settings.signIn")

        press(.select)
        waitFor("screen.login")
        settle(0.6)
        press(.menu)
        waitForDisappearance(of: "screen.login")
        settle(0.6)
        assertFocused("settings.signIn")
    }

    /// Opened while signed in, the sheet shows the account and can sign out, which leads to a new code.
    func testSignedInShowsTheAccount() {
        launch(route: "login")
        waitFor("screen.login")
        waitFor("login.account")
        enterContent()
        assertFocused("login.done")
        settle(0.8)
        attachScreenshot("account")
        press(.right)
        assertFocused("login.signOut")
        press(.select)
        focusDialogButton("退出登录")
        attachScreenshot("sign-out-confirmation")
        press(.select)
        waitFor("login.qr", timeout: 8)
        XCTAssertTrue(status().contains("等待扫码") || status().contains("正在获取"), "the status says \(status())")
    }
}
