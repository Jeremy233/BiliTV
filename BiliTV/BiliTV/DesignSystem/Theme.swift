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
        static let rowSpacing: CGFloat = 64
        /// Space between a section title and its row.
        static let headerSpacing: CGFloat = 26
        static let coverRadius: CGFloat = 20
        static let posterRadius: CGFloat = 18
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
        /// The only brand colour. Progress, the primary action and "yours" markers; nothing else.
        static let accent = Color(red: 251 / 255, green: 114 / 255, blue: 153 / 255)
        /// Text on top of `accent`.
        static let onAccent = Color(red: 26 / 255, green: 8 / 255, blue: 16 / 255)
        static let background = Color.black
        /// Fill of an image that has not loaded yet.
        static let placeholder = Color.white.opacity(0.07)
        /// Caption title while its lockup is not focused.
        static let restingTitle = Color.white.opacity(0.8)
    }

    enum Motion {
        /// Things that land: the deck, a highlight lens, a pressed control.
        static let spring = Animation.spring(response: 0.5, dampingFraction: 0.7)
        /// Large surfaces: panels and sheets.
        static let soft = Animation.spring(response: 0.5, dampingFraction: 0.9)
        /// The ambient light changing with focus: slow, so the room never flickers.
        static let ambient = Animation.easeInOut(duration: 1.1)
        /// Small state changes: colour, opacity.
        static let quick = Animation.easeOut(duration: 0.3)
        /// What moves with focus beside the system's own lift (a caption making room under lifted
        /// artwork): close to the lift's own timing, so the two read as one movement.
        static let focus = Animation.spring(response: 0.28, dampingFraction: 0.92)
        /// How long focus must rest on an item before the ambient light follows it. Skimming along a
        /// row leaves the room as it is; it changes once the eye settles.
        static let ambientDelay: Duration = .milliseconds(300)
    }
}
