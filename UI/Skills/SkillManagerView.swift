import SwiftUI
import UniformTypeIdentifiers

/// Central Skill Manager: create, edit, assign skills to specific Claude profiles, and export `.zip`
/// bundles for Customize > Skills.
struct SkillManagerView: View {
    let skillsModel: SkillsModel
    let profilesModel: ProfilesModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSkillID: SkillID?
    @State private var searchText = ""
    @State private var showNewSkillSheet = false

    private var filteredSkills: [Skill] {
        let terms = searchText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return skillsModel.skills }
        return skillsModel.skills.filter { skill in
            terms.allSatisfy { term in
                skill.name.localizedCaseInsensitiveContains(term)
                    || skill.description.localizedCaseInsensitiveContains(term)
                    || skill.body.localizedCaseInsensitiveContains(term)
            }
        }
    }

    var body: some View {
        Group {
            switch skillsModel.state {
            case .idle, .loading:
                LoadingStateView(title: "Loading skills…")
            case .failed(let error):
                ErrorStateView(presentation: StudioErrorPresentation(error)) {
                    Task { await skillsModel.load() }
                }
            case .loaded:
                loadedView
            }
        }
        .navigationTitle("Skills")
        .task {
            await skillsModel.loadIfNeeded()
            reconcileSelection()
        }
        .onChange(of: skillsModel.skills.map(\.id)) { _, _ in
            reconcileSelection()
        }
        .sheet(isPresented: $showNewSkillSheet) {
            NewSkillSheet(
                profilesModel: profilesModel,
                skillsModel: skillsModel,
                initialProfileIDs: [],
                onCreated: { selectedSkillID = $0.id })
        }
    }

    private var loadedView: some View {
        HSplitView {
            listPane
                .frame(minWidth: 200, idealWidth: 230, maxWidth: 320, maxHeight: .infinity)

            if let selectedID = selectedSkillID,
               let skill = skillsModel.skill(for: selectedID) {
                SkillEditorPane(
                    skill: skill,
                    skillsModel: skillsModel,
                    profilesModel: profilesModel)
                .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                ContentUnavailableView("Select a Skill", systemImage: "sparkles")
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion), value: selectedSkillID)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Search skills", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06), in: .rect(cornerRadius: Radius.small))
            .padding(Spacing.s)

            Divider()

            if skillsModel.skills.isEmpty {
                EmptyStateView(
                    title: "No Skills Yet",
                    systemImage: "sparkles",
                    message: "Create a skill and assign it to the Claude profiles you want.",
                    actionTitle: "New Skill",
                    action: { showNewSkillSheet = true })
            } else if filteredSkills.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredSkills, selection: $selectedSkillID) { skill in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(skill.name)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            if !skill.profileIDs.isEmpty {
                                Text(skill.profileIDs.count, format: .number)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .contentTransition(.numericText())
                            }
                        }
                        Text(skill.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                    .tag(skill.id)
                    .contextMenu {
                        Button("Delete", role: .destructive) {
                            Task { await skillsModel.delete(skill) }
                        }
                        .disabled(!skillsModel.canEdit)
                    }
                }
                .listStyle(.inset)
                .animation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion), value: filteredSkills.map(\.id))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Import Skill…", systemImage: "square.and.arrow.down") {
                    importSkill()
                }
                .disabled(!skillsModel.canEdit)
                .help("Import .md or .zip skill")

                Button("New Skill", systemImage: "plus") {
                    showNewSkillSheet = true
                }
                .disabled(!skillsModel.canEdit)
                .help("New Skill")
            }
        }
    }

    private func importSkill() {
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        guard let url = SystemActions.chooseOpenFile(
            allowedContentTypes: [mdType, .zip],
            title: String(localized: "Import Skill (.md or .zip)")
        ) else { return }
        Task {
            if let imported = await skillsModel.importSkill(from: url, assignTo: []) {
                selectedSkillID = imported.id
            }
        }
    }

    private func reconcileSelection() {
        if let selected = selectedSkillID, skillsModel.skill(for: selected) != nil {
            return
        }
        selectedSkillID = skillsModel.skills.first?.id
    }
}

