import XCTest

extension BiliTVTestCase {
    /// Waits until focus settles on `identifier`: a closing menu or a collapsing card animates for a
    /// moment before focus lands.
    func waitForFocus(on identifier: String, timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedIdentifier != identifier, Date() < deadline { settle(0.3) }
        assertFocused(identifier, file: file, line: line)
    }

    /// Identifier of the focused item of an open long-press menu: the focused element is the menu's
    /// cell, which wraps the button that carries `menu.<item>`.
    var focusedMenuItem: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if focused.identifier.hasPrefix("menu.") { return focused.identifier }
        let item = focused.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'menu.'")).firstMatch
        return item.exists ? item.identifier : ""
    }

    /// Whether the focused element's label contains `text`. A menu button (`FilterMenuButton`) takes
    /// focus through an element without its identifier, so menus are recognised by their label.
    func focusedLabelContains(_ text: String) -> Bool {
        let focused = focusedElement
        return focused.exists && focused.label.contains(text)
    }

    /// Waits for a confirmation dialog (its 取消 button) and moves focus to the button labelled
    /// `action`, which is not the control with identifier `opener` that opened it.
    func focusConfirmation(_ action: String, openedBy opener: String, file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' AND identifier == ''")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "no confirmation", file: file, line: line)
        let button = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", action, opener)).firstMatch
        XCTAssertTrue(button.exists, "no \(action) in the confirmation", file: file, line: line)
        // The dialog's focus sits on a cell around the button, which carries the same label.
        for _ in 0..<3 where !focusedLabelContains(action) { press(.up) }
        XCTAssertTrue(focusedLabelContains(action), "\(action) never took focus (focus is on \(focusedElement.label))",
                      file: file, line: line)
    }
}
