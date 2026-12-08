import SwiftUI

/// 更多 (SPEC 6.14), the app's own list over the picture: 倍速, 字幕, 播放方式, 定时暂停, 弹幕设置,
/// 空降助手, 人像防挡 and 统计信息. A row with choices opens them in place of the list; a choice
/// applies at once and goes back to the list it came from, with focus on its row; Back goes back
/// one level, and from the first closes the panel.
///
/// The transport bar's own menus cannot do that: tvOS closes the whole menu after any choice in it,
/// whatever the menu asks for (`keepsMenuPresented` included), and a menu whose contents are made
/// as it opens is left out or shows empty.
struct PlayerMorePanel: View {
    let session: PlaybackSession
    /// Takes the panel away; `then` runs once it has gone (a sign-in screen cannot come up over a
    /// panel still on its way out).
    let close: (_ then: (() -> Void)?) -> Void

    /// What the panel shows: the list, or the choices of one of its rows.
    enum Page: Hashable {
        case root, danmaku
        case choices(Row)

        /// Where Back goes, and where a choice returns to.
        var parent: Page? {
            switch self {
            case .root: nil
            case .danmaku: .root
            case let .choices(row): row.isDanmaku ? .danmaku : .root
            }
        }
    }

    /// A row of a list; also the focus of the panel.
    enum Row: String, Hashable {
        case speed, subtitles, playMode, sleepTimer, danmaku, sponsorSkip, danmakuMask, stats
        case area, fontScale, opacity, scrollSpeed, density

        var isDanmaku: Bool { [.area, .fontScale, .opacity, .scrollSpeed, .density].contains(self) }
    }

    /// One choice of a row: its label, whether it is the current one, what choosing it does.
    struct Choice {
        let label: String
        let isOn: Bool
        let choose: () -> Void
    }

