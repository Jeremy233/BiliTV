import SwiftUI
import Observation
import BiliKit

/// Where focus is on the home screen.
enum HomeFocus: Hashable {
    /// An item of the first row, which the hero above it shows.
    case first(String)
    /// 扫码登录 under the hero's text, signed out.
    case login
    /// An item of a row under the first.
    case shelf(HomeSection, String)
    case grid(String)

    /// In the first row, or on 扫码登录 above it.
    var isInFirstRow: Bool {
        switch self {
        case .first, .login: true
        case .shelf, .grid: false
        }
    }
}

/// Which item of the first row the hero shows, and whether focus is in that row. Like the ambient light,
/// the hero follows focus along the row once focus has rested on an item for 0.6 s (SPEC 6.1), so
/// skimming the row leaves it as it is. This lives outside the screen's state and only small views and
/// modifiers read it, so neither a move of focus nor a change of the hero rebuilds the page.
@MainActor @Observable
final class HomeHeroState {
    private(set) var shown: String? {
        didSet { if shown != oldValue { changes += 1 } }
    }
    /// Counts changes of the item shown, so the newest cover is always drawn on top.
    private(set) var changes = 0
    /// Focus is in the first row, or on 扫码登录 above it: the light is stronger, ⏯ brings a new batch
    /// and Back opens the sidebar.
    var inFirstRow = true
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var preload: Task<Void, Never>?
    /// Covers that are ready to fade in at once.
    @ObservationIgnored private var ready: Set<URL> = []

