import SwiftUI

/// A full-pane error state with a recovery button where one applies. Source:
/// Docs/UI/design-system.md section 5.
///
/// Only the generic recoveries (try again, reload) get a button here. Conflict resolution and
/// choosing a scope need their own dedicated UI, so the owning screen handles those.
struct ErrorStateView: View {
    let presentation: StudioErrorPresentation
    /// Called when the user taps the recovery button.
    var onRecover: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(presentation.title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(presentation.message)
        } actions: {
            if let onRecover, let recoveryTitle {
                Button(recoveryTitle, action: onRecover)
            }
        }
    }

    private var recoveryTitle: LocalizedStringKey? {
        switch presentation.recovery {
        case .retry: "Try Again"
        case .reload: "Reload"
        case .none, .resolveConflict, .chooseScope: nil
        }
    }
}

#Preview("Error: storage unavailable") {
    ErrorStateView(
        presentation: StudioErrorPresentation(.storageUnavailable(underlying: "The folder is missing.")),
        onRecover: {})
        .frame(width: 420, height: 300)
}
