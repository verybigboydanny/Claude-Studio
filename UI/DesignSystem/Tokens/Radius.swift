import SwiftUI

/// Corner radii. Source: Docs/UI/design-system.md section 3 ("Shape").
///
/// Named `Radius`, not `Shape`, because `Shape` is a SwiftUI protocol. Use with
/// `.rect(cornerRadius:)` (continuous corners by default). Rows have no radius of their own: the
/// list supplies the selection shape.
enum Radius {
    /// Hover fills and inline banners.
    static let small: CGFloat = 6
    /// Floating surfaces such as the undo toast.
    static let medium: CGFloat = 10
}
