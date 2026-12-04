import XCTest

/// Drives the interactions people feel most, at a person's pace: moving along a row, quickly and
/// slowly, changing rows, the stage deck, opening and closing the player. Two uses:
///
/// - In the simulator, film a run (`xcrun simctl io <udid> recordVideo`) and check the motion frame
///   by frame: curves, continuity, things that jump or blink.
/// - On a real Apple TV, `XCTHitchMetric` reports the frames that came late. Only device numbers mean
///   anything: the simulator draws with the Mac's GPU.
///
/// Each walk ends where it started, so `measure` can repeat it.
final class MotionTests: BiliTVTestCase {
    /// Pause between presses when browsing.
    private let browsing: TimeInterval = 0.5
    /// Pause between presses when skimming a row with quick swipes.
    private let skimming: TimeInterval = 0.16

    func testBrowseHome() {
        launch()
        waitFor("screen.home")
        enterContent()
        settle(2)
        measureHitches {
            walk([.right, .right, .right, .left, .left, .left], pace: browsing)  // the stage deck
            walk([.down, .right, .right, .right], pace: browsing)                // first shelf
            walk([.right, .right, .right, .right, .left, .left, .left, .left], pace: skimming)
            walk([.down, .right, .right, .down, .down, .right, .down], pace: browsing)  // into the grid
            walk([.up, .up, .up, .up, .up, .up], pace: browsing)                 // back to the stage
            settle(1.5)
        }
    }

    func testOpenAndClosePlayer() {
        launch()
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
