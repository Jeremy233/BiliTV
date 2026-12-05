import XCTest

/// 人像防挡 with mock data: every mock video has a synthetic mask (two people, one walking across the
/// picture), so danmaku in the top rows are cut around their heads and shoulders. The player's
/// debug build says what the mask is doing in the value of `player.danmakuMask` ("masking", "off",
/// "loading", …, then what it costs). Mock playback streams Apple's public HLS sample, so these
/// tests need the network.
final class DanmakuMaskTests: BiliTVTestCase {
    private var probe: XCUIElement { element("player.danmakuMask") }
    private var probeValue: String { probe.value as? String ?? "" }

    /// Plays a mock video with danmaku on (the shared simulators remember the switch) and waits
    /// for its first frame.
    private func play(showingTheMask: Bool = false) {
        launch(route: "play:BV1mock0000", extra: ["-danmaku", "on", "-playerSeek", "18"] + (showingTheMask ? ["-danmakuMaskShow", "-subtitles", "on"] : []))
        waitFor("player")
        waitForDisappearance(of: "player.loading", timeout: 30)
        settle(2)
    }

    /// Waits until the mask's state is `state`.
    private func waitForMask(_ state: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", state), object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: timeout), .completed,
                       "the mask is \"\(probeValue)\", not \(state)", file: file, line: line)
    }

    /// Shows the transport bar if need be, opens 更多 (its third item) and moves down to 人像防挡. The
    /// menu's items are cells; one that is on reads "已选择, <title>, <image>".
    private func focusTheMenuItem(file: StaticString = #filePath, line: UInt = #line) {
        let item = app.staticTexts["人像防挡"]
        if !item.exists {
            press(.up)
            settle(1)
            for _ in 0..<4 where !focusedElement.label.contains("更多") { press(.right) }
            press(.select)
            settle(1.5)
        }
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the 更多 menu did not open", file: file, line: line)
        for _ in 0..<8 where !focusedElement.label.contains("人像防挡") { press(.down) }
        XCTAssertTrue(focusedElement.label.contains("人像防挡"), "focus is on \(focusedElement.label)", file: file, line: line)
    }

    private var menuItemIsOn: Bool { focusedElement.label.hasPrefix("已选择") }

    /// With `-danmakuMaskShow` a light veil covers the picture except where the mask's people are, so
    /// the screenshots show the shapes the danmaku are cut around; the subtitles, which are not
    /// masked, run across the people whole.
    func testDanmakuPassBehindThePeople() {
        play(showingTheMask: true)
        waitForMask("masking")
        settle(3)
        attachScreenshot("masked")
        settle(2.5)
        attachScreenshot("masked-later")
        // Paused, the frame of the moment stays.
        press(.playPause)
        settle(2)
        XCTAssertTrue(probeValue.hasPrefix("masking"), "paused: \(probeValue)")
        attachScreenshot("masked-paused")
        press(.playPause)
        // A jump ahead lands in another segment of the mask, which is loaded and masks again.
        press(.right, times: 2)
        waitForMask("masking")
        settle(2)
        attachScreenshot("masked-after-seek")
        print("[DanmakuMask] \(probeValue)")
    }

    func testPlayerMenuSwitchesItOffAndOn() {
        play()
        waitForMask("masking")
        focusTheMenuItem()
        XCTAssertTrue(menuItemIsOn, "人像防挡 should be on: \(focusedElement.label)")
        attachScreenshot("menu")
        press(.select)
        waitForMask("off", timeout: 5)
        settle(1.5)
        attachScreenshot("off")
        focusTheMenuItem()
        XCTAssertFalse(menuItemIsOn, "人像防挡 should be off: \(focusedElement.label)")
        press(.select)
        waitForMask("masking")
        print("[DanmakuMask] \(probeValue)")
    }

    func testSettingsRowSwitches() {
        launch(tab: "settings")
        waitFor("screen.settings")
        enterContent()
        // 人像防挡 is on the 弹幕 page of 设置.
        for _ in 0..<8 where focusedIdentifier != "settings.danmaku" { press(.down) }
        press(.select)
        waitFor("screen.settingsDanmaku")
        let row = element("settings.danmakuMask")
        for _ in 0..<40 where !row.hasFocus && !focusedElement.descendants(matching: .any)["settings.danmakuMask"].exists {
            press(.down)
        }
        let before = row.label
        XCTAssertTrue(before.contains("人像防挡"), "the row says \(before)")
        attachScreenshot("settings")
        press(.select)
        settle(0.5)
        XCTAssertNotEqual(row.label, before, "the switch did not change")
        attachScreenshot("settings-switched")
        // Settings persist on the shared simulators: put it back.
        press(.select)
        settle(0.5)
        XCTAssertEqual(row.label, before)
    }
}
