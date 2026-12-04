import XCTest

extension BiliTVTestCase {
    /// True when focus is on the element with this identifier, inside it, or on a cell around it. A
    /// SwiftUI `Menu` (追番 once followed, the filter menus) carries its identifier on a wrapper
    /// around the view that has focus, and a menu item on a button inside the focused cell, so
    /// `focusedIdentifier` is empty for both.
    func pgcHasFocus(within identifier: String) -> Bool {
        let target = element(identifier)
        if target.hasFocus || target.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists {
            return true
        }
        // A menu item: the focused cell wraps the identified button.
        let focused = focusedElement
        return focused.exists && focused.descendants(matching: .any).matching(identifier: identifier).firstMatch.exists
    }

    func pgcAssertFocus(within identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(pgcHasFocus(within: identifier), "focus is on \(focusedIdentifier.isEmpty ? focusedElement.debugDescription : focusedIdentifier), not in \(identifier)",
                      file: file, line: line)
    }

    /// The text a control shows. A `Menu` keeps it on a child rather than on the identified element.
    func pgcText(of identifier: String) -> String {
        let target = element(identifier)
        if !target.label.isEmpty { return target.label }
        return target.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
    }
}
