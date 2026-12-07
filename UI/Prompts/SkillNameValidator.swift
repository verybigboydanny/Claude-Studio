import Foundation

/// Client-side validation for Claude skill names and descriptions before exporting.
/// Source: Docs/Contracts/02 section 7 and Anthropic skill naming rules.
enum SkillNameValidator {
    static let reservedWords = ["claude", "anthropic"]

    static func validateName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return String(localized: "Enter a skill name.")
        }
        if trimmed.count > StudioLimits.skillNameMax {
            return String(localized: "Skill names can be up to \(StudioLimits.skillNameMax) characters.")
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        if trimmed.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            return String(localized: "Use only lowercase letters, numbers, and hyphens.")
        }
        for word in reservedWords where trimmed.contains(word) {
            return String(localized: "Skill names cannot contain “\(word)”.")
        }
        return nil
    }

    static func validateDescription(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return String(localized: "Enter a description of when Claude should use this skill.")
        }
        if trimmed.count > StudioLimits.skillDescriptionMax {
            return String(localized: "Descriptions can be up to \(StudioLimits.skillDescriptionMax) characters.")
        }
        return nil
    }
}
