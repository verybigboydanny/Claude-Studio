import SwiftUI

/// An inline, non-blocking banner for a `StoreWarning`. Shown above a list, never as an overlay.
/// Source: Docs/UI/design-system.md section 5.
struct WarningBanner: View {
    let warning: StoreWarning
    /// Shown as a dismiss button when provided.
    var onDismiss: (() -> Void)?

    var body: some View {
        let presentation = StoreWarningPresentation(warning)

        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: presentation.systemImage)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(presentation.title)
                    .font(.callout.bold())
                Text(presentation.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let onDismiss {
                Button("Dismiss", systemImage: "xmark", action: onDismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
        .padding(Spacing.s)
        .background(.quaternary, in: .rect(cornerRadius: Radius.small))
        .accessibilityElement(children: .contain)
    }
}

#Preview("Warning banner") {
    VStack(spacing: Spacing.s) {
        WarningBanner(warning: StoreWarning(kind: .storeReadOnly, detail: ""), onDismiss: {})
        WarningBanner(warning: StoreWarning(kind: .orderReset, detail: ""))
        WarningBanner(warning: StoreWarning(kind: .itemSkipped, detail: "One prompt could not be read and was skipped."))
    }
    .padding(Spacing.l)
    .frame(width: 460)
}