struct SkillEditorPane: View {
    let skill: Skill
    let skillsModel: SkillsModel
    let profilesModel: ProfilesModel

    @State private var name: String
    @State private var descriptionText: String
    @State private var bodyText: String
    @State private var assignedProfiles: Set<ProfileID>
    @State private var exportReport: SkillExportReport?

    init(skill: Skill, skillsModel: SkillsModel, profilesModel: ProfilesModel) {
        self.skill = skill
        self.skillsModel = skillsModel
        self.profilesModel = profilesModel
        _name = State(initialValue: skill.name)
        _descriptionText = State(initialValue: skill.description)
        _bodyText = State(initialValue: skill.body)
        _assignedProfiles = State(initialValue: skill.profileIDs)
    }

    private var nameError: String? { SkillNameValidator.validateName(name) }
    private var descError: String? { SkillNameValidator.validateDescription(descriptionText) }

    private var isDirty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) != skill.name
            || descriptionText.trimmingCharacters(in: .whitespacesAndNewlines) != skill.description
            || bodyText != skill.body
            || assignedProfiles != skill.profileIDs
    }

    private var canSave: Bool {
        isDirty && nameError == nil && descError == nil && skillsModel.canEdit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    TextField("skill-name", text: $name)
                        .font(.title2.weight(.semibold))
                        .textFieldStyle(.plain)
                        .onChange(of: name) { _, newValue in
                            let clean = PromptInput.singleLine(newValue).lowercased()
                            if clean != newValue { name = clean }
                        }

                    Spacer()

                    Button("Save") {
                        saveChanges()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
                }

                if let nameError {
                    Text(nameError)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Lowercase letters, numbers, and hyphens only (1–\(StudioLimits.skillNameMax) chars). Cannot contain “claude” or “anthropic”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                TextField("Description (when Claude should use this skill)", text: $descriptionText, axis: .vertical)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)

                if let descError {
                    Text(descError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: Spacing.s) {
                    Menu {
                        Button("Export as .zip…") { exportZip() }
                        Button("Export as .md (SKILL.md)…") { exportMarkdown() }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button("Copy SKILL.md", systemImage: "doc.on.doc") {
                        SystemActions.copyToPasteboard(renderedMarkdown)
                    }
                    .controlSize(.small)

                    Spacer()

                    Button("Delete", systemImage: "trash", role: .destructive) {
                        Task { await skillsModel.delete(skill) }
                    }
                    .controlSize(.small)
                    .disabled(!skillsModel.canEdit)
                }

                if let report = exportReport {
                    HStack(spacing: Spacing.s) {
                        Label("Exported “\(report.destination.lastPathComponent)” — Upload in Claude under Customize > Skills.", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reveal in Finder") {
                            SystemActions.revealInFinder(report.destination)
                        }
                        .controlSize(.small)
                    }
                    .padding(Spacing.s)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: Radius.small))
                }
            }

            Divider()

            HSplitView {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Instructions (SKILL.md)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $bodyText)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                }
                .frame(minWidth: 240)

                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Assigned Claude Profiles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if profilesModel.profiles.isEmpty {
                        Text("No Claude profiles found.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        List(profilesModel.profiles) { profile in
                            Toggle(isOn: profileBinding(for: profile.id)) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(profile.displayName)
                                        .lineLimit(1)
                                    if profile.details.isRunning == true {
                                        Text("Running")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(!skillsModel.canEdit)
                        }
                        .listStyle(.inset)
                    }
                }
                .frame(minWidth: 190, idealWidth: 220, maxWidth: 280)
                .padding(.leading, Spacing.s)
            }
        }
        .padding(Spacing.l)
        .disabled(skillsModel.isEditingDisabled)
        .onChange(of: skill) { _, updated in
            name = updated.name
            descriptionText = updated.description
            bodyText = updated.body
            assignedProfiles = updated.profileIDs
        }
    }

    private func profileBinding(for id: ProfileID) -> Binding<Bool> {
        Binding(
            get: { assignedProfiles.contains(id) },
            set: { included in
                if included { assignedProfiles.insert(id) } else { assignedProfiles.remove(id) }
            })
    }

    private func saveChanges() {
        let draft = SkillDraft(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            body: bodyText,
            profileIDs: assignedProfiles)
        Task { await skillsModel.update(skill, with: draft) }
    }

    private func exportZip() {
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "\(skill.name).zip",
            allowedContentTypes: [.zip],
            title: String(localized: "Export Skill (.zip)")
        ) else { return }
        Task {
            if case .success(let report) = await skillsModel.exportZip(skill, to: url) {
                exportReport = report
            }
        }
    }

    private func exportMarkdown() {
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "\(skill.name).md",
            allowedContentTypes: [mdType],
            title: String(localized: "Export Skill (.md)")
        ) else { return }
        Task {
            if case .success(let report) = await skillsModel.exportMarkdown(skill, to: url) {
                exportReport = report
            }
        }
    }

    private var renderedMarkdown: String {
        let escapedDesc = descriptionText
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "---\nname: \(name)\ndescription: \"\(escapedDesc)\"\n---\n\n\(bodyText)\n"
    }
}

