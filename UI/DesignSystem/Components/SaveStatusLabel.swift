import SwiftUI

/// Always-visible autosave state for the prompt editor. Source: Docs/UI/design-system.md section 5.
struct SaveStatusLabel: View {
    let status: SaveStatus

    var body: some View {
        Label(status.text, systemImage: status.systemImage)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .accessibilityElement(children: .combine)
    }
}

#Preview("Save status") {
    VStack(alignment: .leading, spacing: Spacing.s) {
        SaveStatusLabel(status: .saved)
        SaveStatusLabel(status: .saving)
        SaveStatusLabel(status: .unsaved)
        SaveStatusLabel(status: .failed)
        SaveStatusLabel(status: .titleRequired)
    }
    .padding(Spacing.l)
}
