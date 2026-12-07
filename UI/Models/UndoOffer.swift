import Foundation

/// A just-deleted prompt that can still be brought back with one click. Drives the Undo toast.
/// Deletion is always recoverable (owner decision), so there is no confirmation dialog, only this.
struct UndoOffer: Identifiable, Equatable {
    let id = UUID()
    let promptID: PromptID
    let title: String
}
