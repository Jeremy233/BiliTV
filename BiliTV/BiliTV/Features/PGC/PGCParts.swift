import SwiftUI
import BiliKit

// Pieces shared by the PGC screens. Everything else comes from the design system.

// MARK: - Primary button

/// The one primary action of a season. It plays, or, when the service will not play it here, it
/// is a disabled button that says exactly why (region, 大会员, purchase, DRM, not out yet).
struct PGCPlayButton: View {
    let title: String
    let refusal: PGCPlaybackError?
    let identifier: String
    let action: () -> Void

    var body: some View {
        if let refusal {
            Button {} label: { Label(refusal.pgcButtonTitle, systemImage: refusal.pgcSymbol) }
                .buttonStyle(UnavailableButtonStyle())
                .disabled(true)
                .accessibilityIdentifier(identifier)
        } else {
            Button(action: action) { Label(title, systemImage: "play.fill") }
                .primaryAction()
                .accessibilityIdentifier(identifier)
        }
    }
}

/// A quiet capsule that reads as a button that cannot be pressed: no focus, no accent.
private struct UnavailableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 36)
            .frame(height: 78)
            .background(.white.opacity(0.1), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1.5) }
    }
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
                    Label("已\(word)", systemImage: "checkmark")
                }
            } else {
                Button { setFollowing(true) } label: { Label(word, systemImage: "plus") }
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

/// A poster in a ranking, with its place as a large numeral beside it.
struct PGCRankedPosterLockup: View {
    let rank: Int
    let model: PosterModel
    let action: () -> Void

    private let width = Theme.Metrics.columnWidth(6)

    var body: some View {
        HStack(alignment: .top, spacing: rank >= 10 ? -44 : -30) {
            // Drawn beside the artwork like a chip on it, so it has a fixed size.
            Text(String(rank))
                .font(.system(size: 230, weight: .heavy))
                .tracking(-10)
                .foregroundStyle(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.18)],
                                                startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
                .frame(height: (width * 1.5).rounded(), alignment: .bottom)
                .offset(y: 44)
                .accessibilityHidden(true)
            PosterLockup(model: model, width: width, action: action)
                .accessibilityLabel("第 \(rank) 名，\(model.title)")
        }
    }
}

/// A followed season in the 追番 grid: how far the user is, how far the season is, and a dot when
/// there are episodes the user has not seen yet. `PosterLockup` has one caption line and no dot,
/// so this is its own lockup with the same look.
struct PGCFollowPosterLockup: View {
    let item: PGCFollowItem
    let action: () -> Void

    var body: some View {
        Button(action: action) { FollowPosterLabel(item: item) }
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

    private let width = Theme.Metrics.columnWidth(6)
    private var url: URL? { PGCText.image(item.card.cover, width: 390, height: 585) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RemoteImage(url: url, maxPixel: 780) { loaded in
                tint = loaded.tint
                if isFocused { ambient?.focus(imageURL: url, tint: loaded.tint) }
            }
            .frame(width: width, height: (width * 1.5).rounded())
            .overlay(alignment: .topTrailing) {
                if item.pgcHasNewEpisode {
                    Circle()
                        .fill(Theme.Palette.accent)
                        .frame(width: 18, height: 18)
                        .shadow(color: Theme.Palette.accent.opacity(0.8), radius: 10)
                        .padding(14)
                        .accessibilityLabel("有新剧集")
                }
            }
            .overlay(alignment: .bottom) { if let fraction = item.pgcWatchedFraction { ProgressLine(value: fraction) } }
            .clipShape(.rect(cornerRadius: Theme.Metrics.posterRadius, style: .continuous))
            .hoverEffect(.highlight)
            .background { FocusGlow(tint: tint, isOn: isFocused, cornerRadius: Theme.Metrics.posterRadius) }

            VStack(alignment: .leading, spacing: 6) {
                Text(item.card.title)
                    .font(.caption)
                    .foregroundStyle(isFocused ? Color.white : Theme.Palette.restingTitle)
                Text(item.pgcProgressLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let latest = item.card.progressText {
                    Text(PGCText.spaced(latest)).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 4)
            .offset(y: isFocused ? Theme.Metrics.liftOffset(width * 1.5) : 0)
        }
        .frame(width: width, alignment: .leading)
        .animation(Theme.Motion.quick, value: isFocused)
        .onChange(of: isFocused) { _, focused in
            if focused { ambient?.focus(imageURL: url, tint: tint) }
        }
    }
}

// MARK: - Entry tiles

/// A tile that opens a page (时间表, 全部): the system button platter, sized like the row it ends.
struct PGCEntryTile: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    let width: CGFloat
    let height: CGFloat
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                Image(systemName: systemImage).font(.title2)
                VStack(spacing: 6) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.center)
            }
            .frame(width: width, height: height)
        }
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Loading

/// One line of a loading skeleton. Pulses with the clock, like `SkeletonLockup`.
struct PGCSkeletonBar: View {
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.Palette.placeholder)
                .frame(width: width, height: height)
                .opacity(reduceMotion ? 1 : 0.725 + 0.275 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 0.9))
        }
        .accessibilityHidden(true)
    }
}

/// A shelf of posters that is still loading.
struct PGCPosterShelfSkeleton: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            HStack(alignment: .top, spacing: Theme.Metrics.gutter) {
                ForEach(0..<6, id: \.self) { _ in SkeletonLockup(width: Theme.Metrics.columnWidth(6), aspect: 1.5) }
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
}

// MARK: - Motion

extension View {
    /// The stage's text entrance (SPEC 3.5): each line rises 24pt and fades in, 40ms after the one
    /// above it, after the old text has gone (0.13s). With Reduce Motion it only fades.
    func pgcStageRise(_ order: Int, shown: Bool, reduceMotion: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 24)
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.62).delay(0.13 + Double(order) * 0.04), value: shown)
    }
}

extension AnyTransition {
    /// How stage text leaves: 0.13s, fading and moving up a little.
    static var pgcStageExit: AnyTransition {
        .asymmetric(insertion: .identity,
                    removal: .opacity.combined(with: .offset(y: -14)).animation(.easeOut(duration: 0.13)))
    }
}
