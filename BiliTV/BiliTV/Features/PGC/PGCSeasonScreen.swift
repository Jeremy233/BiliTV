import SwiftUI
import BiliKit

/// One season (an anime, a film, a series). The key art fills the screen; the title, the facts,
/// the synopsis and the one primary action sit at its lower left. The primary button plays where
/// the user left off, or the first episode, or, when the service will not play it here, says why.
/// Below: 选集, 其他季, the extras (PV, 花絮), 相关推荐.
struct SeasonScreen: View {
    let ref: SeasonRef

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(AmbientLight.self) private var ambient

    @State private var model = PGCSeasonModel()
    /// A sibling season picked in 其他季 replaces this one in place.
    @State private var sibling: SeasonRef?
    @State private var scrolled: CGFloat = 0
    @State private var restingTop: CGFloat?
    @State private var didPlaceFocus = false
    @FocusState private var focus: PGCSeasonFocus?

    private var current: SeasonRef { sibling ?? ref }

    var body: some View {
        ScreenScroll {
            Group {
                if let season = model.season {
                    SeasonContent(season: season, model: model, focus: $focus) { sibling = .season($0) }
                } else if case let .failed(message) = model.phase {
                    ErrorStateView(message: message) { Task { await model.load(current, services, isLoggedIn: account.isLoggedIn) } }
                        .containerRelativeFrame(.vertical)
                } else {
                    SeasonSkeleton()
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                let resting = max(restingTop ?? top, top)
                restingTop = resting
                scrolled = max(0, resting - top)
            }
        }
        .background { SeasonBackdrop(season: model.season, scrolled: scrolled) }
        .defaultFocus($focus, model.plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
        .screenID("season")
        .task(id: current) { await model.load(current, services, isLoggedIn: account.isLoggedIn) }
        .onChange(of: account.isLoggedIn) { Task { await model.load(current, services, isLoggedIn: account.isLoggedIn) } }
        .onChange(of: model.season?.seasonID) {
            // First arrival: the primary button takes focus (or 追番 when there is nothing to play).
            // A sibling season replacing this one leaves focus where the user is.
            if !didPlaceFocus {
                didPlaceFocus = true
                focus = model.plan?.refusal == nil ? .play : .follow
            }
            lightRoom()
        }
        .onChange(of: focus) { _, new in if new != nil { lightRoom() } }
    }

    private func lightRoom() {
        guard let season = model.season else { return }
        ambient.focus(imageURL: PGCText.image(season.horizontalCover ?? season.cover, width: 64, height: 64), tint: nil)
    }
}

enum PGCSeasonFocus: Hashable { case synopsis, play, follow }

// MARK: - Model

@MainActor @Observable
final class PGCSeasonModel {
    enum Phase: Equatable { case loading, loaded, failed(String) }

    private(set) var phase: Phase = .loading
    private(set) var season: PGCSeason?
    private(set) var related: [PGCSeasonCard] = []
    /// What the play URL said about the primary episode; nil when it plays or was not asked.
    private(set) var probed: PGCPlaybackError?
    private(set) var isLoggedIn = false
    private(set) var preferred: Int?
    var follow = PGCFollowState()

    var plan: PGCSeasonPlan? {
        season.map { PGCSeasonPlan(season: $0, isLoggedIn: isLoggedIn, probed: probed, preferred: preferred) }
    }

    /// Loads the season, then (when the data alone cannot tell) asks the play URL whether the
    /// primary episode plays, so the page appears with a button that is already right.
    func load(_ ref: SeasonRef, _ services: AppServices, isLoggedIn: Bool) async {
        if season == nil { phase = .loading }
        let pgc = services.pgc
        do {
            let season = try await pgc.season(ref)
            let preferred: Int? = if case let .episode(id) = ref { id } else { nil }
            let plan = PGCSeasonPlan(season: season, isLoggedIn: isLoggedIn, preferred: preferred)
            var probed: PGCPlaybackError?
            if plan.needsProbe, let id = plan.episode?.id {
                probed = await Self.ask(pgc, episodeID: id)
            }
            guard !Task.isCancelled else { return }
            self.isLoggedIn = isLoggedIn
            self.preferred = preferred
            self.probed = probed
            self.season = season
            follow = PGCFollowState(season.user)
            phase = .loaded
            related = (try? await pgc.related(seasonID: season.seasonID)) ?? []
        } catch {
            guard !Task.isCancelled, season == nil else { return }
            phase = .failed(actionErrorText(error))
        }
    }

    /// The play URL's verdict, or nil when it plays, fails, or takes longer than 2.5 seconds; the
    /// player then reports whatever happens.
    private static func ask(_ pgc: any PGCService, episodeID: Int) async -> PGCPlaybackError? {
        await withTaskGroup(of: PGCPlaybackError?.self) { group in
            group.addTask { (try? await pgc.refusal(episodeID: episodeID)) ?? nil }
            group.addTask { try? await Task.sleep(for: .seconds(2.5)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Why this episode will not play here, as far as the page knows: the season data, the play
    /// URL's answer for the primary episode, and what that answer says about similar episodes.
    func refusal(for episode: PGCEpisode) -> PGCPlaybackError? {
        guard let season else { return nil }
        if let known = PGCSeasonPlan.knownRefusal(season, episode: episode, isLoggedIn: isLoggedIn) { return known }
        guard let probed, season.episodes.contains(episode) else { return nil }
        switch probed {
        case .membershipRequired: return episode.access == .membership ? probed : nil
        case .paymentRequired: return episode.access == .paid ? probed : nil
        case .regionLocked, .drmProtected: return probed
        case .notYetPublished: return episode.id == plan?.episode?.id ? probed : nil
        }
    }
}

// MARK: - Content

private struct SeasonContent: View {
    let season: PGCSeason
    let model: PGCSeasonModel
    var focus: FocusState<PGCSeasonFocus?>.Binding
    let onSibling: (Int) -> Void

    @Environment(PlayerCoordinator.self) private var player
    /// Optional: a pushed screen may not find the tab's navigator (see `pgcSeasonDestination`).
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var showsSynopsis = false
    @State private var opened: SeasonRef?

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            SeasonHeader(season: season, plan: model.plan, follow: $model.follow, focus: focus,
                         onSynopsis: { showsSynopsis = true }, onPlay: playPrimary)
                .frame(height: SeasonHeader.height, alignment: .bottomLeading)
                // One section across the screen: Up from any episode comes back to the primary button.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                .defaultFocus(focus, model.plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if !season.episodes.isEmpty { episodes }
                if season.siblings.count > 1 { siblings }
                ForEach(season.sections.filter { !$0.episodes.isEmpty }) { section in
                    Shelf(section.title, name: "section\(section.id)", items: section.episodes) { episode in
                        lockup(episode, in: section.episodes)
                    }
                }
                if !model.related.isEmpty {
                    Shelf("相关推荐", name: "related", items: model.related) { card in
                        PosterLockup(model: PosterModel.pgc(card)) { open(card.seasonID) }
                    }
                }
            }
            .padding(.top, 40)
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .fullScreenCover(isPresented: $showsSynopsis) { SynopsisSheet(season: season) }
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
                                    Text(PGCText.spaced(progress)).foregroundStyle(.secondary)
                                }
                            }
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
    /// will not play here (or is 会员 / 预告 content).
    private func lockup(_ episode: PGCEpisode, in list: [PGCEpisode]) -> some View {
        let refusal = model.refusal(for: episode)
        let isLast = episode.id == season.user.lastEpisodeID
        var progress: Double?
        if isLast, let position = season.user.lastPosition, episode.duration > 0 { progress = min(1, position / episode.duration) }
        let card = LockupModel(
            id: "ep\(episode.id)", title: PGCText.spaced(episode.displayTitle),
            coverURL: PGCText.image(episode.cover, width: 672, height: 378),
            durationText: episode.duration > 0 ? BiliFormat.duration(Int(episode.duration)) : nil, progress: progress,
            meta: isLast ? season.user.lastPosition.map { "上次看到 \(BiliFormat.duration(Int($0)))" } : nil,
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

/// The text block at the lower left of the art.
private struct SeasonHeader: View {
    let season: PGCSeason
    let plan: PGCSeasonPlan?
    @Binding var follow: PGCFollowState
    var focus: FocusState<PGCSeasonFocus?>.Binding
    let onSynopsis: () -> Void
    /// Plays the primary episode; `true` from the beginning.
    let onPlay: (_ fromStart: Bool) -> Void

    /// From the top of the content to the bottom of the buttons: the first screen, less a glimpse of 选集.
    static let height: CGFloat = 770

    var body: some View {
        HStack(alignment: .bottom, spacing: 60) {
            VStack(alignment: .leading, spacing: 0) {
                Text(season.channel?.title ?? "剧集")
                    .font(.caption.weight(.semibold))
                    .tracking(4)
                    .foregroundStyle(.white.opacity(0.7))
                Text(PGCText.stageTitle(season.title, lineLength: 13))
                    .font(.title.weight(.semibold))
                    .lineLimit(2)
                    .padding(.top, 10)
                    .accessibilityIdentifier("season.title")
                if let original = season.originalTitle {
                    Text(original).font(.callout).foregroundStyle(.white.opacity(0.55)).lineLimit(1).padding(.top, 6)
                }
                SeasonFacts(season: season).padding(.top, 18)
                if !season.styles.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(season.styles.prefix(5), id: \.self) { style in
                            Text(style)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .overlay { Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1.5) }
                        }
                    }
                    .padding(.top, 18)
                }
                if !season.synopsis.isEmpty {
                    Button(action: onSynopsis) {
                        Text(season.synopsis)
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.84))
                            .lineSpacing(6)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(SynopsisButtonStyle())
                    .focused(focus, equals: .synopsis)
                    .accessibilityIdentifier("season.synopsis")
                    .padding(.top, 26)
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
                    PGCFollowButton(seasonID: season.seasonID, channel: season.channel, state: $follow, identifier: "season.follow") {
                        focus.wrappedValue = .follow
                    }
                    .focused(focus, equals: .follow)
                }
                .padding(.top, 34)
                .focusSection()
                // Coming down from the wide synopsis, the primary button, not whichever is nearer.
                .defaultFocus(focus, plan?.refusal == nil ? .play : .follow, priority: .userInitiated)
            }
            .frame(maxWidth: 1040, alignment: .leading)
            .shadow(color: .black.opacity(0.4), radius: 16, y: 2)
            Spacer(minLength: 0)
            if season.horizontalCover == nil {
                // Only a poster to show: it stands on the right, over its own blurred light.
                RemoteImage(url: PGCText.image(season.cover, width: 600, height: 900), maxPixel: 900)
                    .frame(width: 400, height: 600)
                    .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.55), radius: 40, y: 24)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

/// "★ 9.4 · 2019 · 日本 · 已完结 · 26 万追番".
private struct SeasonFacts: View {
    let season: PGCSeason

    var body: some View {
        HStack(spacing: 16) {
            if let rating = season.rating {
                Label(PGCText.rating(rating), systemImage: "star.fill").foregroundStyle(.white)
            }
            Text(parts.joined(separator: " · ")).foregroundStyle(.white.opacity(0.72))
        }
        .font(.callout.weight(.medium))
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

/// The synopsis as a quiet button: on focus a soft platter grows behind it and "更多" appears.
private struct SynopsisButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SynopsisLabel(configuration: configuration) }
}

private struct SynopsisLabel: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, isFocused ? 58 : 18)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.white.opacity(isFocused ? 0.16 : 0))
            }
            .overlay(alignment: .bottomTrailing) {
                if isFocused {
                    Label("更多", systemImage: "chevron.right")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.trailing, 26)
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.015 : 1), anchor: .leading)
            .padding(.horizontal, -26)
            .padding(.top, -18)
            .padding(.bottom, isFocused ? -58 : -18)
            .animation(Theme.Motion.spring, value: isFocused)
    }
}

