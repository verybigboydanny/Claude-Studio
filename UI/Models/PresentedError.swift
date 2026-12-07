import Foundation

/// A failed user-initiated operation, ready to show in an alert. `Identifiable` so `.alert(item:)`
/// can present a new error even if the previous one has the same wording.
struct PresentedError: Identifiable, Equatable {
    let id = UUID()
    let presentation: StudioErrorPresentation
}
