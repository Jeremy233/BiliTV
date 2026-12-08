import SwiftUI
import BiliKit

/// 设置 (SPEC 6.17): who is signed in on the left; on the right the account's rows, then one row
/// per page (首页, 播放, 空降助手, 弹幕, 字幕, 网络加速, 关于), each showing where it stands. Every value
/// lives in `SettingsStore` and applies at once.
///
/// `-settingsPage <home|playback|sponsorSkip|danmaku|subtitles|network|about|licenses|debugPlay>` opens a
/// page at launch, for screenshots.
struct SettingsScreen: View {
    private enum Focus: Hashable { case account, signOut }

    @Environment(AccountStore.self) private var account
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var confirmsSignOut = false
    /// The account's details were asked for and did not come.
    @State private var detailsMissing = false
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: Focus?
    @State private var tracker = FocusTracker<Focus>()
    /// While the QR login is open over this page, the page keeps showing itself signed out, so that
    /// signing in plays on it once the login has closed, not unseen behind the login.
    @State private var holdsSignedOut = false

    /// Signed in, as the page shows it.
    private var showsSignedIn: Bool { account.isLoggedIn && !holdsSignedOut }

    var body: some View {
        let store = SettingsStore.shared
        let signedIn = showsSignedIn
        SettingsPageLayout(name: "settings") {
            SettingsAccountIntro(signedIn: signedIn, detailsMissing: detailsMissing)
                // The account cross-fades between its two states.
                .animation(Theme.Motion.fade, value: signedIn)
        } sections: {
            SettingsSection {
                // One row through signing in and out (关注列表, or 扫码登录), so the row with focus
                // never goes away under it.
                SettingsActionRow(title: signedIn ? "关注列表" : "扫码登录",
                                  value: signedIn ? account.details.map { "\($0.following)" } : nil,
                                  accessory: .chevron) {
                    if account.isLoggedIn { navigator?.push(.followingList) } else { account.requireLogin() }
                }
                .focused($focus, equals: .account)
                .tracksFocus(.account, in: tracker)
                .accessibilityIdentifier(signedIn ? "settings.following" : "settings.signIn")
                if signedIn {
                    SettingsActionRow(title: "退出登录") { confirmsSignOut = true }
                        .focused($focus, equals: .signOut)
                        .tracksFocus(.signOut, in: tracker)
                        .accessibilityIdentifier("settings.signOut")
                        // Leaves before the rows below glide up into its place; comes in once they
                        // have made room.
                        .transition(.asymmetric(insertion: .opacity.animation(Theme.Motion.fade.delay(0.15)),
                                                removal: .opacity.animation(.easeOut(duration: 0.2))))
                }
            }
            SettingsSection {
                SettingsLinkRow(title: "首页", value: store.homeLayout.sections.first?.title, page: .home)
                    .accessibilityIdentifier("settings.home")
            }
            SettingsSection {
                SettingsLinkRow(title: "播放", value: store.preferredQuality.label, page: .playback)
                    .accessibilityIdentifier("settings.playback")
                SponsorSkipSettingsRow()
                SettingsLinkRow(title: "弹幕", value: store.danmaku.enabled ? "开" : "关", page: .danmaku)
                    .accessibilityIdentifier("settings.danmaku")
                SettingsLinkRow(title: "字幕", value: store.subtitlesOn ? store.subtitleLanguage.label : "关", page: .subtitles)
                    .accessibilityIdentifier("settings.subtitles")
            }
            SettingsSection {
                SettingsLinkRow(title: "网络加速", value: store.proxy.btrEnabled ? "开" : "关", page: .network)
                    .accessibilityIdentifier("settings.network")
                SettingsLinkRow(title: "关于", value: SettingsAboutPage.version, page: .about)
                    .accessibilityIdentifier("settings.about")
            }
        }
        // Signing in or out: the rows below the account glide to their new places.
        .animation(Theme.Motion.glide, value: signedIn)
        .navigationDestination(for: SettingsPage.self) { $0.screen }
        .defaultFocus($focus, .account)
        .confirmationDialog("退出登录？", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { signOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后，历史记录、稍后再看和收藏要重新扫码登录才能看到。")
        }
        .task(id: account.isLoggedIn) {
            detailsMissing = false
            guard account.isLoggedIn, account.details == nil else { return }
            await account.refresh()
            detailsMissing = account.isLoggedIn && account.details == nil
        }
        .task { openLaunchPage() }
        .onChange(of: account.isShowingLogin) { _, showing in
            if showing {
                if !account.isLoggedIn { holdsSignedOut = true }
            } else if holdsSignedOut {
                releaseHold()
            }
        }
    }

    /// The login has closed: once focus is back on the page (it returns to the row that opened the
    /// login as the login goes), the page shows the account as it is now.
    private func releaseHold() {
        Task {
            let deadline = ContinuousClock.now + .seconds(1)
            while tracker.current == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            holdsSignedOut = false
        }
    }

    /// 退出登录 goes with the account. Once the confirmation has closed and handed focus back to it,
    /// focus moves up to the account's first row, which stays; then the account goes.
    private func signOut() {
        Task {
            await settle(on: .signOut)
            focus = .account
            await settle(on: .account)
            await account.signOut()
        }
    }

    /// Waits, a second at most, until focus is on `target`. Asks the tracker: the focus state, read
    /// here, would say where focus was when the body last ran.
    private func settle(on target: Focus) async {
        let deadline = ContinuousClock.now + .seconds(1)
        while tracker.current != target, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @MainActor private static var openedLaunchPage = false

    /// `-settingsPage`, once per launch (the tab view may build this screen again).
    private func openLaunchPage() {
        guard !Self.openedLaunchPage, let page = LaunchOptions.value("-settingsPage").flatMap(SettingsPage.init(rawValue:)) else { return }
        Self.openedLaunchPage = true
        if let parent = page.parent { navigator?.push(parent) }
        navigator?.push(page)
    }
}

/// Who is signed in: the avatar, the name, level, membership and coins. Signed out, what signing
/// in brings.
private struct SettingsAccountIntro: View {
    /// As the page shows it (see `SettingsScreen.showsSignedIn`).
    let signedIn: Bool
    let detailsMissing: Bool

    @Environment(AccountStore.self) private var account

    var body: some View {
        Group {
            if signedIn {
                LoginAccountBadge(name: account.details?.name ?? account.profile?.displayName ?? "",
                                  details: account.details,
                                  note: account.details == nil ? (detailsMissing ? "暂时读不到等级和硬币" : "正在读取账号信息") : nil,
                                  alignment: .leading)
            } else {
                LoginAccountBadge(name: "未登录", details: nil,
                                  note: "扫码登录后，历史记录、稍后再看、\n收藏和追番会与手机同步。",
                                  isSignedOut: true, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.account")
    }
}
