import SwiftUI

// Glass belongs to the layer that floats above content: navigation, pickers, buttons over artwork,
// menus, toasts. Never put glass on content (lockups, comment rows, description text).

/// One choice of a ``GlassSegmented`` or a ``FilterMenuButton``.
struct Choice<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var id: Value { value }

    init(_ value: Value, _ title: String) {
        self.value = value
        self.title = title
    }
}

/// The segmented picker at the top of a screen (综合热门 · 每周必看 · …). Moving focus selects.
///
///     GlassSegmented(selection: $section, choices: [Choice(.hot, "综合热门"), Choice(.weekly, "每周必看")])
struct GlassSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let choices: [Choice<Value>]

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(choices) { Text($0.title).tag($0.value) }
        }
        .pickerStyle(.segmented)
    }
}

/// A button that opens a menu to pick one value: sort order, duration, zone.
///
///     FilterMenuButton(title: "排序", selection: $order, choices: orders)
struct FilterMenuButton<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [Choice<Value>]
    var systemImage = "line.3.horizontal.decrease"

    private var current: String { choices.first { $0.value == selection }?.title ?? "" }

    var body: some View {
        Menu {
            ForEach(choices) { choice in
                Button { selection = choice.value } label: {
                    if choice.value == selection { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                }
            }
        } label: {
            // Its focus reaches `.tracksFocus` on the button, like the lockups'.
            Label("\(title)：\(current)", systemImage: systemImage).reportsFocus()
        }
    }
}

extension View {
    /// Marks a button as the one primary action on screen ("播放", "扫码登录"): prominent glass in the
    /// accent colour. Every other button keeps the system look; there is no app-wide tint.
    ///
    ///     Button("扫码登录") { account.requireLogin() }.primaryAction()
    ///
    /// The label is dark in both states. Left to the system, a focused prominent button draws its
    /// label in the tint on a near-white platter, and pink on white cannot be read from the sofa.
    func primaryAction() -> some View {
        buttonStyle(.glassProminent).tint(Theme.Palette.accent).foregroundStyle(Theme.Palette.onAccent)
    }
}
