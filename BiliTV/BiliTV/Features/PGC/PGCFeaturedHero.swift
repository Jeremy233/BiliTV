import SwiftUI
import BiliKit

/// Where focus is on the channel page. `previous` and `next` are invisible stops just beyond the
/// first and last button of the featured area: moving onto one turns the stage to the neighbouring
/// season and puts focus back on its buttons, so Left and Right page through the featured seasons
/// with plain focus movement (presses and swipes alike). They only take focus while the buttons have
/// it. The first season has no `previous`: Left from it goes on to the sidebar. `entry` is an invisible strip across the top of the area that only takes focus while the
/// picker has it: Down from any channel lands there and goes on to the primary button, instead of
/// to whichever button happens to be below that channel.
///
/// The page's `@FocusState` only moves focus. Each place that takes focus also publishes where it is
/// as `pgcChannelFocus`, which one small view of the page follows (`PGCFocusObserver`).
enum PGCFocus: Hashable {
    case channels
    case entry
    case previous, play, follow, info, next
    case shelves
    /// The button of an empty or failed page (重新加载, 重试).
    case state

    /// The part of the page this is in, for what changes on screen with focus; nil for a state's button.
    var region: PGCRegion? {
        switch self {
        case .channels, .entry: .picker
        case .previous, .play, .follow, .info, .next: .hero
        case .shelves: .shelves
        case .state: nil
        }
    }
}

/// The parts of the channel page that what is on screen changes with.
enum PGCRegion { case picker, hero, shelves }

extension FocusedValues {
    /// Where focus is on the channel page (see `PGCFocus`).
    @Entry var pgcChannelFocus: PGCFocus?
}

/// Where focus is on the channel page, as coarsely as the views that change with it need. The page
/// sets it only when focus crosses from one part to another, and only small views and modifiers read
/// it, so a move along a shelf rebuilds neither the page nor the featured area.
@MainActor @Observable
final class PGCChannelPlace {
    /// The picker, the featured area, the shelves; nil on a state's button, in the sidebar, on another page.
    var region: PGCRegion?
    /// Focus is not on the shelves: the light is at the hero's strength.
    var lit = true
    /// Where focus is now, for actions; not observed.
    @ObservationIgnored var current: PGCFocus?
}

/// The featured seasons of a channel (SPEC 6.12): title, tagline and tags at the lower left of the
/// key art, with 播放, 追番 and 详情. It turns to the next season every eight seconds while focus is
/// on the picker or in the sidebar; the art is the page's `HeroBackdrop`. Focus arriving on its
/// invisible stops is handled by the page (`PGCScreen`), which follows where focus is.
struct PGCFeaturedHero: View {
    let model: PGCChannelModel
    /// Moves focus; never read here (see `FocusTracker`).
    var focus: FocusState<PGCFocus?>.Binding
    let place: PGCChannelPlace
    /// The stage only turns by itself while the page is on screen.
    let isVisible: Bool

    /// From the bottom of the channel picker to the bottom of the buttons.
    static let height: CGFloat = 470

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?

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
                PGCFocusStop(which: .entry, takesFocusIn: .picker, focus: focus, place: place)
                    .frame(maxWidth: .infinity)
                    .frame(height: 4)
            }
            .focusSection()
            // Coming down from the picker or up from any shelf: 播放 (追番 when it cannot play).
            .defaultFocus(focus, plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            .onChange(of: plan?.refusal) { _, refusal in
                // The play button becomes unavailable when details arrive after a turn; focus moves on.
                if refusal != nil, place.current == .play { focus.wrappedValue = .follow }
            }
            .modifier(PGCAutoAdvance(model: model, place: place, isVisible: isVisible))
            .task(id: banner.id) { await prefetch() }
        }
    }

    private func buttons(_ banner: PGCBanner, season: PGCSeason?, plan: PGCSeasonPlan?) -> some View {
        HStack(spacing: 24) {
            PGCPlayButton(title: plan.map { $0.isContinuing ? $0.title : "播放" } ?? "播放", refusal: plan?.refusal,
                          identifier: "pgc.play") { play(banner) }
                .focused(focus, equals: .play)
                .focusedValue(\.pgcChannelFocus, .play)
            PGCFollowButton(seasonID: season?.seasonID ?? banner.seasonID ?? 0, channel: model.channel,
                            state: followState(banner), identifier: "pgc.follow") { focus.wrappedValue = .follow }
                .disabled(season == nil && banner.seasonID == nil)
                .focused(focus, equals: .follow)
                .focusedValue(\.pgcChannelFocus, .follow)
            Button { open(banner) } label: { Label("详情", systemImage: "info.circle").font(Theme.Typography.button) }
                .buttonStyle(.glass)
                .accessibilityIdentifier("pgc.info")
                .focused(focus, equals: .info)
                .focusedValue(\.pgcChannelFocus, .info)
        }
        .overlay(alignment: .leading) {
            // None before the first season: Left there goes on to the sidebar, as it does from the start
            // of any row. Paging back wrapped around, and Left never left the featured area.
            if model.banners.count > 1, model.featured > 0 {
                PGCFocusStop(which: .previous, takesFocusIn: .hero, focus: focus, place: place)
                    .frame(width: 4, height: PGCMetrics.buttonHeight)
                    .offset(x: -64)
            }
        }
        .overlay(alignment: .trailing) {
            if model.banners.count > 1 {
                PGCFocusStop(which: .next, takesFocusIn: .hero, focus: focus, place: place)
                    .frame(width: 4, height: PGCMetrics.buttonHeight)
                    .offset(x: 64)
            }
        }
    }

    private func followState(_ banner: PGCBanner) -> Binding<PGCFollowState> {
        Binding(get: { model.follow[banner.id] ?? PGCFollowState() }, set: { model.follow[banner.id] = $0 })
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

/// An invisible stop of the featured area (see `PGCFocus`). It takes focus only while focus is in
/// `takesFocusIn`, which is also where it says focus is once it has it, so it keeps it until the page
/// hands focus on.
private struct PGCFocusStop: View {
    let which: PGCFocus
    let takesFocusIn: PGCRegion
    var focus: FocusState<PGCFocus?>.Binding
    let place: PGCChannelPlace

    var body: some View {
        Color.clear
            .focusable(place.region == takesFocusIn)
            .focused(focus, equals: which)
            .focusedValue(\.pgcChannelFocus, which)
            .accessibilityHidden(true)
    }
}

/// Turns the stage every eight seconds while focus is on the picker or in the sidebar: focus on its
/// buttons holds it, and so does focus on a shelf, where it would move at the edge of the eye. A
/// modifier of its own, so that only it, not the featured area, follows where focus is.
private struct PGCAutoAdvance: ViewModifier {
    let model: PGCChannelModel
    let place: PGCChannelPlace
    let isVisible: Bool

    @Environment(PlayerCoordinator.self) private var player

    private struct Cycle: Hashable {
        let featured: Int
        let paused: Bool
        let count: Int
    }

    func body(content: Content) -> some View {
        let paused = place.region == .hero || place.region == .shelves || player.current != nil || !isVisible
        content.task(id: Cycle(featured: model.featured, paused: paused, count: model.banners.count)) {
            guard !paused, model.banners.count > 1 else { return }
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.fade) { model.advance(1) }
        }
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
