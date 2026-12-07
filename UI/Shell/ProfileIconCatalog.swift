import SwiftUI

/// Pre-made SF Symbol icons available for customizing Claude profiles, including engineering roles.
enum ProfileIconCatalog {
    static let defaultIcon = "person.crop.circle"

    static let presets: [(symbol: String, label: String)] = [
        ("person.crop.circle", "Default"),
        ("globe", "Web Engineer"),
        ("network", "Networking / API"),
        ("paintbrush.pointed", "UI / Design Engineer"),
        ("macwindow", "Frontend / App UI"),
        ("rectangle.3.group", "Design Systems"),
        ("server.rack", "Backend Engineer"),
        ("cylinder.split.1x2", "Database / Storage"),
        ("terminal", "Systems / CLI"),
        ("chevron.left.forwardslash.chevron.right", "Full-Stack Code"),
        ("hammer", "Xcode / Build"),
        ("swift", "Swift / Apple"),
        ("iphone", "Mobile Engineer"),
        ("wrench.and.screwdriver", "DevOps / Tooling"),
        ("brain.head.profile", "AI / Research"),
        ("cpu", "Compute / ML"),
        ("sparkles", "Prompts / Skills"),
        ("lock.shield", "Security"),
        ("doc.text", "Docs / Writer"),
        ("chart.xyaxis.line", "Analytics / Data"),
        ("bolt.fill", "Fast / Prototype"),
        ("flame.fill", "Hotfix / Triage"),
        ("star.fill", "Favorite"),
        ("folder.fill", "Workspace"),
    ]
}

/// Reusable grid icon picker used in both Profile Overview and Gallery card popovers.
struct ProfileIconPickerGrid: View {
    let selectedSymbol: String
    let isEnabled: Bool
    let onSelect: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: Spacing.s)], spacing: Spacing.s) {
            ForEach(ProfileIconCatalog.presets, id: \.symbol) { preset in
                let isSelected = selectedSymbol == preset.symbol
                Button {
                    onSelect(preset.symbol)
                } label: {
                    Image(systemName: preset.symbol)
                        .font(.title3)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                        .background(
                            isSelected ? Color.accentColor : Color.white.opacity(0.08),
                            in: .rect(cornerRadius: Radius.small))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.small)
                                .strokeBorder(isSelected ? Color.white.opacity(0.35) : Color.white.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .help(preset.label)
            }
        }
    }
}
