import SwiftUI
import UniformTypeIdentifiers

/// Exports selected prompts as a Claude skill zip bundle, then shows the result with Reveal in Finder.
/// Source: Docs/UI/app-shell-architecture.md section 3, Docs/Contracts/02 section 7.
struct ExportSkillSheet: View {
    let availablePrompts: [Prompt]
    let initialSelection: Set<PromptID>
    let promptsModel: PromptsModel

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var selectedIDs: Set<PromptID>
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var exportReport: SkillExportReport?

    init(availablePrompts: [Prompt], initialSelection: Set<PromptID>, promptsModel: PromptsModel) {
        self.availablePrompts = availablePrompts
        self.initialSelection = initialSelection
        self.promptsModel = promptsModel
        let initial = initialSelection.isEmpty ? Set(availablePrompts.map(\.id)) : initialSelection
        _selectedIDs = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let report = exportReport {
                resultView(report)
            } else {
                formView
            }
        }
        .padding(Spacing.l)
        .frame(width: 500)
    }

    private var formView: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Export as Skill")
                .font(.headline)

            Form {
                Section {
                    TextField("Skill name", text: $name, prompt: Text("e.g. code-review-helper"))
                        .onChange(of: name) { _, newValue in
                            let clean = PromptInput.singleLine(newValue).lowercased()
                            if clean != newValue { name = clean }
                        }
                    if let nameError, !name.isEmpty {
                        Text(nameError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else {
                        Text("Lowercase letters, numbers, and hyphens only (1–\(StudioLimits.skillNameMax) chars). Cannot contain “claude” or “anthropic”.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    TextField("Description", text: $descriptionText, prompt: Text("When Claude should use this skill"), axis: .vertical)
                        .lineLimit(2...4)
                    HStack {
                        if let descError, !descriptionText.isEmpty {
                            Text(descError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        Spacer()
                        if descriptionText.count > StudioLimits.skillDescriptionMax - 128 {
                            Text("\(descriptionText.count)/\(StudioLimits.skillDescriptionMax)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(descriptionText.count > StudioLimits.skillDescriptionMax ? .red : .secondary)
                        }
                    }
                }

                Section("Included Prompts (\(selectedIDs.count))") {
                    if availablePrompts.isEmpty {
                        Text("No prompts available in this scope.")
                            .foregroundStyle(.secondary)
                    } else {
                        List(availablePrompts) { prompt in
                            Toggle(isOn: binding(for: prompt.id)) {
                                Text(prompt.title)
                                    .lineLimit(1)
                            }
                        }
                        .frame(height: 160)
                    }
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Export…") { performExport() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canExport || isExporting)
            }
        }
    }

    private func resultView(_ report: SkillExportReport) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label("Skill Bundle Exported", systemImage: "checkmark.circle.fill")
                .font(.headline)

            Text("Exported \(report.promptCount) prompt(s) to “\(report.destination.lastPathComponent)”.")

            Text("Upload this file in Claude under Customize > Skills.")
                .foregroundStyle(.secondary)

            HStack {
                Button("Reveal in Finder") {
                    SystemActions.revealInFinder(report.destination)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var nameError: String? { SkillNameValidator.validateName(name) }
    private var descError: String? { SkillNameValidator.validateDescription(descriptionText) }

    private var canExport: Bool {
        nameError == nil && descError == nil && !selectedIDs.isEmpty
    }

    private func binding(for id: PromptID) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(id) },
            set: { included in
                if included { selectedIDs.insert(id) } else { selectedIDs.remove(id) }
            })
    }

    private func performExport() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "\(trimmedName).zip",
            allowedContentTypes: [.zip],
            title: String(localized: "Export as Skill")
        ) else { return }

        let orderedIDs = availablePrompts.map(\.id).filter { selectedIDs.contains($0) }
        let spec = SkillSpec(name: trimmedName, description: trimmedDesc)

        isExporting = true
        errorMessage = nil
        Task {
            let result = await promptsModel.exportSkill(orderedIDs, skill: spec, to: url)
            isExporting = false
            switch result {
            case .success(let report):
                exportReport = report
            case .failure(let error):
                errorMessage = StudioErrorPresentation(error).message
            }
        }
    }
}
