import SwiftUI
import Observation
import BiliKit

// MARK: - Rooms the lists have shown

/// Every room a live list has shown, by room id. A room opened from a list finds its neighbours'
/// streamers here, so the channel-surfing banner can name them before their rooms load.
@MainActor
enum LiveDirectory {
    private static var cards: [Int: LiveRoomCard] = [:]
    /// The parent areas, once a page has loaded them: an area page opened from the live home names
    /// its sub-areas at once.
    static var areas: [LiveArea]?

    static func remember(_ list: some Sequence<LiveRoomCard>) {
        for card in list { cards[card.roomID] = card }
    }

    static func card(_ roomID: Int) -> LiveRoomCard? { cards[roomID] }

    /// A room opened from a list. The list goes along as the channels Up and Down surf through.
    static func playRequest(for card: LiveRoomCard, in list: [LiveRoomCard], sourceID: String) -> PlayRequest {
        remember(list)
        return PlayRequest(kind: .live(roomID: card.roomID), title: card.title, cover: card.cover,
                           thumbnail: card.lockupCover,
                           queue: list.map { .live(roomID: $0.roomID, title: $0.title, cover: $0.cover) },
                           sourceID: sourceID)
    }
}

extension LiveRoomCard {
    /// The cover at the size a live card draws it: in memory once the card has been on screen, so the
    /// room's curtain can show it in its first frame.
    var lockupCover: URL? { coverURL(width: 672, height: 378) }
}

/// What is known about a room before its detail loads: enough for the banner and the curtain.
struct LiveEntry: Hashable, Identifiable {
    var id: Int { roomID }
    let roomID: Int
    var title: String
    var cover: URL?
    /// The cover as a card showed it, which is likely in memory.
    var thumbnail: URL?
    var streamerUID = 0
    var streamerName: String?
    var streamerFace: URL?
    var area: String?
    var viewersText: String?

    init(_ card: LiveRoomCard) {
        roomID = card.roomID
        title = card.title
        cover = card.cover
        thumbnail = card.lockupCover
        streamerUID = card.streamerUID
        streamerName = card.streamerName.isEmpty ? nil : card.streamerName
        streamerFace = card.streamerFace
        area = card.areaName
        viewersText = card.viewersText
    }

    init(roomID: Int, title: String, cover: URL?, thumbnail: URL? = nil) {
        self.roomID = roomID
        self.title = title
        self.cover = cover
        self.thumbnail = thumbnail
    }

    /// The room a play request opens, completed from the directory when a list showed it.
    @MainActor init?(_ request: PlayRequest) {
        guard case let .live(roomID) = request.kind else { return nil }
        if let card = LiveDirectory.card(roomID) {
            self.init(card)
        } else {
            self.init(roomID: roomID, title: request.title, cover: request.cover, thumbnail: request.thumbnail)
        }
    }
}

// MARK: - The live card

fileprivate extension LockupModel {
    /// A live room as a video lockup: viewers on the cover, the streamer and the area under the title.
    /// No "直播中" tag: on the live pages every card is live (SPEC 6.13). `section` keeps the lockup's
    /// id unique when a room shows twice on a screen.
    init(live card: LiveRoomCard, section: String, isFollowed: Bool = false) {
        self.init(id: "\(section).\(card.roomID)", title: card.title, coverURL: card.lockupCover,
                  durationText: card.viewersText, ownerName: card.streamerName.isEmpty ? nil : card.streamerName,
                  ownerFace: card.streamerFace.flatMap { URL(string: "\($0.absoluteString)@96w_96h_1c.webp") },
                  meta: card.areaName, isFollowed: isFollowed, identifier: "live.\(card.roomID)")
    }
}

/// The live card of SPEC 6.13: 16:9 cover with the viewer count, title, streamer avatar and name,
/// and area. Holding Select offers the streamer's page and the room's area.
struct LiveRoomLockup: View {
    let card: LiveRoomCard
    let section: String
    var width: CGFloat = Theme.Metrics.columnWidth(4)
    /// False inside the player: a page pushed from there would open under it, out of sight.
    var showsMenu = true
    let action: () -> Void

    @Environment(FollowStore.self) private var follows

    var body: some View {
        VideoLockup(model: LockupModel(live: card, section: section, isFollowed: follows.isFollowed(card.streamerUID)),
                    width: width, action: action)
            .modifier(LiveContextMenu(card: card, isOffered: showsMenu))
    }
}

/// The long-press menu of a live card: 主播主页 and the room's area.
private struct LiveContextMenu: ViewModifier {
    let card: LiveRoomCard
    let isOffered: Bool

    @Environment(Navigator.self) private var navigator: Navigator?

