import Foundation

/// The result of trying to save an edited prompt. Autosave must never lose typed text, so every
/// outcome tells the editor exactly what to do next.
enum SaveOutcome: Equatable {
    /// Stored. Carries the prompt as the store now has it (new revision).
    case saved(Prompt)
    /// The prompt changed elsewhere since it was loaded. Carries the current stored version.
    case conflict(Prompt)
    /// Refused or failed. The editor keeps the text and shows why.
    case failed(StudioErrorPresentation)
    /// Another change is still in flight; retry shortly.
    case busy
    /// The store is read-only (another Claude Studio process owns it); nothing was sent.
    case readOnly
}
