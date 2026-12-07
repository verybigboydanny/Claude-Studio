import Foundation

/// The save state of the prompt editor. Shown by `SaveStatusLabel`.
/// Source: Docs/UI/app-shell-architecture.md section 3 (autosave).
enum SaveStatus: Equatable {
    /// Everything typed is stored.
    case saved
    /// A save call is in flight.
    case saving
    /// Typed text is waiting for the debounce to elapse.
    case unsaved
    /// The last save failed; the text is still held in the editor.
    case failed
    /// The title is empty, so nothing is submitted and the text is kept locally.
    case titleRequired

    /// The symbol and text pair, so state is never shown by colour alone.
    var systemImage: String {
        switch self {
        case .saved: "checkmark.circle"
        case .saving: "arrow.triangle.2.circlepath"
        case .unsaved: "pencil.circle"
        case .failed: "exclamationmark.triangle"
        case .titleRequired: "textformat"
        }
    }

    var text: String {
        switch self {
        case .saved: String(localized: "Saved")
        case .saving: String(localized: "Saving…")
        case .unsaved: String(localized: "Unsaved changes")
        case .failed: String(localized: "Could not save")
        case .titleRequired: String(localized: "Title required")
        }
    }
}
