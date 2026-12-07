import SwiftUI

/// Animation tokens tuned for smooth, non-blocking macOS rendering.
enum Motion {
    /// Hover reveals and selection feedback.
    static var quick: Animation { .easeOut(duration: 0.14) }
    /// Editor cross-fades and banner insertion.
    static var standard: Animation { .easeInOut(duration: 0.20) }
    /// Undo toast in and out.
    static var toast: Animation { .spring(response: 0.28, dampingFraction: 0.88) }

    /// Honours Reduce Motion: returns `nil` (no animation) when it is on.
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}
