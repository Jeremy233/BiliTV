import XCTest
import ObjectiveC

/// Base class for end-to-end tests. Launches the app with mock data and drives it the way a person
/// does: with the remote. Find things by accessibility identifier (see `Identifiers.swift` in the app):
///
///     final class HistoryTests: BiliTVTestCase {
///         func testHistoryShowsProgress() {
///             launch(tab: "history")
///             waitFor("screen.history")
///             enterContent()
///             XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
///             attachScreenshot("history")
///         }
///     }
class BiliTVTestCase: XCTestCase {
    private(set) var app: XCUIApplication!
    let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        // An Apple TV that has gone to sleep refuses to launch an app ("System is asleep"). With
        // `BILITV_WAKE` set in the test run's environment, Home wakes it first.
        if ProcessInfo.processInfo.environment["BILITV_WAKE"] != nil {
            XCUIRemote.shared.press(.home)
            Thread.sleep(forTimeInterval: 4)
        }
    }

    // MARK: - Launch

    /// Launches the app with mock services (`-useMocks`) unless `mocks` is false.
    /// `tab` is an `AppTab` raw value, `route` a `-route` spec, `extra` any further launch arguments.
    @discardableResult
    func launch(tab: String? = nil, route: String? = nil, extra: [String] = [], mocks: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = mocks ? ["-useMocks"] : []
        if let tab { arguments += ["-tab", tab] }
        if let route { arguments += ["-route", route] }
        app.launchArguments = arguments + extra
        app.launch()
        self.app = app
        // Woken by `BILITV_WAKE`, the Apple TV may ask "Who's watching?" over the app: Select takes
        // the profile in focus, the one last used. Not when the app opens in a player, where nothing
        // has focus while it loads and Select would reach the player.
        let opensInPlayer = route.map { $0.hasPrefix("play:") || $0.hasPrefix("live:") } ?? false
        if ProcessInfo.processInfo.environment["BILITV_WAKE"] != nil, !opensInPlayer, !waitForFocus(timeout: 4) {
            remote.press(.select)
            settle(3)
        }
        return app
    }

    // MARK: - Remote

    /// Presses a remote button `times` times, waiting for the interface to settle after each press.
    func press(_ button: XCUIRemote.Button, times: Int = 1) {
        for _ in 0..<times {
            remote.press(button)
            settle()
        }
    }

    /// Presses a remote button `times` times as fast as a thumb flicks: without the wait for the app
    /// to go idle that the scripted remote makes after each press, which spaces presses about 0.24 s
    /// apart on the Apple TV, slower than a person in a hurry.
    func pressQuickly(_ button: XCUIRemote.Button, times: Int) {
        IdleWait.off { for _ in 0..<times { remote.press(button) } }
    }

    /// Holds Select, which opens a long-press menu.
    func longPressSelect(seconds: TimeInterval = 1.2) {
        remote.press(.select, forDuration: seconds)
        settle()
    }

    /// Lets focus animations and loading finish.
    func settle(_ seconds: TimeInterval = 0.6) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// tvOS opens an app with the sidebar open and focused. Moves focus into the screen; does
    /// nothing when it is already there. Waits for the screen to have something to focus, so it is
    /// safe to call while the screen is still loading.
    func enterContent(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            waitForFocus()
            guard focusedIdentifier.hasPrefix("tab.") else { break }
            press(.right)
        }
        XCTAssertTrue(waitForFocus(), "nothing on screen takes focus", file: file, line: line)
        XCTAssertFalse(focusedIdentifier.hasPrefix("tab."), "focus is still in the sidebar", file: file, line: line)
    }

    /// Waits until something has focus. False if nothing does after `timeout`.
    @discardableResult
    func waitForFocus(timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !focusedElement.exists {
            if Date() > deadline { return false }
            settle(0.3)
        }
        return true
    }

    /// Opens the sidebar from the content of a tab: presses Left until focus is on a sidebar tab.
    /// (Menu also opens it, but a second Menu there leaves the app.)
    func openSidebar(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 where !focusedIdentifier.hasPrefix("tab.") {
            press(.left)
        }
        XCTAssertTrue(focusedIdentifier.hasPrefix("tab."), "the sidebar did not open", file: file, line: line)
    }

    /// Leaves the player with Menu. The first press may only hide the playback controls.
    func closePlayer(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 where element("player").exists {
            press(.menu)
            settle(1)
        }
        XCTAssertFalse(element("player").exists, "the player is still on screen", file: file, line: line)
    }

    // MARK: - Elements

    /// The element with this accessibility identifier, whatever its type.
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Waits for an element to exist and returns it. For a screen (`screen.<name>`) it also fails
    /// when the screen does not span the display, which happens to any screen in a tab whose root is
    /// not a `ScreenScroll` (see "Screens are built on ScreenScroll" in docs/design/ARCHITECTURE.md).
    @discardableResult
    func waitFor(_ identifier: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        if identifier.hasPrefix("screen.") {
            let inset = element("layout.inset")
            if inset.exists {
                XCTFail("\(identifier) does not span the screen (\(inset.label)): its root must be a ScreenScroll", file: file, line: line)
            }
        }
        return found
    }

    /// Waits for an element to go away.
    func waitForDisappearance(of identifier: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element(identifier))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: timeout), .completed, "\(identifier) is still on screen", file: file, line: line)
    }

    /// The element that has focus now.
    var focusedElement: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    /// Identifier of the focused element, or "" when nothing identifiable has focus.
    /// For a sidebar tab this is `tab.<case>`: the focused sidebar cell wraps the button that carries it.
    var focusedIdentifier: String {
        let focused = focusedElement
        guard focused.exists else { return "" }
        if !focused.identifier.isEmpty { return focused.identifier }
        let tab = focused.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).firstMatch
        return tab.exists ? tab.identifier : ""
    }

    func assertFocused(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(focusedIdentifier, identifier, "wrong element has focus", file: file, line: line)
    }

    /// Like `assertFocused`, for focus that is on its way: after an item was removed and the next
    /// one moves in, focus settles a moment later, later still on a busy machine.
    func assertFocusArrives(on identifier: String, timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedIdentifier != identifier, Date() < deadline { settle(0.2) }
        assertFocused(identifier, file: file, line: line)
    }

    // MARK: - Screenshots

    /// Attaches a screenshot to the test under `name`. `scripts/ui-test.sh` exports these as PNG files.
    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The test runner's wait for the app to go idle after each event, switched off for a moment. It is a
/// private method of XCTest, found by name; should an Xcode rename it, presses simply stay paced.
private enum IdleWait {
    static func off(_ body: () -> Void) {
        guard let process: AnyClass = NSClassFromString("XCUIApplicationProcess") else { return body() }
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(process, &count) else { return body() }
        defer { free(methods) }
        let skip: @convention(block) (AnyObject) -> Bool = { _ in true }
        let imp = imp_implementationWithBlock(skip)
        var replaced: [(Method, IMP)] = []
        for method in UnsafeBufferPointer(start: methods, count: Int(count))
        where NSStringFromSelector(method_getName(method)).hasPrefix("waitForQuiescence") {
            replaced.append((method, method_setImplementation(method, imp)))
        }
        print("IdleWait off: \(replaced.map { NSStringFromSelector(method_getName($0.0)) })")
        defer { for (method, original) in replaced { method_setImplementation(method, original) } }
        body()
    }
}
