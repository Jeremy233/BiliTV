import SwiftUI

/// Design tokens. The numbers come from the approved prototype (`docs/design/prototype/index.html`)
/// and Apple's tvOS layout guidance: a 1920×1080pt screen, 80pt side and 60pt top/bottom safe area,
/// a 4-column grid of 410pt columns with 40pt gutters.
enum Theme {
    enum Metrics {
        /// Side inset of all content.
        static let safeH: CGFloat = 80
        /// Top and bottom inset of all content.
        static let safeV: CGFloat = 60
        /// Space between columns.
        static let gutter: CGFloat = 40
        /// Vertical space between two rows of lockups, and between shelves.
        static let rowSpacing: CGFloat = 72
        /// Space between a section title and its row.
        static let headerSpacing: CGFloat = 28
        static let coverRadius: CGFloat = 16
        static let posterRadius: CGFloat = 16
        /// Top of a page's `ControlBar`, below the sidebar pill, from the top of the safe area.
        static let controlBarTop: CGFloat = 70
        /// tvOS always lays out in 1920×1080 points.
        static let screenWidth: CGFloat = 1920
        /// Width of the content area between the side insets.
        static let contentWidth: CGFloat = screenWidth - safeH * 2

        /// Width of one column when `count` columns share the content width (4 → 410, 5 → 320, 6 → 260).
        static func columnWidth(_ count: Int) -> CGFloat {
            ((contentWidth - gutter * CGFloat(count - 1)) / CGFloat(count)).rounded(.down)
        }

        /// How far focused artwork of this height grows past its bottom edge when the system lifts it
        /// (about 10 %). Captions move down by this much so the lifted artwork does not touch them.
        static func liftOffset(_ artworkHeight: CGFloat) -> CGFloat {
            (artworkHeight * 0.05).rounded()
        }
    }

    enum Palette {
        /// The only brand colour: watched progress, the one primary button of a screen, "直播中".
        static let accent = Color(red: 251 / 255, green: 114 / 255, blue: 153 / 255)
        /// Text on top of `accent`.
        static let onAccent = Color(red: 26 / 255, green: 8 / 255, blue: 16 / 255)
        static let background = Color.black
        /// Titles and body text.
        static let primaryText = Color.white.opacity(0.96)
        /// Information lines: uploader, play count, dates.
        static let secondaryText = Color.white.opacity(0.68)
        /// Hints and notes, 25 pt and larger only.
        static let tertiaryText = Color.white.opacity(0.48)
        /// Fill of a button, menu or panel at rest.
        static let surface = Color.white.opacity(0.08)
        /// 1 pt edge of a surface where it needs one.
        static let hairline = Color.white.opacity(0.1)
        /// Fill of an image that has not loaded yet.
        static let placeholder = Color.white.opacity(0.06)
        /// Caption title while its lockup is not focused.
        static let restingTitle = Color.white.opacity(0.86)
    }

    /// The only text roles of the app (SPEC 3.2). System styles, so Dynamic Type still applies.
    enum Typography {
        /// Hero areas and detail pages, two lines at most.
        static let heroTitle = Font.system(.title2, weight: .bold)
        /// The title of a pushed page, at the leading side of its `ControlBar` (SPEC 3.6).
        static let pageTitle = Font.system(.title3, weight: .bold)
        /// Above a shelf or a grid.
        static let section = Font.system(.headline, weight: .semibold)
        /// Under a cover, two lines.
        static let cardTitle = Font.system(.body, weight: .medium)
        /// Uploader, play count, date: in `Palette.secondaryText`.
        static let meta = Font.caption
        /// Buttons and segments.
        static let button = Font.system(.callout, weight: .semibold)
        /// Chips drawn on artwork (duration, rank, "直播中"): fixed, as artwork does not scale.
        static let chip = Font.system(size: 22, weight: .semibold)
    }

    enum Motion {
        /// State changes: a caption making room under lifted artwork, a selection moving (SPEC 3.5).
        static let snap = Animation.spring(response: 0.3, dampingFraction: 1)
        /// Movement: panels coming and going, artwork growing into the player.
        static let glide = Animation.spring(response: 0.5, dampingFraction: 1)
        /// One piece of content replacing another.
        static let fade = Animation.easeInOut(duration: 0.35)
        /// What moves with focus beside the system's own lift.
        static let focus = snap
        /// Older names, kept so existing screens move without bounce: nothing in the app bounces.
        static let spring = glide
        static let soft = glide
        static let quick = Animation.easeOut(duration: 0.25)
        /// The ambient light changing with focus: slow, so the room never flickers.
        static let ambient = Animation.easeInOut(duration: 1.6)
        /// How long focus must rest on an item before the ambient light follows it. Skimming along a
        /// row leaves the room as it is; it changes once the eye settles.
        static let ambientDelay: Duration = .milliseconds(600)
    }
}
