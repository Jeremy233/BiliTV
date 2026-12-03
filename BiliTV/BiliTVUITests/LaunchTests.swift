import XCTest

/// Every sidebar tab and every `-route` destination opens its screen and lets focus in. Feature
/// tests rely on this to start where they need to be; the screenshots show each screen as it is now.
final class LaunchTests: BiliTVTestCase {
    func testEveryTabOpensItsScreen() {
        let tabs = ["search", "home", "following", "popular", "zones", "pgc", "live",
                    "history", "watchLater", "favorites", "bangumi", "settings"]
        for tab in tabs {
            launch(tab: tab)
            waitFor("screen.\(tab)")
            enterContent()
            attachScreenshot(tab)
        }
    }

    func testEveryRouteOpensItsScreen() {
        let routes = [
            ("gallery", "screen.gallery"),
            ("uploader:101", "screen.uploader"),
            ("video:BV1mock0000", "screen.videoDetail"),
            ("play:BV1mock0000", "player"),
            ("season:9000", "screen.season"),
            ("zone:1", "screen.zone"),
            ("live:7000", "player"),
            ("login", "screen.login"),
        ]
        for (route, identifier) in routes {
            launch(route: route)
            waitFor(identifier)
            enterContent()
            attachScreenshot(route.replacingOccurrences(of: ":", with: "-"))
        }
    }

    /// `-loggedOut` starts the mock account signed out: settings offers the login.
    func testLoggedOutMocks() {
        launch(tab: "settings", extra: ["-loggedOut"])
        waitFor("screen.settings")
        let account = waitFor("settings.account")
        XCTAssertTrue(account.label.contains("未登录"), "the account row says \(account.label)")
        attachScreenshot("settings-logged-out")
    }
}
