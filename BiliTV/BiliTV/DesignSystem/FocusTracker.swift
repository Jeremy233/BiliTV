import SwiftUI

/// Where focus is on a page, for code that reacts to it, without the page reading its `@FocusState`.
///
/// Reading a `@FocusState`, or its binding, anywhere (in the page's body, in a modifier, in a view of
/// its own) makes the view that declares it run its body again on every move of focus, and with it
/// every lockup and menu on the page. On the Apple TV that cost the home screen about 11 ms of every
/// move: a frame lost each time. So a page keeps its `@FocusState` only to move focus (with
/// `.focused(_:equals:)`, and by setting it) and never reads it. Each item the page cares about
/// reports focus landing on it (`.tracksFocus(_:in:)`), and the page reacts in `onMove`, in plain
/// code.
///
///     @State private var tracker = FocusTracker<HomeFocus>()
///     …
///     VideoLockup(model: …) { … }
///         .focused($focus, equals: .grid(card.bvid))
///         .tracksFocus(.grid(card.bvid), in: tracker)
///     …
///     .onFocusMove(in: tracker) { old, new in … }
///
/// The report comes from inside the item, where focus is known without a focus state of its own: the
/// lockups report by themselves; a button of a page's own reports with `.reportsFocus()` on its label.
/// Two kinds of item cannot report from inside: a system control whose content is not ours (the
/// segmented picker) and an invisible `.focusable()` stop, which stayed silent in testing. Follow those
/// with a focused value and a small observer view instead (`.focusedValue`, as the PGC pages do).
/// Views that must change with focus (a light that is brighter while focus is in the first row) read
/// an `@Observable` property the page sets in `onMove`, and only when it changes.
@MainActor
final class FocusTracker<Value: Hashable> {
    /// The tracked item focus is on; nil while focus is anywhere else (the sidebar, a control that is
    /// not tracked).
    private(set) var current: Value?
    /// Called when focus lands on a tracked item, and when it leaves the tracked items (`new` is nil).
    var onMove: ((_ old: Value?, _ new: Value?) -> Void)?
    /// How many views report `current` as focused. Usually one; two while a long-press menu shows its
    /// copy of the card, which reports the same value, and whose report can come after the card's.
    private var holders = 0

    fileprivate func gained(_ value: Value) {
        if value == current {
            holders += 1
            return
        }
        let old = current
        current = value
        // Only one item has focus: counts for any other value are stale.
        holders = 1
        onMove?(old, value)
    }

    fileprivate func lost(_ value: Value) {
        guard current == value else { return }
        holders -= 1
        guard holders <= 0 else { return }
        // Moving between two tracked items, the one focus lands on may report after this one, and a
        // menu's copy of a card may hand back to the card: only once this update is over is it clear
        // that focus left the tracked items.
        Task { @MainActor [weak self] in
            guard let self, self.current == value, self.holders <= 0 else { return }
            self.current = nil
            self.holders = 0
            self.onMove?(value, nil)
        }
    }
}

/// What a focusable view calls when focus lands on it (`true`) or leaves it (`false`).
struct FocusReport {
    let changed: (Bool) -> Void
}

extension EnvironmentValues {
    /// Set by `.onFocusReport(_:)` and `.tracksFocus(_:in:)` on an item, called from inside it (the
    /// lockups, `.reportsFocus()`).
    @Entry var focusReport: FocusReport? = nil
}

extension View {
    /// Tells `tracker` when focus lands on this item and when it leaves, as `value`. Put it on each
    /// focusable item whose focus the page reacts to, beside its `.focused(_:equals:)`. The lockups
    /// report by themselves; a button of the page's own needs `.reportsFocus()` on its label.
    func tracksFocus<Value: Hashable>(_ value: Value, in tracker: FocusTracker<Value>) -> some View {
        onFocusReport { focused in
            if focused { tracker.gained(value) } else { tracker.lost(value) }
        }
    }

    /// Calls `perform` as focus moves among the items of `tracker`, while this view is on screen. The
    /// page's reaction captures the page, whose state holds the tracker: set for good, the two held
    /// each other, and every pushed page stayed in memory after it was popped (a video's detail page
    /// with its video lists, found with `leaks` in the simulator, 2026-12-07). Set on appearing,
    /// taken away on disappearing.
    func onFocusMove<Value: Hashable>(in tracker: FocusTracker<Value>,
                                      perform: @escaping (_ old: Value?, _ new: Value?) -> Void) -> some View {
        onAppear { tracker.onMove = perform }
            .onDisappear { tracker.onMove = nil }
    }

    /// Calls `changed` when focus lands on this item (`true`) and leaves it (`false`), for something
    /// beside the item that moves with it, such as a line under an avatar that steps down while the
    /// avatar is lifted: keep the flag in the view that draws both. Reports add up: an item can carry
    /// this, `.tracksFocus(_:in:)` and a menu's at once.
    func onFocusReport(_ changed: @escaping (Bool) -> Void) -> some View {
        transformEnvironment(\.focusReport) { report in
            let outer = report
            report = FocusReport { focused in
                changed(focused)
                outer?.changed(focused)
            }
        }
    }

    /// Reports the focus of the button this label is in to `.tracksFocus(_:in:)` and the video menu.
    /// Inside a button, where its focus is known: `Button { … } label: { Label(…).reportsFocus() }`.
    func reportsFocus() -> some View {
        modifier(ReportsFocus())
    }
}

/// Reads the focus of the button it is in through the environment, which costs nothing more: a move
/// of focus already redraws the label of the button it leaves and of the one it lands on.
private struct ReportsFocus: ViewModifier {
    @Environment(\.isFocused) private var isFocused
    @Environment(\.focusReport) private var report

    func body(content: Content) -> some View {
        content.onChange(of: isFocused) { _, focused in report?.changed(focused) }
    }
}
