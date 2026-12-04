import SwiftUI
import Observation
import BiliKit

// MARK: - Rooms the lists have shown

/// Every room a live list has shown, by room id. A room opened from a list finds its neighbours'
/// streamers here, so the channel-surfing banner can name them before their rooms load.
@MainActor
enum LiveDirectory {
    private static var cards: [Int: LiveRoomCard] = [:]

    static func remember(_ list: some Sequence<LiveRoomCard>) {
        for card in list { cards[card.roomID] = card }
    }

    static func card(_ roomID: Int) -> LiveRoomCard? { cards[roomID] }

    /// A room opened from a list. The list goes along as the channels Up and Down surf through.
    static func playRequest(for card: LiveRoomCard, in list: [LiveRoomCard], sourceID: String) -> PlayRequest {
        remember(list)
        return PlayRequest(kind: .live(roomID: card.roomID), title: card.title, cover: card.cover,
                           queue: list.map { .live(roomID: $0.roomID, title: $0.title, cover: $0.cover) },
                           sourceID: sourceID)
    }
}

/// What is known about a room before its detail loads: enough for the banner and the first picture.
struct LiveEntry: Hashable, Identifiable {
    var id: Int { roomID }
    let roomID: Int
    var title: String
    var cover: URL?
    var streamerUID = 0
    var streamerName: String?
    var streamerFace: URL?
    var area: String?
    var viewersText: String?

    init(_ card: LiveRoomCard) {
        roomID = card.roomID
        title = card.title
        cover = card.cover
        streamerUID = card.streamerUID
        streamerName = card.streamerName.isEmpty ? nil : card.streamerName
        streamerFace = card.streamerFace
        area = card.areaName
        viewersText = card.viewersText
    }

    init(roomID: Int, title: String, cover: URL?) {
        self.roomID = roomID
        self.title = title
        self.cover = cover
    }

    /// The room a play request opens, completed from the directory when a list showed it.
    @MainActor init?(_ request: PlayRequest) {
        guard case let .live(roomID) = request.kind else { return nil }
        if let card = LiveDirectory.card(roomID) {
            self.init(card)
        } else {
            self.init(roomID: roomID, title: request.title, cover: request.cover)
        }
    }
}

// MARK: - The live card

fileprivate extension LockupModel {
    /// A live room as a video lockup: "直播中" top left, viewers bottom right, the streamer and the
    /// area under the title. `section` keeps the zoom source unique when a room shows twice on a screen.
    init(live card: LiveRoomCard, section: String, isFollowed: Bool = false) {
        self.init(id: "\(section).\(card.roomID)", title: card.title, coverURL: card.coverURL(width: 672, height: 378),
                  durationText: card.viewersText, ownerName: card.streamerName.isEmpty ? nil : card.streamerName,
                  ownerFace: card.streamerFace.flatMap { URL(string: "\($0.absoluteString)@96w_96h_1c.webp") },
                  meta: card.areaName, badge: card.isLive ? "直播中" : nil, badgeIsLive: card.isLive,
                  isFollowed: isFollowed, identifier: "live.\(card.roomID)")
    }
}

/// The live card of SPEC 6.13: 16:9 cover with "直播中", title, streamer avatar and name, area and
/// viewer count. Holding Select offers the streamer's page and the room's area.
struct LiveRoomLockup: View {
    let card: LiveRoomCard
    let section: String
    var width: CGFloat = Theme.Metrics.columnWidth(4)
    let action: () -> Void

    @Environment(FollowStore.self) private var follows

    var body: some View {
        VideoLockup(model: LockupModel(live: card, section: section, isFollowed: follows.isFollowed(card.streamerUID)),
                    width: width, action: action)
            .modifier(LiveContextMenu(card: card))
    }
}

/// The long-press menu of a live card: 主播主页 and the room's area. Not offered inside the player,
/// where there is no navigation stack.
private struct LiveContextMenu: ViewModifier {
    let card: LiveRoomCard

    @Environment(Navigator.self) private var navigator: Navigator?

