import SwiftUI
import BiliKit

/// Where focus is on the channel page. `previous` and `next` are invisible stops just beyond the
/// first and last button of the featured area: moving onto one turns the stage to the neighbouring
/// season and puts focus back on its buttons, so Left and Right page through the featured seasons
/// with plain focus movement (presses and swipes alike). They only take focus while the buttons have
/// it. `entry` is an invisible strip across the top of the area that only takes focus while the
/// picker has it: Down from any channel lands there and goes on to the primary button, instead of
/// to whichever button happens to be below that channel.
enum PGCFocus: Hashable {
    case channels
    case entry
    case previous, play, follow, info, next
    case shelves
    /// The button of an empty or failed page (重新加载, 重试).
    case state

    var isInHero: Bool {
        switch self {
        case .previous, .play, .follow, .info, .next: true
        case .channels, .entry, .shelves, .state: false
        }
    }
}

/// The featured seasons of a channel (SPEC 6.12): title, tagline and tags at the lower left of the
/// key art, with 播放, 追番 and 详情. It turns to the next season every eight seconds while focus is
/// on the picker or in the sidebar; the art is the page's `HeroBackdrop`.
struct PGCFeaturedHero: View {
    let model: PGCChannelModel
    var focus: FocusState<PGCFocus?>.Binding
    /// The stage only turns by itself while the page is on screen.
    let isVisible: Bool

    /// From the bottom of the channel picker to the bottom of the buttons.
    static let height: CGFloat = 470

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?

    /// The stage turns by itself only while nobody is using the page below it: focus on its buttons
    /// holds it, and so does focus on a shelf, where it would move at the edge of the eye.
    private var isPaused: Bool {
        focus.wrappedValue?.isInHero == true || focus.wrappedValue == .shelves || player.current != nil || !isVisible
    }

