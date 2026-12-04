import XCTest

// Helpers for the 动态, 热门, 分区 and 关注列表 tests.

extension BiliTVTestCase {
    /// Label of the focused element: a segment of a picker has no identifier, only its title.
    var discoverFocusedLabel: String {
        let focused = focusedElement
        return focused.exists ? focused.label : ""
    }

    /// Fails unless the focused element's identifier starts with `prefix`.
    func assertDiscoverFocus(startsWith prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(focusedIdentifier.hasPrefix(prefix), "focus is on \"\(focusedIdentifier)\" (\(discoverFocusedLabel)), expected \(prefix)…",
                      file: file, line: line)
    }

    /// Fails unless the menu button `identifier` has focus. Focus is on an element inside the button,
    /// which has no identifier of its own, so this compares frames.
    func assertDiscoverMenuFocused(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = element(identifier)
        XCTAssertTrue(menu.exists, "no menu \(identifier)", file: file, line: line)
        XCTAssertEqual(focusedElement.frame, menu.frame, "focus is on \"\(focusedIdentifier)\" (\(discoverFocusedLabel)), not on the menu \(identifier)",
                       file: file, line: line)
    }

    /// In a menu that is open, presses Down until the item titled `label` has focus, then picks it.
    /// Menu items are cells, not buttons, and the focused element inside one has no label of its
    /// own, so this compares frames.
    func pickDiscoverMenuItem(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the menu has no item \(label)", file: file, line: line)
        func isFocused() -> Bool {
            // One row of the menu, not the menu around it.
            let row = focusedElement.frame
            return row.height < 200 && row.contains(CGPoint(x: item.frame.midX, y: item.frame.midY))
        }
        for _ in 0..<12 where !isFocused() { press(.down) }
        XCTAssertTrue(isFocused(), "Down never reached the menu item \(label)", file: file, line: line)
        press(.select)
    }

    /// The title a menu button shows ("期数：第 401 期"): a static text inside the button.
    func discoverMenuTitle(_ identifier: String) -> String {
        element(identifier).staticTexts.firstMatch.label
    }

    /// Fails unless a segment of a picker titled `title` has focus.
    func assertDiscoverSegment(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(discoverFocusedLabel, title, "focus is on \"\(focusedIdentifier)\" (\(discoverFocusedLabel)), not on the segment \(title)",
                       file: file, line: line)
    }

    /// Waits for static text `text` to appear anywhere on screen.
    @discardableResult
    func waitForDiscoverText(_ text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = app.staticTexts[text].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no text \"\(text)\" on screen", file: file, line: line)
        return found
    }

    /// Waits for static text containing `fragment`.
    func waitForDiscoverText(containing fragment: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no text containing \"\(fragment)\" on screen", file: file, line: line)
    }

    /// Waits for any element whose label contains `fragment`: a button's title is its label, not a
    /// static text of its own.
    func waitForDiscoverLabel(containing fragment: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "nothing labelled with \"\(fragment)\" on screen", file: file, line: line)
    }
}
