import SwiftUI

// The pieces every settings page is built from, so that all of them look and behave the same: a
// pushed page's name where the control bar is, then what the page is for on the left (in words big
// enough for the sofa) and its list on the right in quiet panels, values on the right of each row,
// and a short footer under a panel where a row needs explaining. Focus is a white platter under the
// row, as in the system's own lists.

/// The geometry of a settings page, on the five-column grid (SPEC 3.3): the intro takes two
/// columns, the list three.
enum SettingsMetrics {
    static let paneWidth = Theme.Metrics.columnWidth(5) * 2 + Theme.Metrics.gutter
    static let listWidth = Theme.Metrics.columnWidth(5) * 3 + Theme.Metrics.gutter * 2
    static let rowHeight: CGFloat = 80
    /// Text inside a row, and headers and footers, start this far in from the panel's edge.
    static let rowInset: CGFloat = 32
    static let rowRadius: CGFloat = 20
    /// SPEC 3.3: panels 28 pt.
    static let panelRadius: CGFloat = 28
    static let sectionSpacing: CGFloat = 48
    /// Between a pushed page's title and the page.
    static let titleSpacing: CGFloat = 40
    /// Text on the white focus platter.
    static let ink = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)
}

/// A settings page: the intro on the left, the sections on the right. A pushed page has no sidebar
/// pill to name it, so its title stands where the control bar is, at the top left (SPEC 3.6); 设置
/// itself is named by the pill. The root and every pushed page share this, so all have one shape.
struct SettingsPageLayout<Intro: View, Sections: View>: View {
    /// `screen.<name>`.
    let name: String
    /// The pushed page's name; nil on 设置 itself.
    let title: String?
    let intro: Intro
    let sections: Sections

    init(name: String, title: String? = nil, @ViewBuilder intro: () -> Intro, @ViewBuilder sections: () -> Sections) {
        self.name = name
        self.title = title
        self.intro = intro()
        self.sections = sections()
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: SettingsMetrics.titleSpacing) {
                if let title {
                    Text(title)
                        .font(Theme.Typography.pageTitle)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                    intro
                        .frame(width: SettingsMetrics.paneWidth, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) { sections }
                        .frame(width: SettingsMetrics.listWidth, alignment: .leading)
                        .focusSection()
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .background { SettingsDarkField() }
        .screenID(name)
    }
}

extension SettingsPageLayout where Intro == SettingsSummary {
    /// A pushed page: its title at the top, what it is for on the left, its sections on the right.
    init(name: String, title: String, summary: String, @ViewBuilder sections: () -> Sections) {
        self.init(name: name, title: title, intro: { SettingsSummary(text: summary) }, sections: sections)
    }
}

/// SPEC 3.4: a page without artwork keeps the dark field and does not follow focus. The app's own
/// backdrop, lit by a light nobody reports to: black, with its grain.
struct SettingsDarkField: View {
    @MainActor private static let unlit = AmbientLight()

    var body: some View {
        AmbientBackdrop().environment(Self.unlit)
    }
}

/// What a pushed page is for, in body text beside its list. Line breaks are placed by hand at the
/// clause, so nothing wraps a lone character onto a line of its own.
struct SettingsSummary: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Theme.Palette.secondaryText)
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, Theme.Metrics.gutter)
    }
}

/// A group of rows on one panel, with an optional header above it and a footer under it.
struct SettingsSection<Rows: View>: View {
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let header {
                Text(header)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .padding(.horizontal, SettingsMetrics.rowInset)
            }
            VStack(spacing: 0) { rows() }
                .background(Theme.Palette.surface, in: .rect(cornerRadius: SettingsMetrics.panelRadius, style: .continuous))
            if let footer {
                SettingsFooter(text: footer)
            }
        }
    }
}

/// The explanation under a panel: one or two short sentences, in the information-line style.
struct SettingsFooter: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.meta)
            .foregroundStyle(Theme.Palette.secondaryText)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsMetrics.rowInset)
    }
}

// MARK: - Rows

/// A row of a settings panel. At rest it is text on the panel; focused, it lifts onto a white
/// platter with dark text, the look of the system's lists and sidebar.
struct SettingsRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration

        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, minHeight: SettingsMetrics.rowHeight, alignment: .leading)
                .background {
                    // Only the focused row has a platter: a page of rows does not keep a shadow
                    // behind each one.
                    if isFocused {
                        RoundedRectangle(cornerRadius: SettingsMetrics.rowRadius, style: .continuous)
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                            .transition(.opacity)
                    }
                }
                .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.99 : isFocused ? 1.02 : 1)
                .animation(Theme.Motion.snap, value: isFocused)
                .animation(Theme.Motion.snap, value: configuration.isPressed)
        }
    }
}