    @State private var page: Page = .root
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // The picture stays in view, a little darker.
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .padding(.horizontal, SettingsMetrics.rowInset)
                content
                    .id(page)
                    .transition(.opacity)
                if let note {
                    SettingsFooter(text: note)
                }
            }
            .padding(24)
            .frame(width: 660, alignment: .leading)
            .background(PlayerPanelPalette.sheet.opacity(0.92), in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
            .padding(.trailing, 80)
            .padding(.bottom, 120)
            .focusSection()
        }
        .animation(Theme.Motion.fade, value: page)
        .onExitCommand { back() }
        .defaultFocus($focus, initialFocus)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.more")
    }

    // MARK: - Pages

    @ViewBuilder private var content: some View {
        switch page {
        case .root:
            VStack(spacing: 0) {
                link(.speed, "倍速", value: speedLabel(session.speed))
                subtitlesRow
                link(.playMode, "播放方式", value: session.playMode.label)
                link(.sleepTimer, "定时暂停", value: session.sleepTimer?.label ?? "不开启")
                link(.danmaku, "弹幕设置", value: nil)
                link(.sponsorSkip, "空降助手", value: SponsorSkipSettings.shared.isOn ? SponsorSkipSettings.shared.mode.label : "关闭")
                toggle(.danmakuMask, "人像防挡", isOn: session.settings.danmaku.avoidPeople) {
                    session.setDanmaku { $0.avoidPeople.toggle() }
                }
                toggle(.stats, "统计信息", isOn: session.settings.showStats) { session.setShowStats(!session.settings.showStats) }
            }
        case .danmaku:
            let d = session.settings.danmaku
            VStack(spacing: 0) {
                link(.area, "显示区域", value: d.area.label)
                link(.fontScale, "字号", value: label(DanmakuSettings.fontScales, d.fontScale))
                link(.opacity, "不透明度", value: label(DanmakuSettings.opacities, d.opacity))
                link(.scrollSpeed, "速度", value: label(DanmakuSettings.speeds, d.scrollDuration))
                link(.density, "密度", value: label(DanmakuSettings.densities, d.maxOnScreen))
            }
        case let .choices(row):
            let list = choices(row)
            // Most lists are a few choices; only a long one (many subtitle tracks) scrolls.
            if list.count > 9 {
                ScrollView { choiceRows(row, list) }
                    .scrollClipDisabled()
                    .frame(height: 640)
            } else {
                choiceRows(row, list)
            }
        }
    }

    private func choiceRows(_ row: Row, _ list: [Choice]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, choice in
                Button {
                    choice.choose()
                    goBack(from: row)
                } label: {
                    SettingsRowLabel(title: choice.label, accessory: choice.isOn ? .checkmark : .none)
                }
                .settingsRow()
                .focused($focus, equals: "\(row.rawValue).\(index)")
                .accessibilityIdentifier("player.more.\(row.rawValue).\(index)")
            }
        }
    }

    /// 字幕: its choices, or, when the video's subtitles need an account, the way to sign in.
    @ViewBuilder private var subtitlesRow: some View {
        let captions = session.captions
        if !captions.tracks.isEmpty {
            link(.subtitles, "字幕", value: captions.current?.name ?? "关闭")
        } else if session.info?.subtitlesNeedLogin == true {
            Button {
                let session = session
                close { session.showsLogin = true }
            } label: {
                SettingsRowLabel(title: "字幕", value: "登录后可用", accessory: .chevron)
            }
            .settingsRow()
            .focused($focus, equals: Row.subtitles.rawValue)
            .accessibilityIdentifier("player.more.subtitles")
        }
    }

    private func link(_ row: Row, _ title: String, value: String?) -> some View {
        Button { open(row) } label: { SettingsRowLabel(title: title, value: value, accessory: .chevron) }
            .settingsRow()
            .focused($focus, equals: row.rawValue)
            .accessibilityIdentifier("player.more.\(row.rawValue)")
    }

    private func toggle(_ row: Row, _ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { SettingsRowLabel(title: title, value: isOn ? "开" : "关") }
            .settingsRow()
            .focused($focus, equals: row.rawValue)
            .accessibilityIdentifier("player.more.\(row.rawValue)")
    }

    // MARK: - Choices

    private func choices(_ row: Row) -> [Choice] {
        let s = session
        let d = s.settings.danmaku
        func danmaku<V: Equatable>(_ options: [(V, String)], _ current: V, _ apply: @escaping (inout DanmakuSettings, V) -> Void) -> [Choice] {
            options.map { value, label in Choice(label: label, isOn: value == current) { s.setDanmaku { apply(&$0, value) } } }
        }
        switch row {
        case .speed:
            return [0.5, 0.75, 1, 1.25, 1.5, 2].map { (rate: Float) in
                Choice(label: speedLabel(rate), isOn: rate == s.speed) { s.setSpeed(rate) }
            }
        case .subtitles:
            let current = s.captions.current
            return [Choice(label: "关闭", isOn: current == nil) { s.selectCaptions(nil) }]
                + s.captions.tracks.map { track in Choice(label: track.name, isOn: track == current) { s.selectCaptions(track) } }
        case .playMode:
            return PlayerPlayMode.allCases.map { mode in Choice(label: mode.label, isOn: mode == s.playMode) { s.playMode = mode } }
        case .sleepTimer:
            return [Choice(label: "不开启", isOn: s.sleepTimer == nil) { s.setSleepTimer(nil) }]
                + PlayerSleepTimer.choices.map { timer in Choice(label: timer.label, isOn: timer == s.sleepTimer) { s.setSleepTimer(timer) } }
        case .sponsorSkip:
            let settings = SponsorSkipSettings.shared
            let current: SponsorSkipSettings.Mode? = settings.isOn ? settings.mode : nil
            return [Choice(label: "关闭", isOn: current == nil) { s.setSponsorSkip(nil) }]
                + SponsorSkipSettings.Mode.allCases.map { mode in Choice(label: mode.label, isOn: mode == current) { s.setSponsorSkip(mode) } }
        case .area:
            return danmaku(DanmakuSettings.Area.allCases.map { ($0, $0.label) }, d.area) { $0.area = $1 }
        case .fontScale:
            return danmaku(DanmakuSettings.fontScales, d.fontScale) { $0.fontScale = $1 }
        case .opacity:
            return danmaku(DanmakuSettings.opacities, d.opacity) { $0.opacity = $1 }
        case .scrollSpeed:
            return danmaku(DanmakuSettings.speeds, d.scrollDuration) { $0.scrollDuration = $1 }
        case .density:
            return danmaku(DanmakuSettings.densities, d.maxOnScreen) { $0.maxOnScreen = $1 }
        case .danmaku, .danmakuMask, .stats:
            return []
        }
    }

    // MARK: - Moving between pages

    private var title: String {
        switch page {
        case .root: "更多"
        case .danmaku: "弹幕设置"
        case let .choices(row): rowTitle(row)
        }
    }

    /// Under 空降助手's choices while it is off: what turning it on sends (SPEC 6.20).
    private var note: String? {
        guard page == .choices(.sponsorSkip), !SponsorSkipSettings.shared.isOn else { return nil }
        return "片段数据来自第三方社区。开启后会把在播视频的编号发送给该服务。"
    }

    /// Focus as a page opens: the current choice, or the first row.
    private var initialFocus: String {
        switch page {
        case .root: Row.speed.rawValue
        case .danmaku: Row.area.rawValue
        case let .choices(row): "\(row.rawValue).\(choices(row).firstIndex(where: \.isOn) ?? 0)"
        }
    }

    private func open(_ row: Row) {
        if row == .danmaku { show(.danmaku, focusing: Row.area.rawValue); return }
        show(.choices(row), focusing: "\(row.rawValue).\(choices(row).firstIndex(where: \.isOn) ?? 0)")
    }

    /// A choice made: back to the list the row is in, with focus on the row.
    private func goBack(from row: Row) {
        show(row.isDanmaku ? .danmaku : .root, focusing: row.rawValue)
    }

    /// Back: one level up, with focus on the row that was open; from the first level, the panel goes.
    private func back() {
        guard let parent = page.parent else { return close(nil) }
        let row: String = switch page {
        case .danmaku: Row.danmaku.rawValue
        case let .choices(row): row.rawValue
        case .root: Row.speed.rawValue
        }
        show(parent, focusing: row)
    }

    private func show(_ next: Page, focusing target: String) {
        page = next
        // The page's rows are new views: focus is placed once they are there.
        Task { @MainActor in
            await Task.yield()
            focus = target
        }
    }

    private func rowTitle(_ row: Row) -> String {
        switch row {
        case .speed: "倍速"
        case .subtitles: "字幕"
        case .playMode: "播放方式"
        case .sleepTimer: "定时暂停"
        case .danmaku: "弹幕设置"
        case .sponsorSkip: "空降助手"
        case .danmakuMask: "人像防挡"
        case .stats: "统计信息"
        case .area: "显示区域"
        case .fontScale: "字号"
        case .opacity: "不透明度"
        case .scrollSpeed: "速度"
        case .density: "密度"
        }
    }

    private func speedLabel(_ rate: Float) -> String { String(format: "%g×", rate) }

    private func label<V: Equatable>(_ options: [(V, String)], _ value: V) -> String {
        options.first { $0.0 == value }?.1 ?? ""
    }
}