    /// Focus is on `item` in the first row.
    func follow(_ item: HomeStageItem) {
        pending?.cancel()
        guard item.id != shown else { return }
        let id = item.id, cover = item.heroCoverURL
        // The cover loads while focus rests, so that it can lead the text when the hero changes. Not
        // for an item focus only passes on its way along the row: the picture is a large download, a
        // decode and a blur, and a run along the row started one for every item it crossed.
        preload?.cancel()
        if let cover, !ready.contains(cover) {
            preload = Task(priority: .utility) { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                _ = await ImagePipeline.shared.hero(for: cover)
                if self?.ready.count ?? 0 > 64 { self?.ready.removeAll() }
                self?.ready.insert(cover)
            }
        }
        pending = Task { [weak self] in
            try? await Task.sleep(for: Theme.Motion.ambientDelay)
            // A cover still on its way gets up to half a second more; a slow network does not hold
            // the text back for longer than that.
            for _ in 0..<10 {
                guard let cover, self?.ready.contains(cover) == false else { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            self?.shown = id
        }
    }

    /// Focus left the first row before it rested: the hero stays as it is.
    func stop() {
        pending?.cancel()
        preload?.cancel()
    }

    /// Shows `id` at once: the first item when the row arrives, the next one when the shown one goes.
    func show(_ id: String?) {
        pending?.cancel()
        shown = id
    }
}

/// Makes the item the hero shows the default focus of the view it modifies. Reading the hero here, and
/// not in the body of the view it modifies, keeps a change of the hero from rebuilding that view.
struct HeroDefaultFocus: ViewModifier {
    let hero: HomeHeroState
    var focus: FocusState<HomeFocus?>.Binding
    var priority: DefaultFocusEvaluationPriority = .automatic

    func body(content: Content) -> some View {
        content.defaultFocus(focus, hero.shown.map(HomeFocus.first), priority: priority)
    }
}

/// The top of the home screen (SPEC 6.1). The cover of the item the hero shows fills the top right,
/// sharp, fading into the light along its left and bottom edges; the text block sits on the left; the
/// first row runs along the bottom, over the faded edge, and drives both.
struct HomeHero: View {
    let items: [HomeStageItem]
    /// The section of the first row: 继续观看, 关注更新, 稍后再看 or 为你推荐.
    let section: HomeSection
    let model: HomeModel
    let hero: HomeHeroState
    /// Signed out: 扫码登录 under the text.
    let showsLogin: Bool
    var focus: FocusState<HomeFocus?>.Binding
    let tracker: FocusTracker<HomeFocus>
    let play: (HomeStageItem) -> Void
    let menu: (HomeStageItem) -> [MenuAction]
    let login: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HeroMetrics.textToRow) {
            VStack(alignment: .leading, spacing: 40) {
                // Signed out, the line beside 扫码登录 takes the place of the hint: both do not fit
                // above the row with a title of two lines.
                HeroText(items: items, section: section, showsHint: !showsLogin, model: model, hero: hero)
                if showsLogin {
                    HStack(spacing: 32) {
                        Button(action: login) { Label("扫码登录", systemImage: "qrcode").reportsFocus() }
                            .primaryAction()
                            .focused(focus, equals: .login)
                            .tracksFocus(.login, in: tracker)
                            .accessibilityIdentifier("home.login")
                        Text("登录后可以续播，看关注更新和稍后再看")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
            }
            .padding(.leading, Theme.Metrics.safeH)
            .frame(width: Theme.Metrics.screenWidth, height: HeroMetrics.textArea, alignment: .bottomLeading)
            // Up from anywhere in the row reaches 扫码登录. Only then: an empty section above the row
            // would swallow Up.
            .modifier(FocusSectionIf(showsLogin))

            FirstRow(items: items, batch: model.batch, hero: hero, focus: focus, tracker: tracker, play: play, menu: menu)
        }
        .background(alignment: .topTrailing) {
            HeroCover(items: items, hero: hero)
                // Up to the top edge of the screen: the page starts below the tab's safe area.
                .offset(y: -HeroMetrics.topInset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.hero")
    }
}

/// Sizes of the hero on the 1920×1080 screen.
enum HeroMetrics {
    /// The top safe area of a tab's root screen: the page starts this far below the top of the screen,
    /// and the cover reaches up past it to the screen's edge.
    static let topInset: CGFloat = 120
    /// The cover: the right two thirds of the screen.
    static let cover = CGSize(width: 1280, height: 720)
    /// From the top of the page to the bottom of the text block, which stands on this line.
    static let textArea: CGFloat = 356
    /// From the text block to the first row, whose covers start 540 pt from the top of the screen.
    /// Any lower and the focus engine scrolls the page up when focus first lands in the row, to keep
    /// the focused lockup clear of the bottom edge.
    static let textToRow: CGFloat = 64
    static let textWidth: CGFloat = 760
}

/// `.focusSection()` when `isOn`.
private struct FocusSectionIf: ViewModifier {
    let isOn: Bool

    init(_ isOn: Bool) { self.isOn = isOn }

    func body(content: Content) -> some View {
        if isOn { content.focusSection() } else { content }
    }
}

// MARK: - Cover

/// The cover of the item the hero shows: a new one fades in over the old in 0.8 s, and the old one
/// then fades out in 0.4 s.
///
/// One `HeroBackdrop` per item rather than one whose address changes: `HeroBackdrop` removes the old
/// picture as soon as the new one is in, but a cover is transparent along its faded edges, so the old
/// one still showed through there and vanished in a single frame.
private struct HeroCover: View {
    let items: [HomeStageItem]
    let hero: HomeHeroState

    var body: some View {
        let item = items.first { $0.id == hero.shown } ?? items.first
        ZStack {
            if let item {
                HeroBackdrop(url: item.heroCoverURL, size: HeroMetrics.cover)
                    .id(item.id)
                    .zIndex(Double(hero.changes))
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .opacity.animation(.easeInOut(duration: 0.4).delay(0.8))))
            }
        }
        .frame(width: HeroMetrics.cover.width, height: HeroMetrics.cover.height)
    }
}

// MARK: - Text

/// The text block, for the item the hero shows. When the item changes, the old lines fade out in
/// 0.15 s and the new ones fade in once those are nearly gone, so two titles never show over each
/// other: the title first, the lines around it 40 ms later (SPEC 3.5). The cover, which starts at
/// once, leads. Each item's lines are laid out on their own, so nothing moves when a title has one
/// line instead of two.
private struct HeroText: View {
    let items: [HomeStageItem]
    let section: HomeSection
    let showsHint: Bool
    let model: HomeModel
    let hero: HomeHeroState

    var body: some View {
        let item = items.first { $0.id == hero.shown } ?? items[0]
        ZStack(alignment: .bottomLeading) {
            HeroLines(item: item, section: section, showsHint: showsHint, details: model.details[item.id])
                .id(item.id)
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.15))))
        }
        .frame(width: HeroMetrics.textWidth, alignment: .bottomLeading)
        .task(id: item.id) {
            // The 合集 and play count of this item, then of its neighbours, so a step along the row
            // finds their lines ready. Recommendations carry their play count already.
            guard section != .recommended, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
            for neighbour in [index, index + 1, index - 1] where items.indices.contains(neighbour) {
                await model.loadDetails(for: items[neighbour])
            }
        }
    }
}

