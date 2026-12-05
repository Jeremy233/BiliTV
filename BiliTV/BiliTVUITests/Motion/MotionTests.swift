import XCTest

/// Drives the interactions people feel most, at a person's pace: moving along a row, quickly and
/// slowly, changing rows, the home hero following its first row, Back to the top, opening and closing
/// the player. Two uses:
///
/// - In the simulator, film a run (`xcrun simctl io <udid> recordVideo`) and check the motion frame
///   by frame: curves, continuity, things that jump or blink.
/// - On a real Apple TV, `XCTHitchMetric` reports the frames that came late. Only device numbers mean
///   anything: the simulator draws with the Mac's GPU.
///
/// Each walk ends where it started, so `measure` can repeat it. With `TEST_RUNNER_BILITV_REAL_DATA=1`
/// in xcodebuild's environment the app uses the real service and whatever account it is signed in to.
///
/// On this project's Apple TV the hitch metric reports zero even with a deliberate 100 ms stall on
/// every move, so the app also runs with `-framePacing` (see `FramePacingProbe`), whose counts are
/// fetched from the device afterwards.
final class MotionTests: BiliTVTestCase {
    /// Pause between presses when browsing.
    private let browsing: TimeInterval = 0.5
    /// Pause between presses when skimming a row with quick swipes.
    private let skimming: TimeInterval = 0.16
    private let mocks = ProcessInfo.processInfo.environment["BILITV_REAL_DATA"] == nil

    func testBrowseHome() {
        launch(extra: ["-framePacing"], mocks: mocks)
        waitFor("screen.home")
        enterContent()
        settle(2)
        measureHitches {
            walk([.right, .right], pace: browsing)                               // along the first row
            settle(1.5)                                                          // focus rests: the hero follows
            walk([.right, .left, .left, .left], pace: browsing)
            settle(1.5)                                                          // back on the first item
            walk([.down, .right, .right, .right], pace: browsing)                // first shelf
            walk([.right, .right, .right, .right, .left, .left, .left, .left], pace: skimming)
            walk([.down, .right, .right, .down, .down, .right, .down], pace: browsing)  // into the grid
            // Back to the first row. One Up more would leave the page for the sidebar.
            walk([.up, .up, .up, .up, .up], pace: browsing)
            settle(1.5)
            walk([.down, .down, .down, .down, .down], pace: browsing)            // down into the grid again
            walk([.menu], pace: browsing)                                        // Back: to the first row, the page to its top
            settle(1.5)
            // The walk ends where it started, so the next one walks the same page, not the sidebar
            // or the system's Home Screen.
            XCTAssertEqual(app.state, .runningForeground, "the walk left the app")
            let focused = focusedIdentifier
            XCTAssertFalse(focused.isEmpty || focused.hasPrefix("tab."), "the walk ended on \(focused), not on the page")
        }
    }

    /// Deep into 首页's grid and back, at a browsing pace, then quickly: twenty-odd rows, where
    /// pages load and rows the page scrolled past come back.
    func testScrollDeepIntoTheGrid() {
        launch(extra: ["-framePacing"], mocks: mocks)
        waitFor("screen.home")
        enterContent()
        settle(2)
        walk(Array(repeating: .down, count: 24), pace: browsing)
        settle(1.5)
        walk(Array(repeating: .up, count: 14), pace: browsing)
        settle(1.5)
        walk(Array(repeating: .down, count: 14), pace: skimming)
        settle(1.5)
        walk(Array(repeating: .up, count: 14), pace: skimming)
        settle(2)
    }

    func testOpenAndClosePlayer() {
        launch(extra: ["-framePacing"], mocks: mocks)
        waitFor("screen.home")
        enterContent()
        settle(2)
        measureHitches {
            remote.press(.select)
            XCTAssertTrue(element("player").waitForExistence(timeout: 10), "the player did not open")
            settle(4)
            closePlayer()
            settle(2)
        }
    }

    private func walk(_ presses: [XCUIRemote.Button], pace: TimeInterval) {
        for button in presses {
            remote.press(button)
            settle(pace)
        }
    }

    private func measureHitches(_ walk: () -> Void) {
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTHitchMetric(application: app)], options: options, block: walk)
    }
}
