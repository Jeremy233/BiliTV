import SwiftUI
import Observation

/// Who is signed in. One instance per app, in the environment.
///
///     @Environment(AccountStore.self) private var account
///     if !account.isLoggedIn { account.requireLogin() }
@MainActor @Observable
final class AccountStore {
    /// The signed-in account, or nil.
    private(set) var profile: BiliCredentials?
    /// Drives the QR login sheet that `RootView` presents.
    var isShowingLogin = false

    @ObservationIgnored private var services: AppServices?

    var isLoggedIn: Bool { profile != nil }

    func attach(_ services: AppServices) { self.services = services }

    /// Re-reads the login state (Keychain, then the server).
    func refresh() async {
        profile = await services?.auth.currentCredentials()
    }

    /// Opens the QR login. Call it when an action or a screen needs an account.
    func requireLogin() { isShowingLogin = true }

    func signOut() async {
        await services?.auth.logout()
        profile = nil
    }
}