struct NewSkillSheet: View {
    let profilesModel: ProfilesModel
    let skillsModel: SkillsModel
    let initialProfileIDs: Set<ProfileID>
    let onCreated: (Skill) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var bodyText = ""
    @State private var selectedProfiles: Set<ProfileID>

    init(
        profilesModel: ProfilesModel,
        skillsModel: SkillsModel,
        initialProfileIDs: Set<ProfileID>,
        onCreated: @escaping (Skill) -> Void
    ) {
        self.profilesModel = profilesModel
        self.skillsModel = skillsModel
        self.initialProfileIDs = initialProfileIDs
        self.onCreated = onCreated
        _selectedProfiles = State(initialValue: initialProfileIDs)
    }

    private var nameError: String? { SkillNameValidator.validateName(name) }
    private var descError: String? { SkillNameValidator.validateDescription(descriptionText) }
    private var canCreate: Bool { nameError == nil && descError == nil && skillsModel.canEdit }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("New Skill")
                .font(.headline)

            Form {
                Section {
                    TextField("Skill name", text: $name, prompt: Text("e.g. code-review-helper"))
                        .onChange(of: name) { _, newValue in
                            let clean = PromptInput.singleLine(newValue).lowercased()
                            if clean != newValue { name = clean }
                        }
                    if let nameError, !name.isEmpty {
                        Text(nameError).font(.caption).foregroundStyle(.red)
                    } else {
                        Text("Lowercase letters, numbers, and hyphens only (1–\(StudioLimits.skillNameMax) chars). Cannot contain “claude” or “anthropic”.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    TextField("Description", text: $descriptionText, prompt: Text("When Claude should use this skill"), axis: .vertical)
                        .lineLimit(2...4)
                    if let descError, !descriptionText.isEmpty {
                        Text(descError).font(.caption).foregroundStyle(.red)
                    }
                }

                Section("Assign to Profiles") {
                    if profilesModel.profiles.isEmpty {
                        Text("No Claude profiles found.")
                            .foregroundStyle(.secondary)
                    } else {
                        List(profilesModel.profiles) { profile in
                            Toggle(profile.displayName, isOn: Binding(
                                get: { selectedProfiles.contains(profile.id) },
                                set: { included in
                                    if included { selectedProfiles.insert(profile.id) } else { selectedProfiles.remove(profile.id) }
                                }))
                        }
                        .frame(height: 140)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Create") {
                    let draft = SkillDraft(
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
                        body: bodyText,
                        profileIDs: selectedProfiles)
                    Task {
                        if let created = await skillsModel.create(draft: draft) {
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
        .frame(width: 480)
    }
}