// MARK: - Backdrop

/// The key art over the whole screen, under the sidebar. Without 16:9 art the poster, blurred,
/// fills it instead. It darkens as the shelves scroll over it.
private struct SeasonBackdrop: View {
    let season: PGCSeason?
    let scrolled: CGFloat

    var body: some View {
        ZStack {
            Theme.Palette.background
            if let season {
                if let art = season.horizontalCover {
                    PGCCrossfadeImage(url: PGCText.image(art, width: 1920, height: 1080), maxPixel: 1920)
                } else {
                    PGCCrossfadeImage(url: PGCText.image(season.cover, width: 390, height: 585), maxPixel: 480)
                        .scaleEffect(1.3)
                        .blur(radius: 70, opaque: true)
                        .saturation(1.4)
                        .opacity(0.8)
                }
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.86), location: 0), .init(color: .black.opacity(0.5), location: 0.42),
                                   .init(color: .black.opacity(0.05), location: 0.78)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .black.opacity(0), location: 0.18),
                                   .init(color: .black.opacity(0), location: 0.4), .init(color: .black.opacity(0.92), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Color.black.opacity(min(0.7, scrolled / 900))
        }
        .frame(width: Theme.Metrics.screenWidth, height: 1080)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Loading

private struct SeasonSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                PGCSkeletonBar(width: 120, height: 26)
                PGCSkeletonBar(width: 680, height: 80)
                PGCSkeletonBar(width: 520, height: 34)
                PGCSkeletonBar(width: 980, height: 30)
                PGCSkeletonBar(width: 940, height: 30)
                PGCSkeletonBar(width: 600, height: 30)
                HStack(spacing: 24) {
                    PGCSkeletonBar(width: 300, height: 78, radius: 39)
                    PGCSkeletonBar(width: 180, height: 78, radius: 39)
                }
                .padding(.top, 20)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(height: SeasonHeader.height, alignment: .bottomLeading)
            ShelfSkeleton(title: "选集")
                .padding(.top, 40)
        }
    }
}

