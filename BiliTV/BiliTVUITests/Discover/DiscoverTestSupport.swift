import XCTest

// Helpers for the 动态, 热门, 分区 and 关注列表 tests.

extension BiliTVTestCase {
    /// Label of the focused element: a segment of a picker has no identifier, only its title.
    var focusedLabel: String {
        let focused = focusedElement
        return focused.exists ? focused.label : ""
    }

    /// Fails unless the focused element's identifier starts with `prefix`.
    func assertFocus(startsWith prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(focusedIdentifier.hasPrefix(prefix), "focus is on \"\(focusedIdentifier)\" (\(focusedLabel)), expected \(prefix)…",
                      file: file, line: line)
    }

    /// Fails unless a segment of a picker titled `title` has focus.
    func assertSegmentFocused(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(focusedLabel, title, "focus is on \"\(focusedIdentifier)\" (\(focusedLabel)), not on the segment \(title)",
                       file: file, line: line)
    }

    /// Waits for static text `text` to appear anywhere on screen.
    @discardableResult
    func waitForText(_ text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = app.staticTexts[text].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no text \"\(text)\" on screen", file: file, line: line)
        return found
    }

    /// Waits for static text containing `fragment`.
    func waitForText(containing fragment: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no text containing \"\(fragment)\" on screen", file: file, line: line)
    }
}
