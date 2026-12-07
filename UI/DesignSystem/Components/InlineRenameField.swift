import SwiftUI

/// A text field that takes focus when it appears and finishes in exactly one way:
/// Return or losing focus commits, Escape cancels. An empty or unchanged name counts as cancel,
/// because reverting a name is a separate, explicit action. Source: Docs/UI/design-system.md section 5.
///
/// Validity is the backend's decision; this only collects text.
struct InlineRenameField: View {
    let initialText: String
    var onCommit: (String) -> Void
    var onCancel: () -> Void

    @State private var text: String
    @State private var isFinished = false
    @State private var hasHadFocus = false
    @FocusState private var isFocused: Bool

    init(initialText: String, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.initialText = initialText
        self.onCommit = onCommit
        self.onCancel = onCancel
        _text = State(initialValue: initialText)
    }

    var body: some View {
        TextField("Name", text: $text)
            .focused($isFocused)
            .onSubmit(commit)
            .onExitCommand(perform: cancel)
            .onChange(of: isFocused) { _, focused in
                // A blur only means "done" once the field has really had focus. A List row can
                // reassign focus while it re-renders on selection; treating that as a commit would
                // cancel the rename before the user could type.
                if focused { hasHadFocus = true } else if hasHadFocus { commit() }
            }
            .task {
                // Ask for focus after the list has finished settling the selection.
                try? await Task.sleep(for: .milliseconds(50))
                isFocused = true
            }
            .accessibilityLabel(Text("Profile name"))
    }

    private func commit() {
        guard !isFinished else { return }
        isFinished = true
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == initialText {
            onCancel()
        } else {
            onCommit(name)
        }
    }

    private func cancel() {
        guard !isFinished else { return }
        isFinished = true
        onCancel()
    }
}

#Preview("Inline rename") {
    InlineRenameField(initialText: "Design Studio", onCommit: { _ in }, onCancel: {})
        .padding(Spacing.l)
        .frame(width: 240)
}
