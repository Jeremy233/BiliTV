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
        if let bili = error as? BiliError, bili.isNotLoggedIn { self = .needsLogin } else { self = .failed(loadErrorText(error)) }
    }
}

/// Why a load failed, with the error code when Bilibili sent one (SPEC 5.3).
func loadErrorText(_ error: Error) -> String {
    switch error as? BiliError {
    case let .api(code, message)?: message.isEmpty ? "服务返回错误（\(code)）" : "\(message)（\(code)）"
    case let .http(status)?: "网络错误（HTTP \(status)）"
    case let bili?: bili.description
    case nil: error.localizedDescription
    }
}

/// Removing an item from a grid: the item shrinks away while the items after it slide back one
/// place, and focus lands on the one that moved into the gap (SPEC 5.2, prototype `.card.gone`).
enum LibraryMotion {
    /// The slide of the items that fill the gap: the prototype's `--ease`, 0.5 s.
    static let fill = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.5)
    /// How the removed lockup leaves.
    static let removal = AnyTransition.asymmetric(
        insertion: .opacity.animation(Theme.Motion.quick),
        removal: .scale(scale: 0.82).combined(with: .opacity).animation(.easeOut(duration: 0.3)))
    /// The long-press menu closes before the item collapses, as in the prototype.
    static let menuDismissal: Duration = .milliseconds(380)

    /// The long-press menu hands focus back to the card it opened on as it finishes closing. Waits
    /// for that (a second at most) and for `menuDismissal` since `start`, so the card collapses only
    /// once the menu is gone and moving focus off it cannot be undone by the menu. True when the card
    /// has focus; false when the user has moved on, and focus should be left alone.
    @MainActor static func menuHasClosed(since start: ContinuousClock.Instant, cardHasFocus: () -> Bool) async -> Bool {
        try? await Task.sleep(until: start + menuDismissal)
        for _ in 0..<15 where !cardHasFocus() { try? await Task.sleep(for: .milliseconds(40)) }
        guard cardHasFocus() else { return false }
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
    }
}

extension View {
    /// Centres a state view (loading failed, empty, needs login) in the visible screen.
    func centeredOnScreen() -> some View {
        frame(maxWidth: .infinity).containerRelativeFrame(.vertical)
    }

    /// `<identifier>` on a container, for the end-to-end tests.
    func testID(_ identifier: String) -> some View {
        accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
    }
}

extension VideoCard {
    /// Watched to the end, or close enough that playing would start over (the player resumes below 95 %).
    var isWatched: Bool {
        guard let progress else { return false }
        if progress < 0 { return true }
        guard let duration = durationSeconds, duration > 0 else { return false }
        return Double(progress) >= Double(duration) * 0.95
    }
}

/// "1 小时 12 分", "8 分钟": the length of a list of videos.
func totalDurationText(_ seconds: Int) -> String? {
    guard seconds >= 60 else { return nil }
    let hours = seconds / 3600, minutes = seconds % 3600 / 60
    if hours == 0 { return "\(minutes) 分钟" }
    return minutes == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes) 分"
}
