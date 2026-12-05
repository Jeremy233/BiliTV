import SwiftUI
import BiliKit

/// The new-episode timetable of 番剧 or 国创. Pushed from the channel page.
struct PGCTimetableRoute: Hashable {
    let channel: PGCChannel
}

/// A channel's index, optionally with some filters already chosen (field → value).
struct PGCIndexRoute: Hashable {
    let channel: PGCChannel
    var filters: [String: String] = [:]
    var order: String?
}

extension View {
    /// The pages only the PGC screens open, registered on the roots of the 番剧影视 and 追番追剧 tabs.
    func pgcDestinations() -> some View {
        navigationDestination(for: PGCTimetableRoute.self) { PGCTimetableScreen(channel: $0.channel) }
            .navigationDestination(for: PGCIndexRoute.self) { PGCIndexScreen(route: $0) }
    }
}

extension View {
    /// Where a pushed screen opens a season when it has no navigator. SwiftUI builds pushed screens
    /// where the tab's navigator is not in the environment, and a screen pushed at launch (`-route`,
    /// `-pgcIndex`) still has none when the user acts, so `navigator?.push` alone would do nothing.
    func pgcSeasonDestination(_ season: Binding<SeasonRef?>) -> some View {
        navigationDestination(item: season) { SeasonScreen(ref: $0) }
    }
}

enum PGCMenu {
    /// Runs `action` once a long-press menu has closed and focus is back on its lockup
    /// (`isBack`), or after a second at most. A page pushed while the menu is still closing does
    /// not return focus to the lockup on Back.
    @MainActor static func afterClosing(until isBack: @escaping @MainActor () -> Bool, _ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            for _ in 0..<20 where !isBack() {
                try? await Task.sleep(for: .milliseconds(50))
            }
            action()
        }
    }
}

extension PGCChannel {
    /// The name used in launch arguments.
    var pgcLaunchName: String {
        switch self {
        case .anime: "anime"
        case .guochuang: "guochuang"
        case .movie: "movie"
        case .tv: "tv"
        case .documentary: "documentary"
        case .variety: "variety"
        }
    }
}

/// Launch arguments of the PGC screens, so that every page and state can be opened directly:
///
/// - `-pgcChannel <anime|guochuang|movie|tv|documentary|variety>`: the channel `-tab pgc` shows first.
/// - `-pgcTimetable`: opens that channel's timetable (番剧 when the channel has none).
/// - `-pgcIndex <all|field=value&…>`: opens that channel's index with these filters, e.g. `area=2`;
///   `order=<field>` picks the sort order.
/// - `-bangumiKind <anime|drama>` and `-bangumiStatus <want|watching|watched>`: what 追番追剧 shows first.
///
/// Seasons open with the shared `-route season:<id>`.
enum PGCLaunch {
    static var channel: PGCChannel? {
        LaunchOptions.value("-pgcChannel").flatMap { name in PGCChannel.allCases.first { $0.pgcLaunchName == name } }
    }

    static var bangumiKind: PGCFollowKind? {
        switch LaunchOptions.value("-bangumiKind") {
        case "anime": .anime
        case "drama": .drama
        default: nil
        }
    }

    static var bangumiStatus: PGCFollowStatus? {
        switch LaunchOptions.value("-bangumiStatus") {
        case "want": .wantToWatch
        case "watching": .watching
        case "watched": .watched
        default: nil
        }
    }

    @MainActor private static var applied = false

    /// The page the 番剧影视 tab opens on top of itself at launch, once.
    @MainActor static func takeInitialPage() -> (any Hashable)? {
        guard !applied else { return nil }
        applied = true
        let channel = channel ?? .anime
        if LaunchOptions.flag("-pgcTimetable") {
            return PGCTimetableRoute(channel: channel.hasTimeline ? channel : .anime)
        }
        if let spec = LaunchOptions.value("-pgcIndex") {
            var route = PGCIndexRoute(channel: channel)
            for pair in spec.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                if parts[0] == "order" { route.order = parts[1] } else { route.filters[parts[0]] = parts[1] }
            }
            return route
        }
        return nil
    }
}
