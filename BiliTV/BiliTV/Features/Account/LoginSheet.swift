import SwiftUI
import BiliKit

/// The QR login, full screen (SPEC 6.16). `RootView` presents it for `AccountStore.requireLogin()`,
/// and the player for an action that needs an account.
///
/// Signed out it runs the QR flow. When the phone confirms, it greets the user with their avatar,
/// closes a second later, and the screen underneath reloads (screens observe `account.isLoggedIn`).
/// Presented while signed in, it shows the account with 退出登录, which leads back to a new code.
/// Back closes it from every state, as the system does for a full-screen cover.
struct LoginSheet: View {
    private enum Mode: Equatable {
        case login
        case account
        case welcome(BiliCredentials)
    }

    /// `-loginState` (see `MockAuthService`) holds the sheet on the state it reaches, success
    /// included, so each one can be screenshotted.
    private static let holdsState = LaunchOptions.value("-loginState") != nil

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var model = QRLoginModel()
    @State private var mode: Mode = .login
    @State private var isConfirmingSignOut = false

    var body: some View {
        ZStack {
            switch mode {
            case .login:
                LoginView(model: model) { dismiss() }
                    .transition(.opacity)
            case .account:
                signedIn
                    .transition(.opacity)
            case .welcome(let credentials):
                LoginAccountBadge(name: "欢迎回来，\(account.details?.name ?? credentials.displayName)", details: account.details,
                                  avatarSize: 220)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("login.welcome")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SettingsDarkField() }
        .screenID("login", fullBleed: false)
        .onAppear {
            if account.isLoggedIn { mode = .account } else { model.start(services.auth) }
        }
        .onDisappear { model.stop() }
        // Presented at launch before the account has loaded: a signed-in user sees the account, not a code.
        .onChange(of: account.isLoggedIn) { _, loggedIn in
            guard loggedIn, mode == .login, !isSucceeded else { return }
            model.stop()
            withAnimation(Theme.Motion.fade) { mode = .account }
        }
        .onChange(of: model.phase) { _, phase in
            if case .succeeded(let credentials) = phase { welcome(credentials) }
        }
        .confirmationDialog("退出登录？", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { signOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后，历史记录、稍后再看和收藏要重新扫码登录才能看到。")
        }
    }

    private var isSucceeded: Bool {
        if case .succeeded = model.phase { return true }
        return false
    }

    /// Opened while signed in: who it is, and the way out.
    private var signedIn: some View {
        VStack(spacing: 56) {
            LoginAccountBadge(name: account.details?.name ?? account.profile?.displayName ?? "", details: account.details,
                              note: "已登录哔哩哔哩。历史记录、稍后再看和收藏会与手机同步。")
            HStack(spacing: 24) {
                Button("完成") { dismiss() }
                    .accessibilityIdentifier("login.done")
                Button("退出登录") { isConfirmingSignOut = true }
                    .accessibilityIdentifier("login.signOut")
            }
            .font(Theme.Typography.button)
        }
        .frame(width: 1000)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("login.account")
    }

    // MARK: - Actions

    /// Loads the account, shows the greeting for a second, then closes.
    private func welcome(_ credentials: BiliCredentials) {
        withAnimation(Theme.Motion.fade) { mode = .welcome(credentials) }
        Task {
            let shown = ContinuousClock.now
            await account.refresh()
            try? await Task.sleep(until: shown + .seconds(1))
            if !Self.holdsState { dismiss() }
        }
    }

    private func signOut() {
        Task {
            await account.signOut()
            withAnimation(Theme.Motion.fade) { mode = .login }
            model.start(services.auth)
        }
    }
}
