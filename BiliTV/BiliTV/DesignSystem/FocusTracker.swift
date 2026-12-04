import SwiftUI

/// Where focus is on a page, for code that reacts to it, without the page reading its `@FocusState`.
///
/// Reading a `@FocusState`, or its binding, anywhere (in the page's body, in a modifier, in a view of
/// its own) makes the view that declares it run its body again on every move of focus, and with it
/// every lockup and menu on the page. On the Apple TV that cost the home screen about 11 ms of every
/// move: a frame lost each time. So a page keeps its `@FocusState` only to move focus (with
/// `.focused(_:equals:)`, and by setting it) and never reads it. Each item the page cares about
/// reports focus landing on it through a focus state of its own (`.tracksFocus(_:in:)`), which runs
/// nothing but that item's modifier, and the page reacts in `onMove`, in plain code.
///
///     @State private var tracker = FocusTracker<HomeFocus>()
///     …
///     VideoLockup(model: …) { … }
///         .focused($focus, equals: .grid(card.bvid))
///         .tracksFocus(.grid(card.bvid), in: tracker)
///     …
///     .onAppear { tracker.onMove = { old, new in … } }
///
/// Views that must change with focus (a light that is brighter while focus is in the first row) read
/// an `@Observable` property the page sets in `onMove`, and only when it changes.
@MainActor
final class FocusTracker<Value: Hashable> {
    /// The tracked item focus is on; nil while focus is anywhere else (the sidebar, a control that is
    /// not tracked).
    private(set) var current: Value?
    /// Called when focus lands on a tracked item, and when it leaves the tracked items (`new` is nil).
    var onMove: ((_ old: Value?, _ new: Value?) -> Void)?

    fileprivate func gained(_ value: Value) {
        let old = current
        current = value
        if old != value { onMove?(old, value) }
    }

    fileprivate func lost(_ value: Value) {
        guard current == value else { return }
        // Moving between two tracked items, the one focus lands on may report after this one: only
        // once this update is over is it clear that focus left the tracked items.
        Task { @MainActor [weak self] in
            guard let self, self.current == value else { return }
            self.current = nil
            self.onMove?(value, nil)
        }
    }
}

extension View {
    /// Tells `tracker` when focus lands on this view and when it leaves, as `value`. Put it on each
    /// focusable item whose focus the page reacts to, beside its `.focused(_:equals:)`.
    func tracksFocus<Value: Hashable>(_ value: Value, in tracker: FocusTracker<Value>) -> some View {
        modifier(TracksFocus(value: value, tracker: tracker))
    }
}

/// The item's own focus state: a move of focus runs this modifier for the two items involved, and
/// nothing else on the page.
private struct TracksFocus<Value: Hashable>: ViewModifier {
    let value: Value
    let tracker: FocusTracker<Value>
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if focused { tracker.gained(value) } else { tracker.lost(value) }
            }
    }
}