private struct HeroLines: View {
    let item: HomeStageItem
    let section: HomeSection
    /// "按下继续播放" under the lines.
    let showsHint: Bool
    let details: HomeStageDetails?

    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kicker
                .modifier(HeroFade(shown: shown, delay: HeroFade.title + 0.04))
            Text(HomeFormat.heroTitle(item.title))
                .font(Theme.Typography.heroTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(2)
                .padding(.top, 14)
                .accessibilityIdentifier("home.heroTitle")
                .modifier(HeroFade(shown: shown, delay: HeroFade.title))
            VStack(alignment: .leading, spacing: 0) {
                Text(HomeFormat.heroMeta(item, details: details))
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(1)
                    // The 合集 and play count arrive a moment after the item: the line fades to them.
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.fade, value: details)
                    .padding(.top, 18)
                if section == .resume, let progress = item.progress, let duration = item.duration, let fraction = item.fraction {
                    HStack(spacing: 20) {
                        HeroProgress(value: fraction).frame(width: 360)
                        Text(HomeFormat.remaining(progress: progress, duration: duration))
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                    .padding(.top, 30)
                }
                if showsHint {
                    Text(section == .resume ? "按下继续播放" : "按下开始播放")
                        .foregroundStyle(Theme.Palette.tertiaryText)
                        .padding(.top, 26)
                }
            }
            .font(Theme.Typography.meta)
            .monospacedDigit()
            .modifier(HeroFade(shown: shown, delay: HeroFade.title + 0.04))
        }
        // Back from the player, the history moves on: where it left off, the bar and what is left
        // change in place.
        .animation(Theme.Motion.fade, value: item.progress)
        .onAppear { shown = true }
    }

    /// "继续观看 · 昨晚在手机上看到 12:48", "关注更新 · 3 小时前", "为你推荐".
    private var kicker: some View {
        HStack(spacing: 12) {
            Text(section.title)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.Palette.primaryText)
            if let line = kickerLine {
                Text("·")
                Text(line).monospacedDigit()
            }
        }
        .font(Theme.Typography.meta)
        .foregroundStyle(Theme.Palette.secondaryText)
        .lineLimit(1)
    }

    private var kickerLine: String? {
        switch section {
        case .resume: HomeFormat.resumeLine(device: item.device, viewedAt: item.viewedAt, progress: item.progress)
        case .following: HomeFormat.ago(item.card?.published)
        case .watchLater, .live, .recommended: nil
        }
    }
}

/// One part of the hero's text fading in when its item arrives: 0.35 s, `delay` after the item.
private struct HeroFade: ViewModifier {
    /// When the title starts: as the old lines, fading out in 0.15 s, are nearly gone.
    static let title = 0.1

    let shown: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .animation(Theme.Motion.fade.delay(delay), value: shown)
    }
}

/// The watched part of the item the hero shows.
private struct HeroProgress: View {
    let value: Double

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.24))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(Theme.Palette.accent).frame(width: proxy.size.width * min(1, max(0, value)))
                }
            }
            .frame(height: 6)
    }
}

// MARK: - First row

/// The first row: 16:9 lockups under the hero's text and over the bottom of its cover.
private struct FirstRow: View {
    let items: [HomeStageItem]
    /// A new batch of recommendations fades in over the old one.
    let batch: Int
    let hero: HomeHeroState
    var focus: FocusState<HomeFocus?>.Binding
    let tracker: FocusTracker<HomeFocus>
    let play: (HomeStageItem) -> Void
    let menu: (HomeStageItem) -> [MenuAction]

    @Environment(FollowStore.self) private var follows

