import SwiftUI

extension FocusedValues {
    /// The focused window's profile actions. Published with `.focusedSceneValue` (not
    /// `.focusedValue`) so menu items stay enabled while focus is in the sidebar or a toolbar.
    @Entry var profileCommands: ProfileCommandContext?
}
