import Foundation
import Testing
@testable import BiliKit

/// Live checks for dynamics (rules: ``DiscoveryLive``). Anonymous, so they can
/// only show that each path exists and asks for login; the payloads stay unverified.
extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct Dynamics {
        let client = DiscoveryLiveSupport.client

        private func expectLoginRequired(_ call: () async throws -> Void) async {
            await #expect { try await call() } throws: { ($0 as? BiliError)?.isNotLoggedIn == true }
        }

        @Test func feedNeedsLogin() async {
            await expectLoginRequired { _ = try await client.dynamicFeed(.video) }
        }

        @Test func updateCountNeedsLogin() async {
            await expectLoginRequired { _ = try await client.newDynamicsCount(since: "0") }
        }

        @Test func portalNeedsLogin() async {
            await expectLoginRequired { _ = try await client.dynamicPortal() }
        }

        @Test func uploaderListNeedsLogin() async {
            await expectLoginRequired { _ = try await client.followedUploaders(after: "1") }
        }
    }
}