// MARK: - Synopsis sheet

/// The full synopsis with the staff and the cast, over the season's art.
private struct SynopsisSheet: View {
    let season: PGCSeason

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .top, spacing: 90) {
            VStack(alignment: .leading, spacing: 26) {
                Text(season.title).font(.title2.weight(.semibold))
                SeasonFacts(season: season)
                Text(season.synopsis)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineSpacing(10)
                    .padding(.top, 10)
            }
            .frame(width: 980, alignment: .leading)
            // Something has to hold focus, or the remote has nothing to act on.
            .focusable()
            VStack(alignment: .leading, spacing: 56) {
                credits("制作", season.staff)
                credits(season.channel == .anime || season.channel == .guochuang ? "声优" : "演员", season.cast)
            }
            .frame(width: 560, alignment: .leading)
        }
        .padding(.horizontal, 120)
        .padding(.vertical, 110)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Theme.Palette.background
                PGCCrossfadeImage(url: PGCText.image(season.horizontalCover ?? season.cover, width: 640, height: 360), maxPixel: 640)
                    .scaleEffect(1.2)
                    .blur(radius: 80, opaque: true)
                    .opacity(0.55)
                Color.black.opacity(0.45)
            }
            .ignoresSafeArea()
        }
        .onExitCommand { dismiss() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("season.synopsisSheet")
    }

    @ViewBuilder private func credits(_ title: String, _ text: String) -> some View {
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.headline)
                ForEach(Array(lines.prefix(9).enumerated()), id: \.offset) { _, line in
                    let parts = line.split(separator: "：", maxSplits: 1).map(String.init)
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        if parts.count == 2 {
                            Text(parts[0]).foregroundStyle(.white.opacity(0.55)).frame(width: 170, alignment: .leading)
                            Text(parts[1])
                        } else {
                            Text(line)
                        }
                    }
                    .font(.callout)
                    .lineLimit(1)
                }
            }
        }
    }
}
