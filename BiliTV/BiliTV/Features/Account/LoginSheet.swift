import SwiftUI

/// The QR login, full screen. `RootView` presents it when `AccountStore.requireLogin()` is called.
/// It closes itself once a login lands; when already signed in it shows the account and sign-out.
struct LoginSheet: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LoginView()
        }
        .screenID("login", fullBleed: false)
        .task {
            var wasLoggedIn = account.isLoggedIn
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await account.refresh()
                if account.isLoggedIn && !wasLoggedIn {
                    ToastCenter.shared.show("已登录")
                    dismiss()
                    return
                }
                wasLoggedIn = account.isLoggedIn
            }
        }
    }
}