    func body(content: Content) -> some View {
        if isOffered, let navigator {
            content.contextMenu {
                if card.streamerUID > 0 {
                    Button("主播主页", systemImage: "person.crop.circle") {
                        navigator.push(.uploader(mid: card.streamerUID, name: card.streamerName))
                    }
                    .accessibilityIdentifier("menu.uploader")
                }
                if let parent = card.parentAreaID, let area = card.areaID, let name = card.areaName {
                    Button("更多「\(name)」直播", systemImage: "square.grid.2x2") {
                        navigator.push(.liveArea(parentID: parent, areaID: area, name: card.parentAreaName ?? name))
                    }
                    .accessibilityIdentifier("menu.liveArea")
                }
            }
        } else {
            content
        }
    }
}

/// The symbol of a parent area. The API has none for parent areas, so they are matched by name.
func liveAreaSymbol(_ name: String) -> String {
    switch name {
    case "娱乐": "sparkles"
    case "网游": "gamecontroller"
    case "手游": "iphone.gen3"
    case "单机游戏": "arcade.stick"
    case "虚拟主播": "theatermasks"
    case "电台": "radio"
    case "生活": "cup.and.saucer"
    case "知识": "book"
    case "赛事": "trophy"
    case "互动玩法": "hand.tap"
    case "聊天": "bubble.left.and.bubble.right"
    case "购物": "bag"
    default: "dot.radiowaves.left.and.right"
    }
}

// MARK: - States

/// A state with one sentence and one thing to do (SPEC 3.6, 5.3), for the cases the shared state
/// views do not word: nothing live right now, an area list the service refused.
struct LiveStateView: View {
    let title: String
    let message: String
    var systemImage = "dot.radiowaves.left.and.right"
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            Button(actionTitle, action: action)
        }
        // A long explanation reads better in two lines than across the whole screen.
        .frame(maxWidth: 1100)
        .frame(maxWidth: .infinity, minHeight: 420)
    }
}

/// Error text with the code, for the failed states.
func liveErrorText(_ error: Error) -> String {
    if let live = error as? LiveError { return live.localizedDescription }
    if let url = error as? URLError { return "网络连接失败（\(url.code.rawValue)）" }
    if error is DecodingError { return "返回的数据无法识别" }
    return actionErrorText(error)
}

// MARK: - Paging

/// A paged list of live rooms: first load, endless scrolling, and the point where a logged-out
/// viewer needs to sign in to see more.
@MainActor @Observable
final class LiveRoomFeed {
    typealias Loader = @Sendable (Int) async throws -> LiveRoomPage

    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
        /// The very first page was refused; the code tells why.
        case refused(code: Int)
    }

    private(set) var rooms: [LiveRoomCard] = []
    private(set) var phase: Phase = .idle
    private(set) var isLoadingMore = false
    /// A later page needs login: the list ends with an invitation to sign in.
    private(set) var needsLoginForMore = false
    private var next: Int?
    private let loader: Loader

    init(loader: @escaping Loader) { self.loader = loader }

    func loadIfNeeded() async {
        if phase == .idle { await reload() }
    }

    /// Loads the first page again. The rooms on screen stay until the new ones arrive; when a refresh
    /// fails they stay too, and a toast says why.
    func reload() async {
        let hadRooms = !rooms.isEmpty
        phase = .loading
        needsLoginForMore = false
        do {
            let page = try await loader(1)
            rooms = Self.unique(page.rooms, after: [])
            next = page.nextPage
            phase = .loaded
            LiveDirectory.remember(rooms)
        } catch is CancellationError {
            if phase == .loading { phase = hadRooms ? .loaded : .idle }
        } catch {
            if hadRooms {
                phase = .loaded
                ToastCenter.shared.show("刷新失败：\(liveErrorText(error))", systemImage: "exclamationmark.triangle")
            } else if case let BiliError.api(code, _) = error, code == -352 || code == -412 {
                phase = .refused(code: code)
            } else {
                phase = .failed(liveErrorText(error))
            }
        }
    }

    /// Loads the next page; call it when the end of the grid comes into view.
    func loadMore() async {
        guard let page = next, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let result = try await loader(page)
            let fresh = Self.unique(result.rooms, after: rooms)
            rooms += fresh
            next = result.nextPage
            LiveDirectory.remember(fresh)
        } catch LiveError.loginRequired {
            next = nil
            needsLoginForMore = true
        } catch {
            // Keep what is there; the next scroll tries again.
        }
    }

    private static func unique(_ new: [LiveRoomCard], after existing: [LiveRoomCard]) -> [LiveRoomCard] {
        var seen = Set(existing.map(\.roomID))
        return new.filter { seen.insert($0.roomID).inserted }
    }
}
