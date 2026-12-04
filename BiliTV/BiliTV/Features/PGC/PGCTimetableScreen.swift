import SwiftUI
import BiliKit

/// 时间表 (SPEC 6.12): a week of new episodes, today selected in the middle of the day picker. Each
/// card shows when the episode comes out (Beijing time) and whether it is out already. A published
/// episode plays; one that is not out yet opens its season.
struct PGCTimetableScreen: View {
    let channel: PGCChannel

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    /// Optional: a pushed screen may not find the tab's navigator (see `pgcSeasonDestination`).
    @Environment(Navigator.self) private var navigator: Navigator?

    private enum Phase: Equatable { case loading, loaded, failed(String) }

    @State private var phase = Phase.loading
    @State private var week: [PGCTimelineDay] = []
    @State private var day: Date?
    @State private var opened: SeasonRef?
    /// Moves focus; never read (see `FocusTracker`): `tracker` says which card has it.
    @FocusState private var focused: String?
    /// The card with focus, whose long-press menu opens the season once focus is back on it.
    @State private var tracker = FocusTracker<String>()

    private var selected: PGCTimelineDay? { week.first { $0.date == day } }
    private var today: PGCTimelineDay? { week.first(where: \.isToday) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                PGCPageTop(title: channel == .guochuang ? "国创时间表" : "新番时间表", note: "北京时间") {
                    if !week.isEmpty {
                        GlassSegmented(selection: $day, choices: week.map { Choice(Optional($0.date), label($0)) })
                            .fixedSize()
                            .accessibilityIdentifier("timetable.days")
                    } else if phase == .loading {
                        PGCControlSkeleton(width: 860)
                    }
                }
                ZStack(alignment: .topLeading) { content }
                    // Another day fades in where the last one was; nothing slides.
                    .animation(Theme.Motion.fade, value: day)
                    .animation(Theme.Motion.fade, value: phase)
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.36)
        .defaultFocus($focused, selected?.episodes.first?.id, priority: .userInitiated)
        .screenID("pgcTimetable")
        .pgcSeasonDestination($opened)
        .task { if week.isEmpty { await load() } }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            // The day's heading and its cards, where they will be.
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                PGCSkeletonBar(width: 360, height: 40)
                GridSkeleton(columns: 4, rows: 2)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .transition(.pgcSwap)
        case let .failed(message):
            ErrorStateView(message: message) { Task { await load() } }
                .frame(height: PGCMetrics.stateHeight)
        case .loaded:
            if let selected {
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    SectionHeader(title: heading(selected), note: selected.episodes.isEmpty ? nil : "\(selected.episodes.count) 部更新")
                    if selected.episodes.isEmpty {
                        emptyDay(selected)
                    } else {
                        LockupGrid(items: selected.episodes, prefetch: { PGCText.image($0.episodeCover ?? $0.cover, width: 672, height: 378) }) { episode in
                            VideoLockup(model: card(episode)) { open(episode) }
                                .focused($focused, equals: episode.id)
                                .tracksFocus(episode.id, in: tracker)
                                .contextMenu {
                                    Button("查看详情", systemImage: "info.circle") {
                                        PGCMenu.afterClosing(until: { tracker.current == episode.id }) { open(episode.seasonID) }
                                    }
                                    .accessibilityIdentifier("menu.seasonDetail")
                                }
                        }
                    }
                }
                .padding(.horizontal, Theme.Metrics.safeH)
                .id(selected.date)
                .transition(.pgcSwap)
            } else {
                ContentUnavailableView {
                    Label("暂时没有时间表", systemImage: "calendar")
                } description: {
                    Text("这一周的更新还没有排出来。")
                } actions: {
                    Button("重新加载", systemImage: "arrow.clockwise") { Task { await load() } }
                }
                .frame(maxWidth: .infinity)
                .frame(height: PGCMetrics.stateHeight)
            }
        }
    }

    /// A day without new episodes: one sentence, and one way to a day that has some.
    private func emptyDay(_ selected: PGCTimelineDay) -> some View {
        let next = week.first { $0.date > selected.date && !$0.episodes.isEmpty }
        return ContentUnavailableView {
            Label("这一天没有新剧集", systemImage: "calendar")
        } description: {
            Text(selected.isToday ? "今天的番剧都还在路上。" : "换一天看看。")
        } actions: {
            if !selected.isToday, let today, !today.episodes.isEmpty {
                Button("回到今天") { show(today) }
            } else if let next {
                Button("看看\(label(next))") { show(next) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: PGCMetrics.stateHeight - 80)
        .focusSection()
    }

    /// Switches to `target` from a button that goes away with the day it was on; focus follows to
    /// the new day's first episode.
    private func show(_ target: PGCTimelineDay) {
        day = target.date
        guard let first = target.episodes.first?.id else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            focused = first
        }
    }

    /// "周三", or "今天".
    private func label(_ day: PGCTimelineDay) -> String { day.isToday ? "今天" : day.weekdayText }

    /// "12 月 3 日 周三", and "· 今天" on today.
    private func heading(_ day: PGCTimelineDay) -> String {
        let parts = day.dateText.split(separator: "-")
        let date = parts.count == 2 ? "\(parts[0]) 月 \(parts[1]) 日" : day.dateText
        return "\(date) \(day.weekdayText)\(day.isToday ? " · 今天" : "")"
    }

    private func card(_ episode: PGCTimelineEpisode) -> LockupModel {
        var status = "\(PGCText.spaced(episode.episodeTitle)) · \(episode.pgcStatusText)"
        if let reason = episode.delayReason { status = "停更 · \(reason)" }
        return LockupModel(id: "tt-\(episode.id)", title: episode.title,
                           coverURL: PGCText.image(episode.episodeCover ?? episode.cover, width: 672, height: 378),
                           meta: status, badge: episode.time,
                           identifier: episode.episodeID.map { "episode.\($0)" } ?? "season.\(episode.seasonID)")
    }

    private func open(_ episode: PGCTimelineEpisode) {
        guard episode.isPublished, let id = episode.episodeID else { return open(episode.seasonID) }
        player.play(.episode(epID: id, seasonID: episode.seasonID, title: "\(episode.title) \(episode.episodeTitle)",
                             cover: PGCText.image(episode.episodeCover, width: 1280, height: 720)))
    }

    private func open(_ seasonID: Int) {
        if let navigator { navigator.push(.season(.season(seasonID))) } else { opened = .season(seasonID) }
    }

    private func load() async {
        phase = .loading
        do {
            let days = try await services.pgc.timeline(channel)
            // Seven days with today in the middle.
            let center = days.firstIndex(where: \.isToday) ?? days.count / 2
            let range = max(0, center - 3)..<min(days.count, center + 4)
            week = Array(days[range])
            day = (week.first(where: \.isToday) ?? week.first)?.date
            phase = .loaded
        } catch {
            phase = .failed(actionErrorText(error))
        }
    }
}
