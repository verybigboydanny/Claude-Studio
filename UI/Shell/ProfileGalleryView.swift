import SwiftUI

/// Grid/Gallery view of all Claude profiles with uniform-height dark Liquid Glass cards,
/// live resource graphs, clickable icon customisation, selectable multi-profile Open/Quit with
/// Select All, and New/Import profile controls.
struct ProfileGalleryView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ProfilesModel.self) private var profiles
    @Environment(SkillsModel.self) private var skills
    @Bindable var window: WindowState

    @AppStorage("useLiquidGlass") private var useLiquidGlass = true
    @State private var selectedIDs: Set<ProfileID> = []
    @State private var showNewProfileSheet = false
    @State private var showImportSheet = false

    private let columns = [
        GridItem(.adaptive(minimum: 250, maximum: 340), spacing: Spacing.m)
    ]

    private var runningCount: Int {
        profiles.profiles.filter { $0.details.isRunning == true }.count
    }

    private var totalCPU: Double {
        profiles.profiles.compactMap(\.details.resources?.cpuPercent).reduce(0, +)
    }

    private var totalMemoryBytes: UInt64 {
        profiles.profiles.compactMap(\.details.resources?.memoryBytes).reduce(0, +)
    }

    private var allSelected: Bool {
        !profiles.profiles.isEmpty && selectedIDs.count == profiles.profiles.count
    }

    private var targetIDsForOpen: [ProfileID] {
        selectedIDs.isEmpty ? profiles.profiles.map(\.id) : Array(selectedIDs)
    }

    private var targetIDsForQuit: [ProfileID] {
        let candidates = selectedIDs.isEmpty ? profiles.profiles.map(\.id) : Array(selectedIDs)
        return candidates.filter { id in
            profiles.profile(for: id)?.details.isRunning == true
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                summaryBar

                if profiles.profiles.isEmpty {
                    EmptyStateView(
                        title: "No Claude profiles found",
                        systemImage: "person.crop.rectangle.stack",
                        message: "Create a new profile in BigBoyClaudes or import an existing one.",
                        actionTitle: "New Profile…",
                        action: { showNewProfileSheet = true })
                } else {
                    LazyVGrid(columns: columns, spacing: Spacing.m) {
                        ForEach(profiles.profiles) { profile in
                            ProfileGalleryCard(
                                profile: profile,
                                history: profiles.resourceHistory[profile.id]
                                    ?? (profile.details.resources.map { [$0] } ?? []),
                                skillCount: skills.skills(for: profile.id).count,
                                isSelected: selectedIDs.contains(profile.id),
                                canEdit: profiles.canEdit,
                                useLiquidGlass: useLiquidGlass,
                                onToggleSelect: {
                                    if selectedIDs.contains(profile.id) {
                                        selectedIDs.remove(profile.id)
                                    } else {
                                        selectedIDs.insert(profile.id)
                                    }
                                },
                                onSelectIcon: { symbol in
                                    Task { await profiles.setIcon(symbol, for: profile.id) }
                                },
                                onOpen: { Task { await profiles.open(profile.id) } },
                                onQuit: { Task { await profiles.quit(profile.id) } },
                                onSelect: { window.route = .profile(profile.id) })
                        }
                    }
                }
            }
            .padding(Spacing.l)
            .animation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion), value: profiles.profiles.map(\.id))
            .animation(Motion.resolved(Motion.quick, reduceMotion: reduceMotion), value: runningCount)
            .animation(Motion.resolved(Motion.quick, reduceMotion: reduceMotion), value: useLiquidGlass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Profiles Gallery")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $useLiquidGlass) {
                    Label("Liquid Glass", systemImage: "sparkles.rectangle.stack")
                }
                .help("Toggle Liquid Glass surfaces")

                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(profiles.profiles.map(\.id))
                    }
                }
                .disabled(profiles.profiles.isEmpty)

                Button(selectedIDs.isEmpty ? "Open All" : "Open Selected (\(selectedIDs.count))", systemImage: "play.fill") {
                    Task { await profiles.openSelected(targetIDsForOpen) }
                }
                .disabled(profiles.profiles.isEmpty)

                Button(selectedIDs.isEmpty ? "Quit All" : "Quit Selected", systemImage: "stop.fill") {
                    Task { await profiles.quitSelected(targetIDsForQuit) }
                }
                .disabled(targetIDsForQuit.isEmpty)

                Menu {
                    Button("New Profile…") { showNewProfileSheet = true }
                    Button("Import from Claude Profiles…") { showImportSheet = true }
                } label: {
                    Label("Add Profile", systemImage: "plus")
                }
                .disabled(!profiles.canEdit)
            }
        }
        .sheet(isPresented: $showNewProfileSheet) {
            NewProfileSheet(profiles: profiles) { created in
                window.route = .profile(created.id)
            }
        }
        .sheet(isPresented: $showImportSheet) {
            ImportClaudeProfilesSheet(profiles: profiles) { imported in
                window.route = .profile(imported.id)
            }
        }
    }

    private var summaryBar: some View {
        HStack(spacing: Spacing.l) {
            Label("\(runningCount) of \(profiles.profiles.count) running", systemImage: "circle.fill")
                .foregroundStyle(runningCount > 0 ? .green : .secondary)
                .font(.subheadline.weight(.medium))

            if runningCount > 0 {
                Label(String(format: "CPU %.1f%%", totalCPU), systemImage: "cpu")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)

                Label(Self.formatMemory(totalMemoryBytes), systemImage: "memorychip")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !selectedIDs.isEmpty {
                Text("\(selectedIDs.count) selected")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.25), in: .capsule)
            }
        }
        .padding(Spacing.m)
        .floatingSurface(enabled: useLiquidGlass)
    }

    private func importProfileFolder() {
        guard let url = SystemActions.chooseDirectory(title: String(localized: "Import Claude Profile Folder")) else { return }
        Task {
            if let imported = await profiles.importProfile(from: url) {
                window.route = .profile(imported.id)
            }
        }
    }

    static func formatMemory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }
}

