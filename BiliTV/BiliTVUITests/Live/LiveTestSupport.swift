import XCTest

extension BiliTVTestCase {
    /// Waits until `condition` holds. False if it does not within `timeout` seconds.
    @discardableResult
    func liveWaitUntil(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            settle(0.4)
        }
        return true
    }

    /// Opens a live room the way its screen-level tests need it: mocks, danmaku on.
    func launchLiveRoom(_ roomID: Int, extra: [String] = []) {
        launch(route: "live:\(roomID)", extra: ["-danmaku", "on"] + extra)
        waitFor("player")
    }

    /// Waits until the live room's picture plays. The room's focus surface says what the picture is
    /// doing ("正在进入直播间", "正在播放", a recovery step) as its accessibility value.
    func waitForLivePlayback(timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        let surface = waitFor("player.surface", file: file, line: line)
        let playing = liveWaitUntil(timeout) { surface.exists && (surface.value as? String) == "正在播放" }
        XCTAssertTrue(playing, "the room is not playing", file: file, line: line)
    }

    /// The text of the first static text containing `text`, to check a message with a code.
    func liveText(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The button of a system menu, by the start of its title. A `Menu`'s button carries neither a
    /// label nor an identifier: its title is a text inside it.
    func liveMenuButton(_ title: String) -> XCUIElement {
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The text of what has focus: its label, or the first text inside it (a menu's button).
    var liveFocusedText: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.label.isEmpty { return focused.label }
        let text = focused.staticTexts.firstMatch
        return text.exists ? text.label : ""
    }

    /// An item of an open system menu, by the start of its title. Menu items are cells, not buttons;
    /// any element is matched, so pick a title the menu's own button does not start with.
    func liveMenuItem(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Presses Down in an open menu until the item whose title starts with `title` has focus.
    @discardableResult
    func liveFocusMenuItem(_ title: String, presses: Int = 8) -> Bool {
        for _ in 0..<presses where !liveFocusedText.hasPrefix(title) { press(.down) }
        return liveFocusedText.hasPrefix(title)
    }
}