    func body(content: Content) -> some View {
        if let navigator {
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

// MARK: - Chips and buttons

/// A filter chip on the screen's background: an area, a sub-area. Not glass, since it does not float
/// over a picture. Focus lifts it into the white lens of the prototype; the chosen one carries the
/// accent dot.
struct LiveChipStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View { Chip(configuration: configuration, isSelected: isSelected) }

    private struct Chip: View {
        let configuration: Configuration
        let isSelected: Bool

        @Environment(\.isFocused) private var isFocused

        var body: some View {
            HStack(spacing: 12) {
                if isSelected {
                    Circle().fill(Theme.Palette.accent).frame(width: 10, height: 10)
                        .shadow(color: Theme.Palette.accent.opacity(isFocused ? 0 : 0.9), radius: 7)
                }
                configuration.label
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(isFocused ? LiveInk.lens : (isSelected ? Color.white : Color.white.opacity(0.72)))
            .padding(.horizontal, 30)
            .frame(height: 66)
            .background(Capsule().fill(isFocused ? LiveInk.lensFill : Color.white.opacity(isSelected ? 0.2 : 0.08)))
            .scaleEffect(isFocused ? 1.08 : (configuration.isPressed ? 0.97 : 1))
            .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 17, y: 14)
            .animation(Theme.Motion.spring, value: isFocused)
        }
    }
}

/// A control floating over the live picture: glass at rest, the white lens with dark ink in focus
/// (as the prototype's player buttons). `onGlass` is for a button inside a glass panel, which takes a
/// translucent fill instead, because glass does not go on glass.
struct LiveGlassButtonStyle: ButtonStyle {
    var onGlass = false
    var height: CGFloat = 72
    /// Fill at rest instead of the glass, for the one call to action ("关注").
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        GlassButton(configuration: configuration, onGlass: onGlass, height: height, prominent: prominent)
    }

    private struct GlassButton: View {
        let configuration: Configuration
        let onGlass: Bool
        let height: CGFloat
        let prominent: Bool

        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                // Control labels are short and must never truncate: the quality button was offered
                // less than its label's width in the control row and showed "…".
                .fixedSize()
                .foregroundStyle(isFocused ? LiveInk.lens : (prominent ? Theme.Palette.onAccent : Color.white))
                .padding(.horizontal, height * 0.38)
                .frame(minWidth: height, minHeight: height)
                .background { background }
                .scaleEffect(isFocused ? 1.1 : (configuration.isPressed ? 0.96 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 23, y: 20)
                .animation(Theme.Motion.spring, value: isFocused)
        }

        @ViewBuilder private var background: some View {
            if isFocused {
                Capsule().fill(LiveInk.lensFill)
            } else if prominent {
                Capsule().fill(Theme.Palette.accent)
            } else if onGlass {
                Capsule().fill(Color.white.opacity(0.14))
            } else {
                Capsule().fill(.clear).glassEffect(.regular, in: .capsule)
            }
        }
    }
}

/// An item of a picker panel, which is glass: no fill at rest, the white lens in focus, dimmed when it
/// cannot be picked.
struct LiveChoiceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Item(configuration: configuration) }

    private struct Item: View {
        let configuration: Configuration

        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.callout.weight(.medium))
                .foregroundStyle(isFocused ? LiveInk.lens : Color.white)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(isFocused ? LiveInk.lensFill : .clear))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Theme.Motion.spring, value: isFocused)
        }
    }
}

/// The prototype's focus lens: white at 93 % with near-black ink (SPEC 3.1).
enum LiveInk {
    static let lensFill = Color.white.opacity(0.93)
    static let lens = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)
}

/// The icon of a parent area. The API has none for parent areas, so they are matched by name.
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

/// A state with one sentence and one thing to do (SPEC 5.3), for the cases the shared state views do
/// not word: nothing live right now, an area list the service refused.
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

    func reload() async {
        phase = .loading
        needsLoginForMore = false
        do {
            let page = try await loader(1)
            rooms = Self.unique(page.rooms, after: [])
            next = page.nextPage
            phase = .loaded
            LiveDirectory.remember(rooms)
        } catch is CancellationError {
            if phase == .loading { phase = .idle }
        } catch let BiliError.api(code, _) where code == -352 || code == -412 {
            phase = .refused(code: code)
        } catch {
            phase = .failed(liveErrorText(error))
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
