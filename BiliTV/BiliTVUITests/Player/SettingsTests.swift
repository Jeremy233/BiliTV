import XCTest

/// 设置 (SPEC 6.17): the first page with the account on the left and a row per page, every page
/// opened and left again, a choice, a switch, signing out with its confirmation, signing in, and
/// Back one level at a time (SPEC 4). Settings persist on the shared simulators, so a test that
/// changes one puts it back.
final class SettingsTests: BiliTVTestCase {
    /// Identifier of the focused row: the row's button carries it.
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

    /// Presses Down (or Up) until the row `identifier` has focus.
    private func move(_ direction: XCUIRemote.Button = .down, to identifier: String, max: Int = 16,
                      file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<max where focusedRow != identifier { press(direction) }
        assertRow(identifier, file: file, line: line)
    }

    /// Opens 设置 and waits for focus to be in its list.
    private func openSettings(_ extra: [String] = []) {
        launch(tab: "settings", extra: extra)
        waitFor("screen.settings")
        enterContent()
    }

    /// Opens the page of the root row `row` and waits for `screen`.
    private func open(_ row: String, screen: String, file: StaticString = #filePath, line: UInt = #line) {
        move(to: row, file: file, line: line)
        press(.select)
        waitFor("screen.\(screen)", file: file, line: line)
        settle(0.8)
    }

    /// 首页: Select turns a section off, the arrow beside a row moves it up with focus staying on the
    /// arrow, and 首页 follows at once: 继续观看 off and 稍后再看 first make 稍后再看 the first row,
    /// with 关注更新 under it. (With `-useMocks` the layout is not saved.)
    func testHomePageTurnsOffAndMovesSections() {
        openSettings()
        open("settings.home", screen: "settingsHome")
        assertRow("settings.home.resume")
        press(.select)
        XCTAssertTrue(element("settings.home.resume").label.contains("关"), "继续观看 says \(element("settings.home.resume").label)")
        move(to: "settings.home.watchLater")
        press(.right)
        assertRow("settings.home.watchLater.up")
        press(.select, times: 2)
        assertRow("settings.home.watchLater.up")
        XCTAssertLessThan(element("settings.home.watchLater").frame.minY, element("settings.home.resume").frame.minY,
                          "稍后再看 did not move to the top")
        attachScreenshot("home-layout")
        press(.menu)
        waitForDisappearance(of: "screen.settingsHome")
        openSidebar()
        for _ in 0..<14 where focusedIdentifier != "tab.home" { press(.up) }
        press(.select)
        waitFor("home.hero")
        enterContent()
        XCTAssertTrue(focusedIdentifier.contains("later"), "the first row shows \(focusedIdentifier), not 稍后再看")
        XCTAssertFalse(element("shelf.resume").exists, "继续观看 is off but shows")
        press(.down)
        XCTAssertTrue(focusedIdentifier.contains("follow"), "under 稍后再看 is \(focusedIdentifier), not 关注更新")
        attachScreenshot("home-after")
    }

    func testEveryPageOpensAndBackReturnsToItsRow() {
        openSettings()
        settle(0.8)
        attachScreenshot("root")
        let pages = [("settings.home", "settingsHome"), ("settings.playback", "settingsPlayback"), ("settings.sponsorSkip", "sponsorSkip"),
                     ("settings.danmaku", "settingsDanmaku"), ("settings.subtitles", "settingsSubtitles"),
                     ("settings.network", "settingsNetwork"), ("settings.about", "settingsAbout")]
        for (row, screen) in pages {
            open(row, screen: screen)
            XCTAssertFalse(focusedRow.isEmpty, "nothing on \(screen) has focus")
            attachScreenshot(screen)
            press(.menu)
            waitForDisappearance(of: "screen.\(screen)")
            settle(0.6)
            assertRow(row)
        }
    }

    /// The account is on the left; focus starts on the first of its rows.
    func testDefaultFocusIsTheAccount() {
        openSettings()
        assertRow("settings.following")
        let account = element("settings.account")
        XCTAssertTrue(account.label.contains("阿澄"), "the account says \(account.label)")
        XCTAssertTrue(account.label.contains("LV6"), "the account says \(account.label)")
        XCTAssertTrue(element("settings.following").label.contains("128"), "关注列表 does not count the follows")
    }

