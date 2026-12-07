import SwiftUI

/// Modal sheet to create a new Studio-managed Claude profile inside `BigBoyClaudes`.
struct NewProfileSheet: View {
    let profiles: ProfilesModel
    let onCreated: (Profile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var selectedIcon = ProfileIconCatalog.defaultIcon

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && profiles.canEdit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("New Claude Profile")
                .font(.headline)

            Text("Creates a new isolated profile folder inside BigBoyClaudes.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Profile name", text: $name, prompt: Text("e.g. Work, Design, Research"))
                .textFieldStyle(.roundedBorder)

            Text("Icon")
                .font(.subheadline.weight(.medium))

            ProfileIconPickerGrid(
                selectedSymbol: selectedIcon,
                isEnabled: profiles.canEdit,
                onSelect: { selectedIcon = $0 })

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Create") {
                    Task {
                        if let created = await profiles.createProfile(name: name, iconName: selectedIcon) {
                            onCreated(created)
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canCreate)
            }
        }
        .padding(Spacing.l)
        .frame(width: 420)
    }
}
