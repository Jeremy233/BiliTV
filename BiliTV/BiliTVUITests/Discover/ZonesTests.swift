import XCTest

/// 分区: the tiles, a zone's feed and the special pages.
final class ZonesTests: BiliTVTestCase {
    func testZonePageOpensFromRoute() {
        launch(tab: "zones", route: "zone:1005")
        waitFor("screen.zone")
        enterContent()
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."), "focus is on \(focusedIdentifier)")
        attachScreenshot("zone")
    }
}
