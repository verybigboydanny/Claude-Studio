import Foundation

/// Validation and normalisation of prompt text, exactly as specified in
/// Docs/Contracts/03-service-protocols.md §4 (text rules, v2.2).
enum PromptTextRules {
    /// Title and category: trimmed, single line (any control character is rejected).
    static func singleLine(_ raw: String, field: PromptField, max: Int) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && field == .title { throw StudioError.invalidPrompt(reason: .emptyTitle) }
        if trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw StudioError.invalidPrompt(reason: .forbiddenCharacters(field: field))
        }
        if trimmed.count > max { throw StudioError.invalidPrompt(reason: .tooLong(field: field, max: max)) }
        return trimmed
    }

    /// Summary and body: tab and newline allowed; `\r\n` and lone `\r` become `\n`;
    /// NUL, other C0 controls and DEL are rejected. Summary is trimmed, body is not.
    static func multiLine(_ raw: String, field: PromptField, max: Int, trim: Bool) throws -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for scalar in normalized.unicodeScalars {
            let value = scalar.value
            if (value < 0x20 && value != 0x09 && value != 0x0A) || value == 0x7F {
                throw StudioError.invalidPrompt(reason: .forbiddenCharacters(field: field))
            }
        }
        let result = trim ? normalized.trimmingCharacters(in: .whitespacesAndNewlines) : normalized
        if result.count > max { throw StudioError.invalidPrompt(reason: .tooLong(field: field, max: max)) }
        return result
    }

    /// Validates and normalises a whole draft. A category that is empty after trimming becomes `nil`.
    static func normalized(_ draft: PromptDraft) throws -> PromptDraft {
        let title = try singleLine(draft.title, field: .title, max: StudioLimits.promptTitleMax)
        let summary = try multiLine(draft.summary, field: .summary, max: StudioLimits.promptSummaryMax, trim: true)
        var category: String?
        if let raw = draft.category {
            let value = try singleLine(raw, field: .category, max: StudioLimits.promptCategoryMax)
            category = value.isEmpty ? nil : value
        }
        let body = try multiLine(draft.body, field: .body, max: StudioLimits.promptBodyMax, trim: false)
        return PromptDraft(title: title, summary: summary, category: category, body: body)
    }
}
