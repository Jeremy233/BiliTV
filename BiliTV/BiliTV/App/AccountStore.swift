import SwiftUI
import Observation
import BiliKit

/// Who is signed in. One instance per app, in the environment.
///
///     @Environment(AccountStore.self) private var account
///     if !account.isLoggedIn { account.requireLogin() }
@MainActor @Observable
final class AccountStore {
    /// The signed-in account, or nil.
    private(set) var profile: BiliCredentials?
    /// Avatar, level, membership, coins and counts of the signed-in account. Nil while signed out
    /// and until the first load after signing in has finished.
    private(set) var details: AccountProfile?
    /// Drives the QR login sheet that `RootView` presents.
    var isShowingLogin = false

    @ObservationIgnored private var services: AppServices?

    var isLoggedIn: Bool { profile != nil }

    func attach(_ services: AppServices) { self.services = services }

    /// Re-reads the login state (Keychain, then the server).
    func refresh() async {
        profile = await services?.auth.currentCredentials()
        details = profile == nil ? nil : await services?.auth.accountProfile()
    }

    /// Opens the QR login. Call it when an action or a screen needs an account.
    func requireLogin() { isShowingLogin = true }

    func signOut() async {
        await services?.auth.logout()
        profile = nil
        details = nil
    }
}
