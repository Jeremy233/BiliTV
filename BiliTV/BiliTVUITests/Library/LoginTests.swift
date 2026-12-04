import XCTest

/// The QR login sheet. `-loginState` holds it in one state; without it the mock flow runs:
/// waiting, scanned after about 6 s, success after about 12 s.
final class LoginTests: BiliTVTestCase {
    private func status() -> String { element("login.status").label }

    /// Waits until the status line says `text`.
    private func waitForStatus(_ text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let says = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element("login.status"))
        XCTAssertEqual(XCTWaiter().wait(for: [says], timeout: timeout), .completed, "the status says \(status()), not \(text)",
                       file: file, line: line)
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
        attachScreenshot("loading")

        launch(route: "login", extra: ["-loginState", "waiting", "-state", "error"])
        waitFor("screen.login")
        waitFor("login.retry")
        waitForStatus("-500")
        enterContent()
        assertFocused("login.retry")
        attachScreenshot("failed")
    }

    /// From a page's logged-out state through the whole mock flow: the sheet greets, closes by
    /// itself, and the page underneath loads.
    func testLoginFromALoggedOutPage() {
        launch(tab: "history", extra: ["-loggedOut"])
        waitFor("history.loginRequired")
        enterContent()
        press(.select)
        waitFor("screen.login")
        attachScreenshot("sheet")
        waitForStatus("已扫码，请在手机上确认", timeout: 12)
        attachScreenshot("scanned")
        waitFor("login.welcome", timeout: 12)
        attachScreenshot("welcome")
        waitForDisappearance(of: "screen.login", timeout: 8)
        waitFor("video.BV1mock0000")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier) after login")
        attachScreenshot("history-after-login")
    }

    func testCancelClosesTheSheet() {
        launch(tab: "history", route: "login", extra: ["-loginState", "waiting"])
        waitFor("screen.login")
        enterContent()
        press(.right)
        assertFocused("login.cancel")
        press(.select)
        waitForDisappearance(of: "screen.login")
        waitFor("history.loginRequired")
    }

    /// Opened while signed in, the sheet shows the account and can sign out, which leads to a new code.
    func testSignedInShowsTheAccount() {
        launch(route: "login")
        waitFor("screen.login")
        waitFor("login.account")
        enterContent()
        assertFocused("login.done")
        attachScreenshot("account")
        press(.right)
        assertFocused("login.signOut")
        press(.select)
        libraryFocusConfirmation("退出登录", openedBy: "login.signOut")
        attachScreenshot("sign-out-confirmation")
        press(.select)
        waitFor("login.qr", timeout: 8)
        XCTAssertTrue(status().contains("等待扫码") || status().contains("正在获取"), "the status says \(status())")
    }
}