extension View {
    /// Styles a button or navigation link as a settings row.
    func settingsRow() -> some View {
        buttonStyle(SettingsRowStyle())
    }
}

/// What a row shows: its title, its value on the right, and a chevron when it opens a page or a
/// checkmark when it is the chosen one.
struct SettingsRowLabel: View {
    enum Accessory { case none, chevron, checkmark }

    let title: String
    var value: String? = nil
    var accessory: Accessory = .none

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(spacing: 20) {
            Text(title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(isFocused ? SettingsMetrics.ink : Theme.Palette.primaryText)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 24)
            if let value {
                Text(value)
                    .font(.body)
                    .monospacedDigit()
                    .foregroundStyle(isFocused ? SettingsMetrics.ink.opacity(0.62) : Theme.Palette.secondaryText)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            switch accessory {
            case .none:
                EmptyView()
            case .chevron:
                Image(systemName: "chevron.forward")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isFocused ? SettingsMetrics.ink.opacity(0.4) : Theme.Palette.tertiaryText)
                    .accessibilityHidden(true)
            case .checkmark:
                Image(systemName: "checkmark")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(isFocused ? SettingsMetrics.ink : Theme.Palette.primaryText)
                    .accessibilityLabel("已选")
            }
        }
        // A page that tracks a row (`.tracksFocus`) learns when focus lands on it from here.
        .reportsFocus()
    }
}

/// A row that opens one of the settings pages, showing where that page stands now.
struct SettingsLinkRow: View {
    let title: String
    var value: String? = nil
    let page: SettingsPage

    var body: some View {
        NavigationLink(value: page) {
            SettingsRowLabel(title: title, value: value, accessory: .chevron)
        }
        .settingsRow()
    }
}

/// A row that does something at once: 退出登录, 扫码登录.
struct SettingsActionRow: View {
    let title: String
    var value: String? = nil
    var accessory: SettingsRowLabel.Accessory = .none
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLabel(title: title, value: value, accessory: accessory)
        }
        .settingsRow()
    }
}

/// On/off row showing 开 / 关 (the system Toggle says "On/Off" in the device language). Select
/// switches it.
struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(Theme.Motion.snap) { isOn.toggle() }
        } label: {
            SettingsRowLabel(title: title, value: isOn ? "开" : "关")
        }
        .settingsRow()
    }
}

/// A field on a panel, typed with the system keyboard: a node's host name, a BV id. Codes and
/// names, so nothing is capitalised or corrected.
struct SettingsTextField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }
}

/// A row that only reads out a value. It still takes focus, so the list can be scrolled to it.
struct SettingsInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        Button {} label: { SettingsRowLabel(title: title, value: value) }
            .settingsRow()
    }
}

/// A row with its title and current value that opens the list of choices, as the system Settings
/// app does. (The menu-style `Picker` shows only the value on tvOS 26, and the navigation-link
/// `Picker` pushes a list that renders blank inside this TabView and NavigationStack.)
struct SettingsChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]
    /// What the setting does, on the page of choices.
    var summary: String

    var body: some View {
        NavigationLink {
            SettingsChoicePage(title: title, summary: summary, selection: $selection, choices: choices)
        } label: {
            SettingsRowLabel(title: title, value: choices.first { $0.0 == selection }?.1 ?? "", accessory: .chevron)
        }
        .settingsRow()
    }
}

/// The choices of a `SettingsChoiceRow`, the chosen one ticked and focused first. Select takes one
/// and goes back to the row, which shows it.
private struct SettingsChoicePage<Value: Hashable>: View {
    let title: String
    let summary: String
    @Binding var selection: Value
    let choices: [(Value, String)]

    @Environment(\.dismiss) private var dismiss
    /// Puts focus on the chosen value; never read (see `FocusTracker`).
    @FocusState private var focused: Int?

    var body: some View {
        SettingsPageLayout(name: "settingsChoices", title: title, summary: summary) {
            SettingsSection {
                ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                    Button {
                        selection = choice.0
                        dismiss()
                    } label: {
                        SettingsRowLabel(title: choice.1, accessory: choice.0 == selection ? .checkmark : .none)
                    }
                    .settingsRow()
                    .focused($focused, equals: index)
                }
            }
        }
        .defaultFocus($focused, choices.firstIndex { $0.0 == selection } ?? 0)
    }
}