    /// 关注列表 opens the list of follows; Back returns to the row.
    func testFollowingList() {
        openSettings()
        press(.select)
        waitFor("screen.followingList")
        press(.menu)
        waitForDisappearance(of: "screen.followingList")
        settle(0.6)
        assertRow("settings.following")
    }

    /// 播放 › 默认画质 opens its choices with the current one focused; picking one goes back to the
    /// row, which shows it.
    /// 选择视频后 is on the 播放 page, 直接播放 unless set otherwise.
    func testVideoOpeningRow() {
        openSettings()
        open("settings.playback", screen: "settingsPlayback")
        let row = element("settings.videoOpening")
        XCTAssertTrue(row.exists, "选择视频后 is not on the page")
        XCTAssertTrue(row.label.contains("直接播放"), "the row says \(row.label)")
        attachScreenshot("video-opening")
    }

    func testQualityChoices() {
        openSettings()
        open("settings.playback", screen: "settingsPlayback")
        assertRow("settings.quality")
        let before = element("settings.quality").label
        press(.select)
        waitFor("screen.settingsChoices")
        settle(0.8)
        XCTAssertTrue(app.buttons["4K"].exists, "the quality choices did not open")
        XCTAssertTrue(focusedElement.label.contains("杜比视界"), "focus is not on the current choice: \(focusedElement.label)")
        attachScreenshot("quality-choices")
        press(.down, times: 2)
        press(.select)
        waitForDisappearance(of: "screen.settingsChoices")
        settle(0.6)
        assertRow("settings.quality")
        XCTAssertNotEqual(element("settings.quality").label, before, "the quality did not change")
        attachScreenshot("quality-changed")
        // Put the default back.
        press(.select)
        waitFor("screen.settingsChoices")
        settle(0.8)
        press(.up, times: 8)
        press(.select)
        waitForDisappearance(of: "screen.settingsChoices")
        settle(0.6)
        XCTAssertEqual(element("settings.quality").label, before, "the quality was not restored")
        // The first page shows it too.
        press(.menu)
        waitForDisappearance(of: "screen.settingsPlayback")
        XCTAssertTrue(element("settings.playback").label.contains("杜比视界"), "the 播放 row says \(element("settings.playback").label)")
    }

    /// 弹幕 › 显示弹幕 switches at once, and the row on the first page follows.
    func testDanmakuSwitch() {
        openSettings()
        open("settings.danmaku", screen: "settingsDanmaku")
        assertRow("settings.danmaku.enabled")
        let before = element("settings.danmaku.enabled").label
        press(.select)
        settle(0.5)
        XCTAssertNotEqual(element("settings.danmaku.enabled").label, before, "the switch did not change")
        attachScreenshot("danmaku-switched")
        press(.menu)
        waitForDisappearance(of: "screen.settingsDanmaku")
        XCTAssertTrue(element("settings.danmaku").label.contains(before.contains("开") ? "关" : "开"),
                      "the 弹幕 row says \(element("settings.danmaku").label)")
        // Put it back.
        press(.select)
        waitFor("screen.settingsDanmaku")
        settle(0.8)
        press(.select)
        settle(0.5)
        XCTAssertEqual(element("settings.danmaku.enabled").label, before)
        // The long page scrolls to its last rows with the intro still in place.
        move(to: "settings.danmakuMask", max: 20)
        attachScreenshot("danmaku-bottom")
    }

    /// 关于 › 开源许可 can be read to the end with the remote.
    func testLicences() {
        openSettings()
        open("settings.about", screen: "settingsAbout")
        attachScreenshot("about")
        move(to: "settings.licenses")
        press(.select)
        waitFor("screen.settingsLicenses")
        settle(0.8)
        attachScreenshot("licenses")
        press(.down, times: 6)
        attachScreenshot("licenses-end")
        press(.menu)
        waitForDisappearance(of: "screen.settingsLicenses")
        settle(0.6)
        assertRow("settings.licenses")
    }

