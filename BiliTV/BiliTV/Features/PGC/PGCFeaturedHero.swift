import SwiftUI
import BiliKit

/// Where focus is in the featured area. `previous` and `next` are invisible stops just beyond the
/// first and last button: moving onto one turns the stage to the neighbouring season and puts
/// focus back on its buttons, so Left and Right page through the featured seasons with plain
/// focus movement (swipes and clicks alike). They only take focus while the buttons have it.
enum PGCHeroFocus: Hashable { case previous, play, follow, info, next }

/// The featured seasons of a channel: title, tagline and tags over the key art, with 播放, 追番
/// and 详情. It turns to the next season every eight seconds while it does not have focus.
struct PGCFeaturedHero: View {
    let model: PGCChannelModel
    var focus: FocusState<PGCHeroFocus?>.Binding
    /// The stage only turns by itself while the page is on screen.
    let isVisible: Bool

    /// Height of the area below the channel picker; the key art behind it is taller.
    static let height: CGFloat = 520

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var cycleStart = Date()

    private var isPaused: Bool { focus.wrappedValue != nil || player.current != nil || !isVisible }

    var body: some View {
        if let banner = model.currentBanner {
            let season = model.details[banner.id]
            let plan = season.map { PGCSeasonPlan(season: $0, isLoggedIn: account.isLoggedIn) }
            VStack(alignment: .leading, spacing: 36) {
                ZStack(alignment: .bottomLeading) {
                    FeaturedText(banner: banner, season: season)
                        .id(banner.id)
                        .transition(.pgcStageExit)
                }
                .frame(maxWidth: 1080, alignment: .bottomLeading)
                buttons(banner, season: season, plan: plan)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .overlay(alignment: .bottomTrailing) {
                if model.banners.count > 1 {
                    PageDots(count: model.banners.count, current: model.featured, cycleStart: isPaused ? nil : cycleStart)
                        .padding(.bottom, 34)
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .focusSection()
            // Coming down from the picker or up from any shelf: 播放 (追番 when it cannot play).
            .defaultFocus(focus, plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            .onChange(of: focus.wrappedValue) { _, stop in turnPage(stop) }
            .onChange(of: plan?.refusal) { _, refusal in
                // The play button can only become disabled once the details arrive; focus moves on.
                if refusal != nil, focus.wrappedValue == .play { focus.wrappedValue = .follow }
            }
            .task(id: Cycle(featured: model.featured, paused: isPaused, count: model.banners.count)) { await autoAdvance() }
            .task(id: "\(banner.id) \(season == nil)") { await prefetch() }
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
            Button { open(banner) } label: {
                Image(systemName: "info").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("详情")
            .accessibilityIdentifier("pgc.info")
            .focused(focus, equals: .info)
        }
        .overlay(alignment: .leading) { if model.featured > 0 { stop(.previous).offset(x: -64) } }
        .overlay(alignment: .trailing) { if model.banners.count > 1 { stop(.next).offset(x: 64) } }
    }

    private func stop(_ which: PGCHeroFocus) -> some View {
        Color.clear
            .frame(width: 4, height: 72)
            .focusable(focus.wrappedValue != nil)
            .focused(focus, equals: which)
            .accessibilityHidden(true)
    }

    private func followState(_ banner: PGCBanner) -> Binding<PGCFollowState> {
        Binding(get: { model.follow[banner.id] ?? PGCFollowState() }, set: { model.follow[banner.id] = $0 })
    }

    /// Focus reached an invisible stop: turn the page and land on the neighbouring season's buttons,
    /// the first one going forward, the last one going back.
    private func turnPage(_ stop: PGCHeroFocus?) {
        guard stop == .next || stop == .previous else { return }
        withAnimation(.easeOut(duration: 0.13)) { model.advance(stop == .next ? 1 : -1) }
        if stop == .previous {
            focus.wrappedValue = .info
        } else {
            let season = model.currentBanner.flatMap { model.details[$0.id] }
            let playable = season.map { PGCSeasonPlan(season: $0, isLoggedIn: account.isLoggedIn).refusal == nil } ?? true
            focus.wrappedValue = playable ? .play : .follow
        }
    }

    private struct Cycle: Hashable {
        let featured: Int
        let paused: Bool
        let count: Int
    }

    private func autoAdvance() async {
        cycleStart = .now
        guard !isPaused, model.banners.count > 1 else { return }
        try? await Task.sleep(for: .seconds(8))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.13)) { model.advance(1) }
    }

    /// Details of this season and the next, and the next key art, so turning the page never waits.
    private func prefetch() async {
        guard let banner = model.currentBanner else { return }
        await model.details(for: banner, services)
        let next = model.banners[(model.featured + 1) % model.banners.count]
        if let art = PGCText.image(next.image, width: 1920, height: 1080) {
            _ = await ImagePipeline.shared.image(for: art, maxPixel: 1920)
        }
        await model.details(for: next, services)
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

/// Title, tagline and tags of the featured season. A new season's lines rise in one after another.
private struct FeaturedText: View {
    let banner: PGCBanner
    let season: PGCSeason?

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(PGCText.stageTitle(PGCText.plainTitle(banner.title)))
                .font(.title.weight(.semibold))
                .lineLimit(2)
                .pgcStageRise(0, shown: shown, reduceMotion: reduceMotion)
            if let tagline = banner.tagline {
                Text(tagline)
                    .font(.headline.weight(.regular))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
                    .pgcStageRise(1, shown: shown, reduceMotion: reduceMotion)
            }
            SeasonTags(season: season)
                .pgcStageRise(2, shown: shown, reduceMotion: reduceMotion)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 2)
        .onAppear { shown = true }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pgc.featured")
    }
}

/// "★ 9.8   2026 · 原创 · 科幻": score, year and genres, once the season's details are in.
private struct SeasonTags: View {
    let season: PGCSeason?

    var body: some View {
        HStack(spacing: 18) {
            if let rating = season?.rating {
                Label(PGCText.rating(rating), systemImage: "star.fill").foregroundStyle(.white)
            }
            Text(parts.joined(separator: " · ")).foregroundStyle(.white.opacity(0.72))
        }
        .font(.callout.weight(.medium))
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 40, alignment: .leading)
        .opacity(season == nil ? 0 : 1)
        .animation(Theme.Motion.quick, value: season == nil)
    }

    private var parts: [String] {
        guard let season else { return [] }
        return [PGCText.year(season.publishText)].compactMap { $0 } + season.styles.prefix(3)
    }
}

/// Where the stage is among the featured seasons. The current dot fills while the stage waits to turn.
private struct PageDots: View {
    let count: Int
    let current: Int
    /// When the current season came on stage; nil while the stage holds still.
    let cycleStart: Date?

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { index in
                if index == current {
                    ActiveDot(start: cycleStart)
                } else {
                    Capsule().fill(.white.opacity(0.28)).frame(width: 10, height: 10)
                }
            }
        }
        .animation(Theme.Motion.spring, value: current)
        .accessibilityElement()
        .accessibilityLabel("第 \(current + 1) 个，共 \(count) 个")
    }
}

private struct ActiveDot: View {
    let start: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil || reduceMotion)) { timeline in
            let progress = start.map { min(1, max(0, timeline.date.timeIntervalSince($0) / 8)) } ?? 1
            Capsule()
                .fill(.white.opacity(0.32))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: 10 + 26 * (reduceMotion ? 1 : progress))
                }
                .frame(width: 36, height: 10)
        }
    }
}
