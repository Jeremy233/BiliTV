import XCTest

extension BiliTVTestCase {
    /// Waits until focus settles on `identifier`: a closing menu or a collapsing card animates for a
    /// moment before focus lands.
    func libraryWaitForFocus(on identifier: String, timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedIdentifier != identifier, Date() < deadline { settle(0.3) }
        assertFocused(identifier, file: file, line: line)
    }

    /// Identifier of the focused item of an open long-press menu: the focused element is the menu's
    /// cell, which wraps the button that carries `menu.<item>`.
    var libraryFocusedMenuItem: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if focused.identifier.hasPrefix("menu.") { return focused.identifier }
        let item = focused.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'menu.'")).firstMatch
        return item.exists ? item.identifier : ""
    }

    /// Whether focus is on the element `identifier` or inside it. A menu button (`FilterMenuButton`)
    /// keeps its identifier on the button and takes focus through an element within it.
    func libraryFocusIsWithin(_ identifier: String) -> Bool {
        let container = element(identifier)
        guard container.exists else { return false }
        return container.hasFocus
            || container.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
    }

    /// An item of an open menu, found by its label whatever kind of element the menu makes of it.
    func libraryMenuItem(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Whether the focused element's label contains `text`.
    func libraryFocusedLabelContains(_ text: String) -> Bool {
        let focused = focusedElement
        return focused.exists && focused.label.contains(text)
    }

    /// Waits for a confirmation dialog (its 取消 button) and moves focus to the button labelled
    /// `action`, which is not the control with identifier `opener` that opened it. The dialog lays its
    /// buttons out in a row, 取消 first and focused.
    func libraryFocusConfirmation(_ action: String, openedBy opener: String, file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' AND identifier == ''")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "no confirmation", file: file, line: line)
        let button = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", action, opener)).firstMatch
        XCTAssertTrue(button.exists, "no \(action) in the confirmation", file: file, line: line)
        // The dialog puts 取消 first, focused, and its other buttons beside it.
        for _ in 0..<2 where !libraryFocusedLabelContains(action) { press(.right) }
        for _ in 0..<2 where !libraryFocusedLabelContains(action) { press(.left) }
        XCTAssertTrue(libraryFocusedLabelContains(action), "\(action) never took focus (focus is on \(focusedElement.label))",
                      file: file, line: line)
    }
}
