import SwiftUI
import BiliKit

// Pieces shared by 历史记录, 稍后再看 and 收藏夹.

/// Where a library list stands.
enum LibraryPhase: Equatable {
    case loading
    case loaded
    case needsLogin
    case failed(String)

    init(_ error: Error) {
        if let bili = error as? BiliError, bili.isNotLoggedIn { self = .needsLogin } else { self = .failed(libraryLoadErrorText(error)) }
    }
}

/// Why a load failed, with the error code when Bilibili sent one (SPEC 5.3).
func libraryLoadErrorText(_ error: Error) -> String {
    switch error as? BiliError {
    case let .api(code, message)?: message.isEmpty ? "服务返回错误（\(code)）" : "\(message)（\(code)）"
    case let .http(status)?: "网络错误（HTTP \(status)）"
    case let bili?: bili.description
    case nil: error.localizedDescription
    }
}

/// Removing a card (SPEC 3.5, 5.2): it fades out where it is, the cards after it glide back one
/// place, and focus lands on the one that moved into the gap.
enum LibraryMotion {
    /// The cards after a removed one closing the gap.
    static let fill = Theme.Motion.glide
    /// A card arriving fades in; a card leaving fades out in place, quicker than the others move in.
    static let card = AnyTransition.asymmetric(insertion: .opacity.animation(Theme.Motion.fade),
                                               removal: .opacity.animation(.easeOut(duration: 0.2)))
    /// The long-press menu closes before the card leaves.
    static let menuDismissal: Duration = .milliseconds(380)

    /// The long-press menu hands focus back to the card it opened on after the chosen item has run,
    /// about 0.9 s later in the simulator. Waits for focus to land on the card again (`menuDismissal`
    /// at least; 1.2 s at most, as the video menu waits before a push), so the card leaves only once
    /// the menu is gone and moving focus off it cannot be undone by the menu. True when focus came
    /// back to the card; false when it did not, or went to another card, and focus should be left alone.
    @MainActor static func menuHasClosed(on card: String, since start: ContinuousClock.Instant, landings: LibraryLandings) async -> Bool {
        try? await Task.sleep(until: start + menuDismissal)
        while landings.card(since: start) == nil, ContinuousClock.now < start + .milliseconds(1200) {
            try? await Task.sleep(for: .milliseconds(40))
        }
        guard landings.card(since: start) == card else { return false }
        // Let the card settle back from the menu before it leaves.
        try? await Task.sleep(for: .milliseconds(120))
        return true
    }

    /// What gets focus after removing `removed` from `ids`: the item that moves into its place, or
    /// the one before it when it was the last.
    static func successor<ID: Equatable>(of removed: ID, in ids: [ID]) -> ID? {
        guard let index = ids.firstIndex(of: removed) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }
}

/// When focus last landed on a card, from the cards' own reports: `.onFocusReport` on each card,
/// beside its `.tracksFocus`. A removal waits for focus to land back on its card once the long-press
/// menu has closed (`LibraryMotion.menuHasClosed`), as the shared video menu waits before a push. The
/// page's `FocusTracker` can't say so: the card reports twice around the menu (itself, and the copy
/// the menu shows), and the tracker can end up saying focus is nowhere while it is on the card.
@MainActor final class LibraryLandings {
    private var last: (card: String, at: ContinuousClock.Instant)?

    func record(_ card: String) { last = (card, .now) }

    /// The card focus has landed on since `start`, if any.
    func card(since start: ContinuousClock.Instant) -> String? {
        guard let last, last.at > start else { return nil }
        return last.card
    }
}

/// The identities of the cards of a grid that cards leave (SPEC 3.5: opacity before geometry). When
/// cards go, the ones after them move back; a card that changes rows on the way gets a new identity,
/// so it fades out where it was and in where it goes instead of flying diagonally over the cards
/// around it. Cards that stay in their row glide, and so does the card that takes focus: it keeps its
/// identity, as focus cannot land on a card that is only arriving.
struct LibraryGridKeys {
    private var generations: [String: Int] = [:]

    /// The cell of `item` in a grid keyed by this.
    func cell<Item: Identifiable>(_ item: Item) -> LibraryGridCell<Item> where Item.ID == String {
        LibraryGridCell(item: item, id: generations[item.id].map { "\(item.id)#\($0)" } ?? item.id)
    }

    /// Call as the grid's cards go from `old` to `new` (ids in grid order, `columns` to a row).
    mutating func reflow(from old: [String], to new: [String], columns: Int, keeping kept: String? = nil) {
        let oldRows = Dictionary(old.enumerated().map { ($1, $0 / columns) }, uniquingKeysWith: { first, _ in first })
        for (position, id) in new.enumerated() where id != kept {
            if let row = oldRows[id], row != position / columns { generations[id, default: 0] += 1 }
        }
    }
}

/// A card of a grid keyed by ``LibraryGridKeys``.
struct LibraryGridCell<Item>: Identifiable {
    let item: Item
    let id: String
}

/// Nothing here yet, with the one thing the user can do about it (SPEC 5.3: a sentence and a button).
/// `EmptyStateView` has no button, so this composes `ContentUnavailableView` itself.
struct LibraryEmptyState: View {
    let title: String
    let message: String
    let systemImage: String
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
        .frame(maxWidth: .infinity, minHeight: 420)
        // The button sits in the middle of the screen, not straight below the ControlBar's controls:
        // a move from them in any direction toward it lands on it.
        .focusSection()
    }
}

/// The text of 播放全部. While it has focus the room takes the light of the video it starts with, as
/// a lockup's would; it reports its focus to the page's `FocusTracker` (`.tracksFocus(_:in:)`).
struct LibraryPlayAllLabel: View {
    /// The first video's cover, at the size its lockup shows it (so its colour is in memory already).
    let cover: URL?

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?

    var body: some View {
        Label("播放全部", systemImage: "play.fill")
            .onChange(of: isFocused) { _, focused in
                guard focused, let cover else { return }
                Task {
                    let tint = await ImagePipeline.shared.image(for: cover, maxPixel: 840)?.tint
                    ambient?.focus(imageURL: cover, tint: tint)
                }
            }
            .reportsFocus()
    }
}

/// The title of a pushed page, on the leading side of its ControlBar (SPEC 3.6): a pushed page has no
/// sidebar pill to name it. A quiet note may follow, as it does a section title.
struct LibraryPageTitle: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(title).font(.system(.title3, weight: .bold)).lineLimit(1)
            if let note {
                Text(note).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.tertiaryText).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A static bar in the place of a title that is still loading: 56 pt tall for a page title, 44 for a
/// section title, 30 for an information line.
struct LibraryTitleSkeleton: View {
    var width: CGFloat = 150
    var height: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.Palette.placeholder)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The page's primary button (`primaryAction()`), off while there is nothing to play. The
    /// accent style keeps its full colour when disabled, so it is dimmed here the way the system
    /// dims its other buttons; it stays in its place, and nothing beside it moves when it turns on.
    func libraryPrimaryAction(isEnabled: Bool) -> some View {
        primaryAction()
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Theme.Motion.fade, value: isEnabled)
    }

    /// Centres a state view (loading failed, empty, needs login) in the visible screen.
    func libraryCenteredOnScreen() -> some View {
        frame(maxWidth: .infinity).containerRelativeFrame(.vertical)
    }

    /// `<identifier>` on a container, for the end-to-end tests.
    func libraryTestID(_ identifier: String) -> some View {
        accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
    }
}