    var body: some View {
        ScrollView(.horizontal) {
            // At most twelve, built whole so every cover loads with the page, and so a new batch
            // (换一批, 不感兴趣) has its cards there at once to take focus from the old ones. Lazy, the
            // card that had focus went with the old batch before the new first card was built, and
            // focus was left nowhere.
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(items) { item in
                    VideoLockup(model: item.lockup(isFollowed: item.card.map { follows.isFollowed($0.ownerMID) } ?? false)) { play(item) }
                        .stageItemMenu(item, extra: menu(item))
                        .focused(focus, equals: .first(item.id))
                        .tracksFocus(.first(item.id), in: tracker)
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, 30)
            .animation(Theme.Motion.fade, value: batch)
        }
        .scrollClipDisabled()
        .padding(.vertical, -30)
        // Coming back up into the row lands on the item the hero shows, not on whatever is straight above.
        .modifier(HeroDefaultFocus(hero: hero, focus: focus, priority: .userInitiated))
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.firstRow")
    }

}

extension View {
    /// The long-press menu of a first-row item: the video menu with the row's extras, or, for an
    /// episode, the way to its season and the extras.
    @ViewBuilder func stageItemMenu(_ item: HomeStageItem, extra: [MenuAction]) -> some View {
        switch item.target {
        case let .video(card):
            videoContextMenu(card, extra: extra)
        case let .episode(epID):
            modifier(EpisodeMenu(epID: epID, extra: extra))
        }
    }
}

private struct EpisodeMenu: ViewModifier {
    let epID: Int
    let extra: [MenuAction]

    @Environment(Navigator.self) private var navigator: Navigator?

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("查看剧集", systemImage: "info.circle") { navigator?.push(.season(.episode(epID))) }
                .accessibilityIdentifier("menu.season")
            ForEach(extra) { action in
                Button(action.title, systemImage: action.systemImage, role: action.isDestructive ? .destructive : nil, action: action.perform)
                    .accessibilityIdentifier("menu.\(action.id)")
            }
        }
    }
}

extension HomeStageItem {
    /// The item as a lockup of the first row: `video.<bvid>` like every video lockup, `episode.<epid>`
    /// for an episode. A resumed item says how much is left.
    func lockup(isFollowed: Bool) -> LockupModel {
        switch target {
        case let .video(card):
            let left = progress.flatMap { progress in duration.map { HomeFormat.remaining(progress: progress, duration: $0) } }
            return LockupModel(card, meta: left, isFollowed: isFollowed)
        case let .episode(epID):
            return LockupModel(id: id, title: title, coverURL: coverURL(width: 672, height: 378),
                               durationText: duration.map(BiliFormat.duration), progress: fraction, meta: subtitle,
                               badge: badge, identifier: "episode.\(epID)")
        }
    }

    /// The cover for the hero, sharp at its size (1280 pt, decoded up to 1600 pixels).
    var heroCoverURL: URL? { coverURL(width: 1600, height: 900) }

    /// Bilibili's image service resizes on the fly: `…jpg@672w_378h_1c.webp`.
    func coverURL(width: Int, height: Int) -> URL? {
        cover.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
    }
}

// MARK: - Loading

/// The hero while it loads: still placeholders where the text and the first row will be (SPEC 3.5).
struct HomeHeroSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: HeroMetrics.textToRow) {
            VStack(alignment: .leading, spacing: 0) {
                bar(width: 210, height: 26)
                bar(width: 640, height: 54).padding(.top, 22)
                bar(width: 430, height: 54).padding(.top, 14)
                bar(width: 380, height: 26).padding(.top, 24)
                bar(width: 360, height: 6).padding(.top, 42)
                bar(width: 150, height: 26).padding(.top, 34)
            }
            .padding(.leading, Theme.Metrics.safeH)
            .frame(width: Theme.Metrics.screenWidth, height: HeroMetrics.textArea, alignment: .bottomLeading)
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(0..<4, id: \.self) { _ in SkeletonLockup() }
            }
            .padding(.leading, Theme.Metrics.safeH)
        }
        .accessibilityElement()
        .accessibilityIdentifier("home.loading")
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: min(8, height / 2)).fill(Theme.Palette.placeholder).frame(width: width, height: height)
    }
}