    /// 线路 › 自定义节点 adds a field for the node under the row. (`-settings.cdnMode custom` sets the
    /// stored value for this launch only, through the arguments domain of UserDefaults.)
    func testCustomNodeField() {
        launch(tab: "settings", extra: ["-settings.cdnMode", "custom", "-settingsPage", "network"])
        waitFor("screen.settingsNetwork")
        enterContent()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "no field for the custom node")
        move(to: "settings.network.enabled", max: 4)
        press(.down, times: 2)
        settle(0.8)
        attachScreenshot("network-custom-node")
    }

    /// 关于 › 调试播放: a BV id to type and a row that plays it, with the recent ones below.
    func testDebugPlayPage() {
        openSettings()
        open("settings.about", screen: "settingsAbout")
        move(to: "settings.debugPlay")
        press(.select)
        waitFor("screen.settingsDebugPlay")
        waitFor("settings.debugPlay.bvid")
        XCTAssertTrue(element("settings.debugPlay.play").exists, "no 播放 row")
        settle(0.8)
        attachScreenshot("debug-play")
        press(.menu)
        waitForDisappearance(of: "screen.settingsDebugPlay")
        settle(0.6)
        assertRow("settings.debugPlay")
    }

    /// 退出登录 asks first: 取消 keeps the account; 退出登录 signs out, and focus moves to 扫码登录.
    func testSignOutAsksFirst() {
        openSettings()
        move(to: "settings.signOut")
        press(.select)
        focusDialogButton("取消")
        attachScreenshot("sign-out-confirmation")
        press(.select)
        settle(0.8)
        assertRow("settings.signOut")
        XCTAssertTrue(element("settings.account").label.contains("阿澄"), "取消 signed out")

        press(.select)
        focusDialogButton("退出登录")
        press(.select)
        waitFor("settings.signIn")
        settle(0.8)
        assertRow("settings.signIn")
        XCTAssertTrue(element("settings.account").label.contains("未登录"), "the account says \(element("settings.account").label)")
        attachScreenshot("signed-out")
    }

    func testLoggedOutOffersLogin() {
        openSettings(["-loggedOut"])
        let account = element("settings.account")
        XCTAssertTrue(account.label.contains("未登录"), "the account says \(account.label)")
        XCTAssertTrue(account.label.contains("扫码登录"), "the account says \(account.label)")
        assertRow("settings.signIn")
        attachScreenshot("logged-out")
        press(.select)
        waitFor("screen.login")
    }

    /// SPEC 4: Back closes the choices, then the page, with focus on the row that opened each; on
    /// the first page it goes to the top row and then to the sidebar, never out of the app.
    func testBackWalksUpOneLevelAtATime() {
        openSettings()
        open("settings.network", screen: "settingsNetwork")
        move(to: "settings.network.enabled")
        press(.down)
        let choiceRow = focusedRow
        press(.select)
        waitFor("screen.settingsChoices")
        settle(0.8)
        press(.menu)
        waitForDisappearance(of: "screen.settingsChoices")
        settle(0.6)
        XCTAssertEqual(focusedRow, choiceRow, "Back from the choices lost the row")
        press(.menu)
        waitForDisappearance(of: "screen.settingsNetwork")
        settle(0.6)
        assertRow("settings.network")
        press(.menu)
        settle(0.8)
        let afterThird = focusedIdentifier
        XCTAssertTrue(afterThird == "settings.following" || afterThird.hasPrefix("tab."),
                      "Back from a lower row went to \(afterThird)")
        if afterThird == "settings.following" { press(.menu) }
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "Back from the top row does not open the sidebar")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Focuses a button of the open confirmation (取消 comes first and has focus).
    private func focusDialogButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.sheets.firstMatch.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the confirmation has no \(title)", file: file, line: line)
        for _ in 0..<2 where !button.hasFocus { press(.left) }
        for _ in 0..<2 where !button.hasFocus { press(.right) }
        XCTAssertTrue(button.hasFocus, "\(title) does not take focus", file: file, line: line)
    }
}