private struct ProfileGalleryCard: View {
    let profile: Profile
    let history: [ProfileResourceUsage]
    let skillCount: Int
    let isSelected: Bool
    let canEdit: Bool
    let useLiquidGlass: Bool
    let onToggleSelect: () -> Void
    let onSelectIcon: (String) -> Void
    let onOpen: () -> Void
    let onQuit: () -> Void
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showIconPopover = false
    @State private var isHovering = false
    @State private var appeared = false
    @State private var pulse = false

    private var isRunning: Bool { profile.details.isRunning == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            // Header: checkbox + clickable icon + full profile name + subtle status dot
            HStack(alignment: .center, spacing: Spacing.s) {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Select profile")

                Button {
                    showIconPopover = true
                } label: {
                    Image(systemName: profile.details.iconName ?? ProfileIconCatalog.defaultIcon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.studioBlurple, in: .rect(cornerRadius: Radius.small))
                }
                .buttonStyle(.plain)
                .help("Change profile icon")
                .popover(isPresented: $showIconPopover) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text("Choose Icon")
                            .font(.subheadline.weight(.semibold))
                        ProfileIconPickerGrid(
                            selectedSymbol: profile.details.iconName ?? ProfileIconCatalog.defaultIcon,
                            isEnabled: canEdit,
                            onSelect: { symbol in
                                onSelectIcon(symbol)
                                showIconPopover = false
                            })
                    }
                    .padding(Spacing.m)
                    .frame(width: 260)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    if profile.isAliased {
                        Text(profile.nativeName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                ZStack {
                    if isRunning {
                        Circle()
                            .fill(Color.green.opacity(0.35))
                            .frame(width: 14, height: 14)
                            .scaleEffect(pulse ? 1.35 : 0.85)
                            .opacity(pulse ? 0.15 : 0.75)
                    }
                    Circle()
                        .fill(isRunning ? Color.green : Color.white.opacity(0.18))
                        .frame(width: 8, height: 8)
                }
                .help(isRunning ? "Running" : "Stopped")
            }

            Divider()
                .overlay(Color.white.opacity(0.08))

            // Fixed-height resource section so every card in the grid is identical in height
            Group {
                if isRunning, !history.isEmpty {
                    ResourceGraphView(samples: history, compact: true)
                } else {
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        Text(isRunning ? "Collecting resource samples…" : "Not running")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(isRunning ? "CPU & memory updating" : "0.0% CPU • 0 MB")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 82)
            .clipped()

            // Footer: skills badge + Open/Quit + Details
            HStack(spacing: Spacing.s) {
                Label("\(skillCount) skill(s)", systemImage: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.06), in: .capsule)

                Spacer()

                if isRunning {
                    Button("Quit", action: onQuit)
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                } else {
                    Button("Open", action: onOpen)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                }

                Button("Details", action: onSelect)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            }
        }
        .padding(Spacing.m)
        .floatingSurface(enabled: useLiquidGlass)
        .brightness(isHovering ? 0.035 : 0)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.medium)
                .strokeBorder(isSelected ? Color.studioBlurple : (isHovering ? Color.studioBlurple.opacity(0.55) : Color.clear), lineWidth: 1.5)
        )
        .shadow(color: isHovering ? Color.studioBlurple.opacity(0.28) : .clear, radius: isHovering ? 12 : 0, y: isHovering ? 4 : 0)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 10)
        .animation(Motion.resolved(Motion.quick, reduceMotion: reduceMotion), value: isHovering)
        .animation(Motion.resolved(Motion.quick, reduceMotion: reduceMotion), value: isSelected)
        .onHover { hovering in
            isHovering = hovering
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                    appeared = true
                }
                if isRunning {
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }
            }
        }
        .onChange(of: isRunning) { _, running in
            guard !reduceMotion else { return }
            if running {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                pulse = false
            }
        }
    }
}
