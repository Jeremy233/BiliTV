import SwiftUI
import BiliKit

/// 设置 (SPEC 6.17): who is signed in on the left; on the right the account's rows, then one row
/// per page (播放, 空降助手, 弹幕, 字幕, 网络加速, 关于), each showing where it stands. Every value
/// lives in `SettingsStore` and applies at once.
///
/// `-settingsPage <playback|sponsorSkip|danmaku|subtitles|network|about|licenses>` opens a page at
/// launch, for screenshots.
struct SettingsScreen: View {
    private enum Focus: Hashable { case account }

    @Environment(AccountStore.self) private var account
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var confirmsSignOut = false
    /// The account's details were asked for and did not come.
    @State private var detailsMissing = false
    @FocusState private var focus: Focus?

    var body: some View {
        let store = SettingsStore.shared
        SettingsPageLayout(name: "settings") {
            SettingsAccountIntro(detailsMissing: detailsMissing)
        } sections: {
            SettingsSection {
                if account.isLoggedIn {
                    NavigationLink(value: Route.followingList) {
                        SettingsRowLabel(title: "关注列表", value: account.details.map { "\($0.following)" }, accessory: .chevron)
                    }
                    .settingsRow()
                    .focused($focus, equals: .account)
                    .accessibilityIdentifier("settings.following")
                    SettingsActionRow(title: "退出登录") { confirmsSignOut = true }
                        .accessibilityIdentifier("settings.signOut")
                } else {
                    SettingsActionRow(title: "扫码登录", accessory: .chevron) { account.requireLogin() }
                        .focused($focus, equals: .account)
                        .accessibilityIdentifier("settings.signIn")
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
        // The row that had focus goes away when the account changes: focus stays in the account rows.
        .onChange(of: account.isLoggedIn) { focus = .account }
        .confirmationDialog("退出登录？", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task {
                    await account.signOut()
                    focus = .account
                }
            }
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
                                  note: "扫码登录后，历史记录、稍后再看、收藏和追番会与手机同步。",
                                  isSignedOut: true, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.account")
    }
}
