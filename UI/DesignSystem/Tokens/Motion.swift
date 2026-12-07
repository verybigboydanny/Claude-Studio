import SwiftUI

/// Animation tokens. Source: Docs/UI/design-system.md section 3 ("Motion").
///
/// These are computed so they never create non-Sendable shared state under Swift 6 strict
/// concurrency. Always apply them with `withAnimation` or `.animation(_:value:)`, never the bare
/// `.animation(_:)`, and always pass them through `Motion.resolved(_:reduceMotion:)`.
enum Motion {
    /// Hover reveals and selection feedback.
    static var quick: Animation { .snappy(duration: 0.18) }
    /// Editor cross-fades and banner insertion.
    static var standard: Animation { .smooth(duration: 0.25) }
    /// Undo toast in and out.
    static var toast: Animation { .smooth(duration: 0.3) }

    /// Honours Reduce Motion: returns `nil` (no animation) when it is on.
    ///
    /// Read the flag from `@Environment(\.accessibilityReduceMotion)` in the view and pass it in.
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}