    var body: some View {
        if let banner = model.currentBanner {
            let season = model.details[banner.id]
            let plan = season.map { PGCSeasonPlan(season: $0, isLoggedIn: account.isLoggedIn) }
            VStack(alignment: .leading, spacing: 40) {
                FeaturedText(banner: banner, season: season)
                buttons(banner, season: season, plan: plan)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .overlay(alignment: .bottomTrailing) {
                if model.banners.count > 1 {
                    PageDots(count: model.banners.count, current: model.featured)
                        .frame(height: PGCMetrics.buttonHeight)
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .overlay(alignment: .top) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 4)
                    .focusable(focus.wrappedValue == .channels)
                    .focused(focus, equals: .entry)
                    .accessibilityHidden(true)
            }
            .focusSection()
            // Coming down from the picker or up from any shelf: 播放 (追番 when it cannot play).
            .defaultFocus(focus, plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            .onChange(of: focus.wrappedValue) { _, stop in arrive(at: stop) }
            .onChange(of: plan?.refusal) { _, refusal in
                // The play button becomes unavailable when details arrive after a turn; focus moves on.
                if refusal != nil, focus.wrappedValue == .play { focus.wrappedValue = .follow }
            }
            .task(id: Cycle(featured: model.featured, paused: isPaused, count: model.banners.count)) { await autoAdvance() }
            .task(id: banner.id) { await prefetch() }
        }
    }

    private func buttons(_ banner: PGCBanner, season: PGCSeason?, plan: PGCSeasonPlan?) -> some View {
        HStack(spacing: 24) {
            PGCPlayButton(title: plan.map { $0.isContinuing ? $0.title : "播放" } ?? "播放", refusal: plan?.refusal,
                          identifier: "pgc.play") { play(banner) }
                .focused(focus, equals: .play)
            PGCFollowButton(seasonID: season?.seasonID ?? banner.seasonID ?? 0, channel: model.channel,
                            state: followState(banner), identifier: "pgc.follow") { focus.wrappedValue = .follow }
                .disabled(season == nil && banner.seasonID == nil)
                .focused(focus, equals: .follow)
            Button { open(banner) } label: { Label("详情", systemImage: "info.circle").font(Theme.Typography.button) }
                .buttonStyle(.glass)
                .accessibilityIdentifier("pgc.info")
                .focused(focus, equals: .info)
        }
        .overlay(alignment: .leading) { if model.banners.count > 1 { stop(.previous).offset(x: -64) } }
        .overlay(alignment: .trailing) { if model.banners.count > 1 { stop(.next).offset(x: 64) } }
    }

    private func stop(_ which: PGCFocus) -> some View {
        Color.clear
            .frame(width: 4, height: PGCMetrics.buttonHeight)
            .focusable(focus.wrappedValue?.isInHero == true)
            .focused(focus, equals: which)
            .accessibilityHidden(true)
    }

    private func followState(_ banner: PGCBanner) -> Binding<PGCFollowState> {
        Binding(get: { model.follow[banner.id] ?? PGCFollowState() }, set: { model.follow[banner.id] = $0 })
    }

    /// Focus reached an invisible stop. From the picker: on to the primary button. Beyond the first
    /// or last button: turn the page and land on the neighbouring season's buttons, the first one
    /// going forward, the last one going back.
    private func arrive(at stop: PGCFocus?) {
        switch stop {
        case .entry:
            focus.wrappedValue = primary
        case .next:
            withAnimation(Theme.Motion.fade) { model.advance(1) }
            focus.wrappedValue = primary
        case .previous:
            withAnimation(Theme.Motion.fade) { model.advance(-1) }
            focus.wrappedValue = .info
        default:
            break
        }
    }

    /// 播放, or 追番 when the season on stage will not play here.
    private var primary: PGCFocus {
        let season = model.currentBanner.flatMap { model.details[$0.id] }
        let playable = season.map { PGCSeasonPlan(season: $0, isLoggedIn: account.isLoggedIn).refusal == nil } ?? true
        return playable ? .play : .follow
    }

    private struct Cycle: Hashable {
        let featured: Int
        let paused: Bool
        let count: Int
    }

    private func autoAdvance() async {
        guard !isPaused, model.banners.count > 1 else { return }
        try? await Task.sleep(for: .seconds(8))
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.fade) { model.advance(1) }
    }

    /// Details and key art of the next season, so turning the page never waits.
    private func prefetch() async {
        guard !model.banners.isEmpty else { return }
        let next = model.banners[(model.featured + 1) % model.banners.count]
        await model.details(for: next, services)
        if let art = model.art(for: next) { _ = await ImagePipeline.shared.hero(for: art) }
    }

    private func play(_ banner: PGCBanner) {
        Task {
            guard let season = await model.details(for: banner, services) else {
                return ToastCenter.shared.show("暂时无法播放，请稍后再试", systemImage: "exclamationmark.triangle")
            }
            let plan = PGCSeasonPlan(season: season, isLoggedIn: account.isLoggedIn)
            if let refusal = plan.refusal { return ToastCenter.shared.show(refusal.message, systemImage: refusal.pgcSymbol) }
            if let request = plan.request(in: season) { player.play(request) }
        }
    }

    private func open(_ banner: PGCBanner) {
        navigator?.push(.season(banner.seasonID.map(SeasonRef.season) ?? .episode(banner.episodeID ?? 0)))
    }
}

/// Title, tagline and tags of the featured season. When the stage turns, each line fades out and
/// the next season's fades in after it, 40 ms apart; the block grows upward, so the buttons below
/// never move.
private struct FeaturedText: View {
    let banner: PGCBanner
    let season: PGCSeason?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            line(0) {
                Text(PGCText.stageTitle(PGCText.plainTitle(banner.title)))
                    .font(Theme.Typography.heroTitle)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(2)
            }
            if let tagline = banner.tagline {
                line(1) {
                    Text(tagline)
                        .font(.body)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(1)
                }
            }
            line(2) { PGCSeasonTags(season: season) }
                // Room for the tags before the details arrive, so nothing moves when they do.
                .frame(height: 34, alignment: .leading)
        }
        .frame(maxWidth: 1000, alignment: .leading)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pgc.featured")
    }

    private func line<Content: View>(_ order: Int, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .bottomLeading) {
            content().id(banner.id).transition(.pgcHeroLine(order))
        }
    }
}

/// "★ 9.8 · 2026 · 原创 · 科幻": the featured season's score, year and genres, once its details are in.
struct PGCSeasonTags: View {
    let season: PGCSeason?

    var body: some View {
        HStack(spacing: 12) {
            if let rating = season?.rating {
                Label(PGCText.rating(rating), systemImage: "star.fill")
                    .labelStyle(PGCTightLabelStyle())
                    .foregroundStyle(Theme.Palette.primaryText)
            }
            Text(parts.joined(separator: " · ")).foregroundStyle(Theme.Palette.secondaryText)
        }
        .font(Theme.Typography.meta)
        .monospacedDigit()
        .lineLimit(1)
        .opacity(season == nil ? 0 : 1)
        .animation(Theme.Motion.fade, value: season == nil)
    }

    private var parts: [String] {
        guard let season else { return [] }
        return [PGCText.year(season.publishText)].compactMap { $0 } + season.styles.prefix(3)
    }
}

/// An icon and its text close together, for a score: "★ 9.8".
struct PGCTightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// Where the stage is among the featured seasons: one longer, brighter mark for the current season.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Theme.Palette.primaryText : Theme.Palette.tertiaryText.opacity(0.6))
                    .frame(width: index == current ? 30 : 10, height: 10)
            }
        }
        .animation(Theme.Motion.snap, value: current)
        .accessibilityElement()
        .accessibilityLabel("第 \(current + 1) 个，共 \(count) 个")
    }
}
