import SwiftUI
import BiliKit

// Pieces shared by the PGC screens. Everything else comes from the design system.

// MARK: - Buttons

/// The one primary action of a season. It plays, or, when the service will not play it here, it
/// is a button that cannot be pressed and says exactly why (region, 大会员, purchase, DRM, not out yet).
struct PGCPlayButton: View {
    let title: String
    let refusal: PGCPlaybackError?
    let identifier: String
    let action: () -> Void

    var body: some View {
        if let refusal {
            Button {} label: { Label(refusal.pgcButtonTitle, systemImage: refusal.pgcSymbol) }
                .buttonStyle(PGCUnavailableButtonStyle())
                .disabled(true)
                .accessibilityIdentifier(identifier)
        } else {
            Button(action: action) { Label(title, systemImage: "play.fill").font(Theme.Typography.button) }
                .primaryAction()
                .accessibilityIdentifier(identifier)
        }
    }
}

/// A capsule that reads as a button but cannot take focus: a surface at rest, its label in the
/// secondary text colour, the height of the system buttons beside it.
private struct PGCUnavailableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.button)
            .foregroundStyle(Theme.Palette.secondaryText)
            .padding(.horizontal, 36)
            .frame(height: PGCMetrics.buttonHeight)
            .background(Theme.Palette.surface, in: .capsule)
            .overlay { Capsule().strokeBorder(Theme.Palette.hairline, lineWidth: 1) }
    }
}

enum PGCMetrics {
    /// Height of a system glass button with a `Theme.Typography.button` label.
    static let buttonHeight: CGFloat = 76
    static let posterWidth = Theme.Metrics.columnWidth(6)
    static let posterHeight = (Theme.Metrics.columnWidth(6) * 1.5).rounded()
    /// Height of an empty, failed or signed-out state below a page's control bar: the page then
    /// fits the screen, so it does not scroll when the state's button takes focus.
    static let stateHeight: CGFloat = 600
    /// Height of a segmented control or a menu button in the control bar.
    static let controlHeight: CGFloat = 66
}

// MARK: - Follow

/// Whether the signed-in user follows a season, and in which list.
struct PGCFollowState: Equatable {
    var isFollowing = false
    var status: PGCFollowStatus?

    init(isFollowing: Bool = false, status: PGCFollowStatus? = nil) {
        self.isFollowing = isFollowing
        self.status = status
    }

    init(_ user: PGCUserStatus) {
        self.init(isFollowing: user.isFollowing, status: user.followStatus)
    }
}

/// 追番 / 追剧. Once followed it is a menu: 想看, 在看, 看过, 取消追番. These are write requests;
/// without an account the button asks to sign in first.
struct PGCFollowButton: View {
    let seasonID: Int
    let channel: PGCChannel?
    @Binding var state: PGCFollowState
    let identifier: String
    /// Following swaps the button for a menu (and back): this puts focus on the new control.
    let refocus: () -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    private var word: String { PGCText.follow(channel) }

