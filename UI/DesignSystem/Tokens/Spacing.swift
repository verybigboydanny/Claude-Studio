import SwiftUI

/// The 4 pt spacing grid. Source: Docs/UI/design-system.md section 3.
///
/// Prefer SwiftUI's adaptive default spacing where no deliberate value is needed; use these tokens
/// when a layout needs an explicit, consistent value. Views never hard-code spacing numbers.
enum Spacing {
    /// Icon-to-text nudges.
    static let xxs: CGFloat = 2
    /// Tight label groups.
    static let xs: CGFloat = 4
    /// Row-internal gaps.
    static let s: CGFloat = 8
    /// Row vertical padding, form gaps.
    static let m: CGFloat = 12
    /// Pane insets.
    static let l: CGFloat = 16
    /// Section separation.
    static let xl: CGFloat = 24
    /// Empty-state breathing room.
    static let xxl: CGFloat = 32
}
