import SwiftUI

/// One profile in the sidebar. Shows the display name verbatim (never strips a "Claude " prefix),
/// a running indicator that is also announced by VoiceOver, and an inline rename field on demand.
/// Source: Docs/UI/design-system.md section 5.
struct SidebarProfileRow: View {
    let profile: Profile
    let isRenaming: Bool
    var onCommitRename: (String) -> Void
    var onCancelRename: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        if isRenaming {
            InlineRenameField(
                initialText: profile.displayName,
                onCommit: onCommitRename,
                onCancel: onCancelRename)
        } else {
            HStack(spacing: Spacing.s) {
                Image(systemName: symbolName)
                    .foregroundStyle(Color.studioBlurple)
                    .frame(width: 16)
                    .scaleEffect(isHovering ? 1.15 : 1.0)
                Text(profile.displayName)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if profile.details.isRunning == true {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(.green)
                        .help("Running")
                        .accessibilityHidden(true)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: Radius.small)
                    .fill(Color.white.opacity(isHovering ? 0.06 : 0))
            )
            .offset(x: isHovering ? 2 : 0)
            .animation(Motion.resolved(Motion.quick, reduceMotion: reduceMotion), value: isHovering)
            .onHover { hovering in isHovering = hovering }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(profile.displayName))
            .accessibilityValue(profile.details.isRunning == true ? Text("Running") : Text(""))
        }
    }

    private var symbolName: String {
        if let custom = profile.details.iconName {
            return custom
        }
        return switch profile.kind {
        case .defaultInstance: "person.crop.circle"
        case .managed: "person.crop.rectangle"
        }
    }
}

#if DEBUG
#Preview("Sidebar rows") {
    List {
        ForEach(ProfileFixtures.profiles) { profile in
            SidebarProfileRow(profile: profile, isRenaming: false, onCommitRename: { _ in }, onCancelRename: {})
        }
    }
    .listStyle(.sidebar)
    .frame(width: 250, height: 200)
}
#endif
