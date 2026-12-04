import SwiftUI
import BiliKit

/// 设置 (SPEC 6.17): who is signed in on the left; on the right the account's rows, then one row
/// per page (播放, 空降助手, 弹幕, 字幕, 网络加速, 关于), each showing where it stands. Every value
/// lives in `SettingsStore` and applies at once.
///
/// `-settingsPage <playback|sponsorSkip|danmaku|subtitles|network|about|licenses|debugPlay>` opens a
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

    var body: some View {
        let store = SettingsStore.shared
        SettingsPageLayout(name: "settings") {
            SettingsAccountIntro(detailsMissing: detailsMissing)
        } sections: {
            SettingsSection {
                // One row through signing in and out (关注列表, or 扫码登录), so the row with focus
                // never goes away under it.
                SettingsActionRow(title: account.isLoggedIn ? "关注列表" : "扫码登录",
                                  value: account.isLoggedIn ? account.details.map { "\($0.following)" } : nil,
                                  accessory: .chevron) {
                    if account.isLoggedIn { navigator?.push(.followingList) } else { account.requireLogin() }
                }
                .focused($focus, equals: .account)
                .tracksFocus(.account, in: tracker)
                .accessibilityIdentifier(account.isLoggedIn ? "settings.following" : "settings.signIn")
                if account.isLoggedIn {
                    SettingsActionRow(title: "退出登录") { confirmsSignOut = true }
                        .focused($focus, equals: .signOut)
                        .tracksFocus(.signOut, in: tracker)
                        .accessibilityIdentifier("settings.signOut")
                }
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
    let detailsMissing: Bool

    @Environment(AccountStore.self) private var account

    var body: some View {
        Group {
            if account.isLoggedIn {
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
