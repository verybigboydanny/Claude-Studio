import SwiftUI

/// Floating toast shown after deleting a prompt so the user can restore it in one click.
/// Source: Docs/UI/design-system.md section 4, Docs/UI/app-shell-architecture.md section 3.
struct UndoToast: View {
    let offer: UndoOffer
    let onUndo: () -> Void
    let onDismiss: () -> Void
    @AppStorage("useLiquidGlass") private var useLiquidGlass = true

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text("Deleted “\(offer.title)”")
                .lineLimit(1)
                .truncationMode(.tail)

            Button("Undo", action: onUndo)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .floatingSurface(enabled: useLiquidGlass)
        .shadow(radius: 8, y: 4)
        .padding(Spacing.l)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
