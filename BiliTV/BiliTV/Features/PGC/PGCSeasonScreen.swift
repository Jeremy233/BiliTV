import SwiftUI
import BiliKit

/// One season (an anime, a film, a series), SPEC 6.12. Its key art fills the top right of the page
/// and fades into the room; the title, the facts, the synopsis and the one primary action sit at
/// the lower left of the first screen. The primary button plays where the user left off, or the
/// first episode, or, when the service will not play it here, says why. Below: 选集, 其他季, the
/// extras (PV, 花絮), 相关推荐.
struct SeasonScreen: View {
    let ref: SeasonRef

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(AmbientLight.self) private var ambient

    @State private var model = PGCSeasonModel()
    /// A sibling season picked in 其他季 replaces this one in place.
    @State private var sibling: SeasonRef?
    @State private var didPlaceFocus = false
    /// The safe area above the content, which the key art reaches into.
    @State private var topInset: CGFloat = 0
    /// Moves focus; never read (see `FocusTracker`): `place` says where focus is.
    @FocusState private var focus: PGCSeasonFocus?
    /// Where focus is, for the light and for actions.
    @State private var place = PGCSeasonPlace()

    private var current: SeasonRef { sibling ?? ref }

    var body: some View {
        ScreenScroll {
            ZStack(alignment: .topLeading) {
                if let season = model.season {
                    SeasonContent(season: season, model: model, focus: $focus, place: place) { sibling = .season($0) }
                } else if case let .failed(message) = model.phase {
                    ErrorStateView(message: message) { Task { await model.load(current, services, isLoggedIn: account.isLoggedIn) } }
                        .containerRelativeFrame(.vertical)
                } else {
                    SeasonSkeleton().transition(.pgcSwap)
                }
            }
            // The key art scrolls with the page, from the top edge of the screen.
            .background(alignment: .topTrailing) {
                if let art = model.season?.horizontalCover {
                    HeroBackdrop(url: PGCText.image(art, width: 1600, height: 900))
                        .offset(y: -topInset)
                        .transition(.opacity)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .modifier(PGCSeasonLight(place: place))
        .background { PGCFocusObserver(\.pgcSeasonFocus) { focusMoved(to: $0) } }
        .defaultFocus($focus, primary, priority: .userInitiated)
        .screenID("season")
        .task(id: current) { await model.load(current, services, isLoggedIn: account.isLoggedIn) }
        .onChange(of: account.isLoggedIn) { Task { await model.load(current, services, isLoggedIn: account.isLoggedIn) } }
        .onChange(of: model.season?.seasonID) {
            // First arrival: the primary button takes focus (追番 when there is nothing to play).
            // A sibling season replacing this one leaves focus where the user is.
            if !didPlaceFocus {
                didPlaceFocus = true
                focus = primary
            }
            if place.current != .below { lightRoom() }
        }
    }

    private var primary: PGCSeasonFocus { model.plan?.refusal == nil ? .play : .follow }

    /// Focus moved: the light is at the hero's strength while focus is in the header, quieter below it.
    private func focusMoved(to value: PGCSeasonFocusValue?) {
        // Focus on a season page pushed over this one is nowhere on this one.
        let new = value?.page == ObjectIdentifier(place) ? value?.focus : nil
        place.current = new
        // Nil while focus is elsewhere (the sidebar, a menu, another page): the room stays as it is.
        guard let new else { return }
        let lit = new != .below
        if lit != place.lit { withAnimation(.easeInOut(duration: 0.6)) { place.lit = lit } }
        if lit { lightRoom() }
    }

    /// The season's art lights the room while the header has focus.
    private func lightRoom() {
        guard let season = model.season else { return }
        let art = season.horizontalCover.flatMap { PGCText.image($0, width: 1600, height: 900) }
        ambient.focus(imageURL: art ?? PGCText.image(season.cover, width: 600, height: 900), tint: nil)
    }
}

/// Where focus is on a season page. The page's `@FocusState` only moves focus. Each place that takes
/// focus also publishes where it is as `pgcSeasonFocus`, which one small view of the page follows
/// (`PGCFocusObserver`).
enum PGCSeasonFocus: Hashable { case synopsis, play, follow, below }

/// Where focus is on a season page, and on which one: a season page under another in the stack must
/// not follow the focus of the page on top.
struct PGCSeasonFocusValue: Equatable {
    let page: ObjectIdentifier
    let focus: PGCSeasonFocus
}

extension FocusedValues {
    /// Where focus is on a season page (see `PGCSeasonFocus`).
    @Entry var pgcSeasonFocus: PGCSeasonFocusValue?
}

private extension View {
    /// Says that focus on this view, or on one inside it, is at `focus` on the season page of `place`.
    func publishesFocus(_ focus: PGCSeasonFocus, on place: PGCSeasonPlace) -> some View {
        focusedValue(\.pgcSeasonFocus, PGCSeasonFocusValue(page: ObjectIdentifier(place), focus: focus))
    }
}

/// Where focus is on a season page, as coarsely as what changes with it needs: set only when focus
/// crosses between the header and the rows below, and read only by the light's modifier, so moves
/// along the rows rebuild nothing.
@MainActor @Observable
final class PGCSeasonPlace {
    /// Focus is in the header: the light is at the hero's strength.
    var lit = true
    /// Where focus is now, for actions; not observed.
    @ObservationIgnored var current: PGCSeasonFocus?
}

/// The room's light on the season page: at the hero's strength while focus is in the header. A
/// modifier of its own, so that only it follows where focus is.
private struct PGCSeasonLight: ViewModifier {
    let place: PGCSeasonPlace

    func body(content: Content) -> some View {
        content.ambientBackground(intensity: place.lit ? 0.62 : 0.36)
    }
}

// MARK: - Content

private struct SeasonContent: View {
    let season: PGCSeason
    let model: PGCSeasonModel
    var focus: FocusState<PGCSeasonFocus?>.Binding
    let place: PGCSeasonPlace
    let onSibling: (Int) -> Void

    @Environment(PlayerCoordinator.self) private var player
    /// Optional: a pushed screen may not find the tab's navigator (see `pgcSeasonDestination`).
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var showsSynopsis = false
    @State private var opened: SeasonRef?

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            SeasonHeader(season: season, plan: model.plan, follow: $model.follow, focus: focus, place: place,
                         onSynopsis: { showsSynopsis = true }, onPlay: playPrimary)
                .frame(height: SeasonHeader.height, alignment: .bottomLeading)
                // One section across the screen: Up from any episode comes back to the primary button.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                .defaultFocus(focus, model.plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            // A sibling season replacing this one cross-fades the rows that belong to it, each as a
            // whole, the old over the new; the row of seasons, where focus is, stays.
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if !season.episodes.isEmpty {
                    ZStack(alignment: .topLeading) { episodes.id(season.seasonID).transition(.pgcSwap) }
                }
                if season.siblings.count > 1 { siblings }
                if !season.sections.isEmpty || !model.related.isEmpty {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                            ForEach(season.sections.filter { !$0.episodes.isEmpty }) { section in
                                Shelf(section.title, name: "section\(section.id)", items: section.episodes) { episode in
                                    lockup(episode, in: section.episodes)
                                }
                            }
                            if !model.related.isEmpty {
                                Shelf("相关推荐", name: "related", items: model.related, prefetch: PGCText.posterURL, prefetchPixels: 780) { card in
                                    PosterLockup(model: PosterModel.pgc(card)) { open(card.seasonID) }
                                }
                            }
                        }
                        .id(season.seasonID)
                        .transition(.pgcSwap)
                    }
                }
            }
            .focused(focus, equals: .below)
            .publishesFocus(.below, on: place)
        }
        .padding(.bottom, Theme.Metrics.safeV)
        .fullScreenCover(isPresented: $showsSynopsis) { PGCSynopsisSheet(season: season) }
        .pgcSeasonDestination($opened)
    }

    private var episodes: some View {
        let note = season.updateText.map { PGCText.spaced($0.replacingOccurrences(of: ", ", with: " · ")) }
        // Opens at the episode the primary button plays, so Down from it lands there.
        return ScrollViewReader { proxy in
            Shelf(season.channel == .movie ? "正片" : "选集", name: "episodes", note: note, items: season.episodes) { episode in
                lockup(episode, in: season.episodes)
            }
            .onAppear {
                guard let id = model.plan?.episode?.id, id != season.episodes.first?.id else { return }
                proxy.scrollTo(id, anchor: UnitPoint(x: 0.05, y: 0.5))
            }
        }
    }

    /// 其他季: one button per season of the series; the one on screen carries a check.
    private var siblings: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "其他季").padding(.horizontal, Theme.Metrics.safeH)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(season.siblings) { sibling in
                        let isCurrent = sibling.seasonID == season.seasonID
                        Button { if !isCurrent { onSibling(sibling.seasonID) } } label: {
                            HStack(spacing: 14) {
                                if isCurrent { Image(systemName: "checkmark") }
                                Text(sibling.title)
                                if let progress = sibling.progressText {
                                    // Hierarchical, so it darkens with the label when the button is lit by focus.
                                    Text(PGCText.spaced(progress)).foregroundStyle(.secondary)
                                }
                            }
                            .font(Theme.Typography.button)
                        }
                        .accessibilityIdentifier("sibling.\(sibling.seasonID)")
                    }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .padding(.vertical, -24)
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shelf.siblings")
    }

    /// An episode: its still, "第 N 话 标题", its length, how far the user got, and a chip when it
    /// will not play here (or is 会员 / 预告 content). No line under the title: every episode's card is
    /// the same height, so a sibling season with another last-watched episode does not move the rows.
    private func lockup(_ episode: PGCEpisode, in list: [PGCEpisode]) -> some View {
        let refusal = model.refusal(for: episode)
        let isLast = episode.id == season.user.lastEpisodeID
        var progress: Double?
        if isLast, let position = season.user.lastPosition, episode.duration > 0 { progress = min(1, position / episode.duration) }
        let card = LockupModel(
            id: "ep\(episode.id)", title: PGCText.spaced(episode.displayTitle),
            coverURL: PGCText.image(episode.cover, width: 672, height: 378),
            durationText: episode.duration > 0 ? BiliFormat.duration(Int(episode.duration)) : nil, progress: progress,
            badge: refusal?.pgcBadgeText ?? episode.badge?.text, identifier: "episode.\(episode.id)")
        return VideoLockup(model: card) {
            if let refusal {
                ToastCenter.shared.show(refusal.message, systemImage: refusal.pgcSymbol)
            } else {
                player.play(.pgcEpisode(season, episode: episode, in: list, startAt: isLast ? model.plan?.resume : nil,
                                        sourceID: card.id))
            }
        }
    }

    private func open(_ seasonID: Int) {
        if let navigator { navigator.push(.season(.season(seasonID))) } else { opened = .season(seasonID) }
    }

    private func playPrimary(fromStart: Bool) {
        guard let plan = model.plan, plan.refusal == nil, let request = plan.request(in: season, fromStart: fromStart) else { return }
        player.play(request)
    }
}

