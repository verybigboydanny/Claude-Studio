import SwiftUI

extension FocusedValues {
    /// The focused window's prompt actions. Published with `.focusedSceneValue` so menu items stay
    /// enabled while focus is in the sidebar, list, or editor.
    @Entry var promptCommands: PromptCommandContext?
}
