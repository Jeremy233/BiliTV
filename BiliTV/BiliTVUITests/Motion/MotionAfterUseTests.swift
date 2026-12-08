import XCTest

/// Does motion get worse with use? Walks the same few moves on 首页 at launch and again after each
/// kind of use (a long way down the grid, the other tabs, the player), with `-framePacing` on, and
/// prints when each walk ran. Fetch `Library/Caches/frame-pacing.json` from the Apple TV afterwards
/// and compare the walks: the late frames, the memory and the processor time of each.
///
/// Nothing is queried from the app during a walk: a snapshot of the accessibility tree stalls the
/// main thread for longer than any move of focus.
final class MotionAfterUseTests: BiliTVTestCase {
    private let mocks = ProcessInfo.processInfo.environment["BILITV_REAL_DATA"] == nil
    private let depth = Int(ProcessInfo.processInfo.environment["BILITV_DEPTH"] ?? "") ?? 40
    /// More launch arguments for the app, separated by spaces (`BILITV_ARGS`).
    private let arguments = (ProcessInfo.processInfo.environment["BILITV_ARGS"] ?? "").split(separator: " ").map(String.init)
    private let tabs = ["following", "popular", "zones", "pgc", "live", "history", "watchLater", "favorites", "bangumi"]

    func testWalksAfterUse() {
        launch(extra: ["-framePacing"] + arguments, mocks: mocks)
        waitFor("screen.home")
        getPastSystemScreens()
        enterContent()
        settle(4)
        walk("launch")

        // A long way down the grid, then Back to the top.
        mark("grid down begin")
        for _ in 0..<depth { remote.press(.down); settle(0.35) }
        mark("grid down end")
        settle(2)
        walkInPlace("deep in the grid")
        remote.press(.menu)
        settle(3)
        enterContent()
        walk("after the grid")

        // Every other tab, with a few moves in each.
        for tab in tabs {
            go(to: tab)
            mark("in \(tab)")
            for button in [XCUIRemote.Button.down, .right, .right, .down, .left] { remote.press(button); settle(0.5) }
        }
        go(to: "home")
        settle(3)
        walk("after the tabs")

        if ProcessInfo.processInfo.environment["BILITV_PLAYER"] != nil || mocks {
            for round in 1...3 {
                remote.press(.select)
                XCTAssertTrue(element("player").waitForExistence(timeout: 15), "the player did not open")
                settle(8)
                closePlayer()
                settle(3)
                mark("player closed \(round)")
            }
            enterContent()
            walk("after the player")
        }
        // Rest: what the app does when nobody touches it.
        mark("rest begin")
        settle(20)
        mark("rest end")
        walk("after a rest")
        settle(2)
    }

    /// A short walk, for reading what the main thread does during a move (`frame-stacks.bin`).
    func testShortWalk() {
        launch(extra: ["-framePacing"] + arguments, mocks: mocks)
        waitFor("screen.home")
        getPastSystemScreens()
        enterContent()
        settle(4)
        attachScreenshot("first row")
        walk("first row")
        for _ in 0..<6 { remote.press(.down); settle(0.5) }
        settle(2)
        walkInPlace("grid")
        settle(2)
        attachScreenshot("grid")
    }

    /// The same moves every time, from the first item of the first row and back to it.
    /// An Apple TV that was asleep or left alone has something of the system's over the app just
    /// launched, and nothing of the app has focus: "Who's watching?" after waking (Select takes the
    /// profile in focus, the one last used) or the screen saver (any button ends it).
    private func getPastSystemScreens() {
        if !waitForFocus(timeout: 4) { remote.press(.select); settle(4) }
        if !waitForFocus(timeout: 3) { remote.press(.menu); settle(3) }
    }

    private func walk(_ name: String) {
        mark("walk begin: \(name)")
        for button in [XCUIRemote.Button.right, .right, .left, .left, .down, .right, .right, .left, .left,
                       .down, .right, .right, .left, .left, .up, .up] {
            remote.press(button)
            settle(0.5)
        }
        settle(2)
        mark("walk end: \(name)")
    }

    /// Moves along the row focus is in, there and back.
    private func walkInPlace(_ name: String) {
        mark("walk begin: \(name)")
        for button in [XCUIRemote.Button.right, .right, .left, .left, .right, .right, .left, .left] {
            remote.press(button)
            settle(0.5)
        }
        settle(2)
        mark("walk end: \(name)")
    }

    private func go(to tab: String, file: StaticString = #filePath, line: UInt = #line) {
        let order = ["search", "home", "following", "popular", "zones", "pgc", "live", "history", "watchLater", "favorites", "bangumi", "settings"]
        openSidebar()
        for _ in 0..<14 {
            let focused = focusedIdentifier
            guard focused != "tab.\(tab)" else { break }
            let here = order.firstIndex(of: String(focused.dropFirst(4))) ?? 0
            let there = order.firstIndex(of: tab) ?? 0
            remote.press(there > here ? .down : .up)
            settle(0.5)
        }
        XCTAssertEqual(focusedIdentifier, "tab.\(tab)", "the sidebar did not reach \(tab)", file: file, line: line)
        settle(1.5)
        enterContent(file: file, line: line)
    }

    private func mark(_ name: String) {
        let line = String(format: "MOTIONMARK %.3f %@", Date().timeIntervalSince1970, name)
        print(line)
        NSLog("%@", line)
    }
}