    var body: some View {
        Group {
            if state.isFollowing {
                Menu {
                    ForEach(PGCFollowStatus.allCases) { status in
                        Button { change(to: status) } label: {
                            if status == state.status { Label(status.title, systemImage: "checkmark") } else { Text(status.title) }
                        }
                        .accessibilityIdentifier("menu.status\(status.rawValue)")
                    }
                    Button("取消\(word)", systemImage: "heart.slash", role: .destructive) { setFollowing(false) }
                        .accessibilityIdentifier("menu.unfollow")
                } label: {
                    Label("已\(word)", systemImage: "checkmark").font(Theme.Typography.button)
                }
            } else {
                Button { setFollowing(true) } label: { Label(word, systemImage: "plus").font(Theme.Typography.button) }
            }
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier(identifier)
    }

    private func setFollowing(_ on: Bool) {
        guard account.isLoggedIn else { return account.requireLogin() }
        Task {
            do {
                try await services.pgc.setFollow(seasonID: seasonID, on)
                state = PGCFollowState(isFollowing: on, status: on ? .wantToWatch : nil)
                ToastCenter.shared.show(on ? "已\(word)" : "已取消\(word)", systemImage: on ? "heart" : "heart.slash")
                try? await Task.sleep(for: .milliseconds(80))
                refocus()
            } catch {
                PGCAction.report(error, account: account)
            }
        }
    }

    private func change(to status: PGCFollowStatus) {
        guard status != state.status else { return }
        Task {
            do {
                try await services.pgc.setFollowStatus(seasonID: seasonID, status)
                state.status = status
                ToastCenter.shared.show("已移到「\(status.title)」")
            } catch {
                PGCAction.report(error, account: account)
            }
        }
    }
}

enum PGCAction {
    /// A failed action: asks to sign in when that is the reason, otherwise says what went wrong.
    @MainActor static func report(_ error: Error, account: AccountStore?) {
        if let bili = error as? BiliError, bili.isNotLoggedIn {
            account?.requireLogin()
        } else {
            ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
        }
    }
}

// MARK: - Posters

extension PosterModel {
    /// A season card as a poster: the score in the corner, the episode state underneath.
    static func pgc(_ card: PGCSeasonCard, subtitle: String? = nil, badge: String? = nil) -> PosterModel {
        PosterModel(id: String(card.seasonID), title: card.title,
                    posterURL: PGCText.image(card.cover, width: 390, height: 585),
                    subtitle: subtitle ?? (card.progressText ?? card.statText).map(PGCText.spaced),
                    badge: badge ?? card.rating.map(PGCText.rating) ?? card.badge?.text)
    }
}

/// A poster in a ranking, with its place as a large numeral beside it. The numeral stands on the
/// row's baseline and the poster overlaps its edge; it is not part of the artwork, so the poster
/// lifts on its own.
struct PGCRankedPosterLockup: View {
    let rank: Int
    let model: PosterModel
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: -22) {
            // Drawn beside the artwork like a chip on it, so it has a fixed size.
            Text(String(rank))
                .font(.system(size: 168, weight: .bold))
                .monospacedDigit()
                .tracking(-6)
                .foregroundStyle(Theme.Palette.tertiaryText)
                .frame(height: PGCMetrics.posterHeight, alignment: .bottom)
                // The digits' baseline on the poster's lower edge.
                .offset(y: 34)
                .accessibilityHidden(true)
            PosterLockup(model: model, action: action)
                .accessibilityLabel("第 \(rank) 名，\(model.title)")
        }
    }
}

/// A followed season in the 追番 grid: how far the user is, how far the season is, and a dot when
/// there are episodes the user has not seen yet. `PosterLockup` has one caption line and nothing
/// that lifts with its artwork, so this is a lockup of its own with the same look and metrics.
struct PGCFollowPosterLockup: View {
    let item: PGCFollowItem
    let action: () -> Void

    var body: some View {
        Button(action: action) { FollowPosterLabel(item: item).reportsFocus() }
            .buttonStyle(.borderless)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Metrics.posterRadius))
            .accessibilityIdentifier("season.\(item.id)")
    }
}

extension PGCFollowItem {
    /// The number of the last watched episode, from "看到第3话".
    var pgcWatchedNumber: Double? { PGCText.firstNumber(watchProgress) }

    /// The number of the newest episode, from "更新至第12话" or "全12话".
    var pgcLatestNumber: Double? { PGCText.firstNumber(card.progressText) }

    /// Watched part of what is out, for the progress line.
    var pgcWatchedFraction: Double? {
        guard let watched = pgcWatchedNumber, let latest = pgcLatestNumber, latest > 0 else { return nil }
        return min(1, watched / latest)
    }

    /// A season still airing that has an episode newer than the one the user last watched.
    var pgcHasNewEpisode: Bool {
        guard card.progressText?.hasPrefix("更新") == true, let watched = pgcWatchedNumber, let latest = pgcLatestNumber else { return false }
        return latest > watched
    }

    var pgcProgressLine: String { watchProgress.map(PGCText.spaced) ?? "尚未观看" }
}

private struct FollowPosterLabel: View {
    let item: PGCFollowItem

    @Environment(\.isFocused) private var isFocused
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    @State private var tint: Color?

