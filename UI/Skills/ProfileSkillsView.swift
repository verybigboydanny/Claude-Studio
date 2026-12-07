import SwiftUI
import UniformTypeIdentifiers

/// Per-profile Skills tab: toggle which Studio-managed skills are assigned to this Claude profile,
/// create a skill for it, or export a skill `.zip` to upload under Customize > Skills.
struct ProfileSkillsView: View {
    let profile: Profile
    let skillsModel: SkillsModel
    let profilesModel: ProfilesModel

    @State private var showNewSkillSheet = false
    @State private var lastExportReport: SkillExportReport?

    var body: some View {
        Group {
            switch skillsModel.state {
            case .idle, .loading:
                LoadingStateView(title: "Loading skills…")
            case .failed(let error):
                ErrorStateView(presentation: StudioErrorPresentation(error)) {
                    Task { await skillsModel.load() }
                }
            case .loaded(let allSkills):
                if allSkills.isEmpty {
                    EmptyStateView(
                        title: "No Skills Yet",
                        systemImage: "sparkles",
                        message: "Create a skill to assign it to \(profile.displayName) and export it for Claude.",
                        actionTitle: "New Skill",
                        action: { showNewSkillSheet = true })
                } else {
                    content(allSkills)
                }
            }
        }
        .task {
            await skillsModel.loadIfNeeded()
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
            }
        }
        .sheet(isPresented: $showNewSkillSheet) {
            NewSkillSheet(
                profilesModel: profilesModel,
                skillsModel: skillsModel,
                initialProfileIDs: [profile.id],
                onCreated: { _ in })
        }
    }

    private func content(_ allSkills: [Skill]) -> some View {
        VStack(spacing: 0) {
            if let report = lastExportReport {
                HStack(spacing: Spacing.s) {
                    Label("Exported “\(report.destination.lastPathComponent)” — Upload in Claude under Customize > Skills.", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                    Spacer()
                    Button("Reveal in Finder") {
                        SystemActions.revealInFinder(report.destination)
                    }
                    .controlSize(.small)
                }
                .padding(Spacing.s)
                .background(.quaternary.opacity(0.4))
            }

            List {
                Section("Skills for \(profile.displayName)") {
                    ForEach(allSkills) { skill in
                        let isAssigned = skill.profileIDs.contains(profile.id)
                        HStack(spacing: Spacing.m) {
                            Toggle(isOn: Binding(
                                get: { isAssigned },
                                set: { _ in
                                    Task { await skillsModel.toggleProfile(profile.id, for: skill) }
                                })) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(skill.name)
                                            .font(.body.weight(.medium))
                                        Text(skill.description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .disabled(!skillsModel.canEdit)

                            Spacer()

                            if isAssigned {
                                Menu("Export") {
                                    Button("Export as .zip…") { exportZip(skill) }
                                    Button("Export as .md…") { exportMarkdown(skill) }
                                }
                                .controlSize(.small)
                                .fixedSize()
                            }
                        }
                        .padding(.vertical, Spacing.xs)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func importSkill() {
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        guard let url = SystemActions.chooseOpenFile(
            allowedContentTypes: [mdType, .zip],
            title: String(localized: "Import Skill (.md or .zip)")
        ) else { return }
        Task {
            await skillsModel.importSkill(from: url, assignTo: [profile.id])
        }
    }

    private func exportZip(_ skill: Skill) {
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "\(skill.name).zip",
            allowedContentTypes: [.zip],
            title: String(localized: "Export Skill (.zip)")
        ) else { return }
        Task {
            if case .success(let report) = await skillsModel.exportZip(skill, to: url) {
                lastExportReport = report
            }
        }
    }

    private func exportMarkdown(_ skill: Skill) {
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "\(skill.name).md",
            allowedContentTypes: [mdType],
            title: String(localized: "Export Skill (.md)")
        ) else { return }
        Task {
            if case .success(let report) = await skillsModel.exportMarkdown(skill, to: url) {
                lastExportReport = report
            }
        }
    }
}