// MARK: - Header

/// The text block at the lower left of the first screen, and the poster on the right when the
/// season has no 16:9 art.
private struct SeasonHeader: View {
    let season: PGCSeason
    let plan: PGCSeasonPlan?
    @Binding var follow: PGCFollowState
    var focus: FocusState<PGCSeasonFocus?>.Binding
    let place: PGCSeasonPlace
    let onSynopsis: () -> Void
    /// Plays the primary episode; `true` from the beginning.
    let onPlay: (_ fromStart: Bool) -> Void

    /// From the top of the content to the bottom of the buttons: the first screen, less a glimpse of 选集.
    static let height: CGFloat = 720

    var body: some View {
        HStack(alignment: .bottom, spacing: 60) {
            VStack(alignment: .leading, spacing: 0) {
                line(0) {
                    Text(PGCText.stageTitle(season.title, lineLength: 13))
                        .font(Theme.Typography.heroTitle)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(2)
                        .accessibilityIdentifier("season.title")
                }
                line(1) { PGCSeasonFacts(season: season) }
                    .padding(.top, 16)
                if !season.styles.isEmpty {
                    line(2) {
                        Text(season.styles.prefix(5).joined(separator: " · "))
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .lineLimit(1)
                    }
                    .padding(.top, 6)
                }
                if !season.synopsis.isEmpty {
                    Button(action: onSynopsis) {
                        ZStack(alignment: .topLeading) {
                            Text(season.synopsis)
                                .font(.body)
                                .lineSpacing(6)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(season.seasonID)
                                .transition(.pgcHeroLine(3))
                        }
                    }
                    .buttonStyle(PGCSynopsisButtonStyle())
                    .focused(focus, equals: .synopsis)
                    .publishesFocus(.synopsis, on: place)
                    .accessibilityIdentifier("season.synopsis")
                    .padding(.top, 28)
                }
                HStack(spacing: 24) {
                    PGCPlayButton(title: plan?.title ?? "播放", refusal: plan?.refusal, identifier: "season.play") { onPlay(false) }
                        .contextMenu {
                            if plan?.isContinuing == true, plan?.refusal == nil {
                                Button("从头播放", systemImage: "backward.end") { onPlay(true) }
                                    .accessibilityIdentifier("menu.fromStart")
                            }
                        }
                        .focused(focus, equals: .play)
                        .publishesFocus(.play, on: place)
                    PGCFollowButton(seasonID: season.seasonID, channel: season.channel, state: $follow, identifier: "season.follow") {
                        focus.wrappedValue = .follow
                    }
                    .focused(focus, equals: .follow)
                    .publishesFocus(.follow, on: place)
                }
                .padding(.top, 36)
                .focusSection()
                // Coming down from the wide synopsis, the primary button, not whichever is nearer.
                .defaultFocus(focus, plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            }
            .frame(maxWidth: 1000, alignment: .leading)
            Spacer(minLength: 0)
            if season.horizontalCover == nil {
                // Only a poster to show: it stands on the right, in its own light.
                ZStack {
                    RemoteImage(url: PGCText.image(season.cover, width: 600, height: 900), maxPixel: 900)
                        .frame(width: 400, height: 600)
                        .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
                        .id(season.seasonID)
                        .transition(.pgcSwap)
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }

    /// A line of the text block; a sibling season's line fades in after this one's fades out.
    /// A soft dark shadow keeps the line readable where it reaches over the art. Only on these still
    /// lines: on the synopsis and the buttons it would be drawn again on every move of focus.
    private func line<Content: View>(_ order: Int, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .bottomLeading) {
            content().id(season.seasonID).transition(.pgcHeroLine(order))
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 1)
    }
}

/// "★ 9.4 · 2019 · 日本 · 已完结 · 26 万追番".
struct PGCSeasonFacts: View {
    let season: PGCSeason

    var body: some View {
        HStack(spacing: 12) {
            if let rating = season.rating {
                Label(PGCText.rating(rating), systemImage: "star.fill")
                    .labelStyle(PGCTightLabelStyle())
                    .foregroundStyle(Theme.Palette.primaryText)
            }
            Text(parts.joined(separator: " · ")).foregroundStyle(Theme.Palette.secondaryText)
        }
        .font(Theme.Typography.meta)
        .monospacedDigit()
        .lineLimit(1)
    }

    private var parts: [String] {
        var parts: [String] = []
        if let year = PGCText.year(season.publishText) { parts.append(year) }
        parts += season.areas.prefix(2)
        if !season.isStarted {
            parts.append("即将上线")
        } else if season.channel != .movie {
            // A film is simply out: the state and the episode count are for series.
            if season.isFinished {
                parts.append("已完结")
            } else if let latest = season.episodes.last {
                parts.append("更新至\(PGCText.number(latest, channel: season.channel))")
            }
        }
        if let follow = season.stats.followText { parts.append(follow) }
        return parts
    }
}

/// The synopsis as a quiet button: focus brings up a soft platter behind it and full-strength text.
/// Nothing moves or grows; the platter reaches past the text, so the layout stays as it is.
private struct PGCSynopsisButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SynopsisLabel(configuration: configuration) }
}

private struct SynopsisLabel: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .foregroundStyle(isFocused ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    // A surface lit by focus: brighter than the resting surface of a button.
                    .fill(Color.white.opacity(configuration.isPressed ? 0.1 : 0.14))
                    .padding(.horizontal, -24)
                    .padding(.vertical, -16)
                    .opacity(isFocused ? 1 : 0)
            }
            .animation(Theme.Motion.snap, value: isFocused)
    }
}

// MARK: - Loading

private struct SeasonSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 18) {
                PGCSkeletonBar(width: 640, height: 64)
                PGCSkeletonBar(width: 520, height: 26)
                PGCSkeletonBar(width: 960, height: 28).padding(.top, 18)
                PGCSkeletonBar(width: 920, height: 28)
                PGCSkeletonBar(width: 600, height: 28)
                HStack(spacing: 24) {
                    PGCSkeletonBar(width: 300, height: PGCMetrics.buttonHeight, radius: PGCMetrics.buttonHeight / 2)
                    PGCSkeletonBar(width: 170, height: PGCMetrics.buttonHeight, radius: PGCMetrics.buttonHeight / 2)
                }
                .padding(.top, 24)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(height: SeasonHeader.height, alignment: .bottomLeading)
            ShelfSkeleton(title: "选集")
        }
    }
}