    private var url: URL? { PGCText.image(item.card.cover, width: 390, height: 585) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RemoteImage(url: url, maxPixel: 780) { loaded in
                tint = loaded.tint
                if isFocused { ambient?.focus(imageURL: url, tint: loaded.tint) }
            }
            .frame(width: PGCMetrics.posterWidth, height: PGCMetrics.posterHeight)
            .overlay(alignment: .topTrailing) {
                if item.pgcHasNewEpisode {
                    Circle()
                        .fill(Theme.Palette.accent)
                        .frame(width: 18, height: 18)
                        .padding(14)
                        .accessibilityLabel("有新剧集")
                }
            }
            .overlay(alignment: .bottom) { if let fraction = item.pgcWatchedFraction { ProgressLine(value: fraction) } }
            .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            .hoverEffect(.highlight)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.card.title)
                    .font(Theme.Typography.cardTitle)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                Group {
                    Text(item.pgcProgressLine)
                    if let latest = item.card.progressText { Text(PGCText.spaced(latest)) }
                }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.secondaryText)
            }
            .lineLimit(1)
            .padding(.horizontal, 4)
            .offset(y: isFocused ? Theme.Metrics.liftOffset(PGCMetrics.posterHeight) : 0)
            .animation(Theme.Motion.focus, value: isFocused)
        }
        .frame(width: PGCMetrics.posterWidth, alignment: .leading)
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: url, tint: tint) }
        }
    }
}

// MARK: - Page top

/// The top of a pushed list page (时间表, 索引), SPEC 3.6: a pushed page has no sidebar pill to name
/// it, so its title stands on the leading side of the `ControlBar` (`.title3` bold), with a quiet
/// note after it, and its controls stay on the right.
struct PGCPageTop<Controls: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        ControlBar {
            // With five menus on the right the note goes first: "共 930 部" is the least needed.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    titleText
                    if let note {
                        Text(note).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.tertiaryText).monospacedDigit()
                    }
                }
                .fixedSize()
                titleText.fixedSize()
            }
            .lineLimit(1)
        } trailing: {
            controls()
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.system(.title3, weight: .bold))
            .foregroundStyle(Theme.Palette.primaryText)
    }
}

// MARK: - Entries

/// The item at the end of a row that opens a page ("时间表 ›"): the system button platter, as tall
/// as the row's artwork, like the "全部" item of a `Shelf`.
struct PGCRowEndButton: View {
    let title: String
    let height: CGFloat
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.callout)
            .frame(width: 220, height: height)
        }
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Focus

/// The one view of a page that follows where focus is, from the focused value the page's parts publish
/// beside each `.focused(_:equals:)`, and the only one that runs again when it changes. The page's
/// `@FocusState` only moves focus; reading it would run the page's body on every move (see
/// `FocusTracker`). A focused value is published by any control, whatever its style: the system's
/// segmented picker, which cannot report to a `FocusTracker`, too.
struct PGCFocusObserver<Value: Equatable>: View {
    @FocusedValue private var value: Value?
    private let moved: (Value?) -> Void

    init(_ key: KeyPath<FocusedValues, Value?>, moved: @escaping (Value?) -> Void) {
        _value = FocusedValue(key)
        self.moved = moved
    }

    var body: some View {
        Color.clear
            .onChange(of: value) { _, new in moved(new) }
            .accessibilityHidden(true)
    }
}

// MARK: - Loading

/// One line of a loading skeleton. Still, like `SkeletonLockup`: the content fades in over it.
struct PGCSkeletonBar: View {
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.Palette.placeholder)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

/// A control of the control bar that is still loading (the index's filters, the timetable's days),
/// so the page below does not move when the real one arrives.
struct PGCControlSkeleton: View {
    let width: CGFloat

    var body: some View {
        PGCSkeletonBar(width: width, height: PGCMetrics.controlHeight, radius: PGCMetrics.controlHeight / 2)
    }
}

/// A shelf of posters that is still loading.
struct PGCPosterShelfSkeleton: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(0..<6, id: \.self) { _ in SkeletonLockup(width: PGCMetrics.posterWidth, aspect: 1.5) }
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

// MARK: - Motion

extension AnyTransition {
    /// One piece of content replacing another (a channel, a day, a list, a skeleton giving way to
    /// what it stood for): the old one goes in 0.2 s and the new one fades in over 0.35 s just after,
    /// so two layouts never show through each other.
    static var pgcSwap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeInOut(duration: 0.35).delay(0.1)),
                    removal: .opacity.animation(.easeOut(duration: 0.2)))
    }

    /// Text of a hero replaced by the next one's (SPEC 3.5): the old lines go in 0.2 s; the new ones
    /// fade in over 0.35 s, each line 40 ms after the one above it. Opacity only, nothing moves.
    static func pgcHeroLine(_ order: Int) -> AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeInOut(duration: 0.35).delay(0.12 + Double(order) * 0.04)),
                    removal: .opacity.animation(.easeOut(duration: 0.2)))
    }
}
