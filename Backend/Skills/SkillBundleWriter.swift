import Foundation

/// Builds a Claude skill zip from prompts. A skill is a folder holding `SKILL.md` (YAML front matter
/// with `name` and `description`, then instructions). Studio only builds the zip bytes; the caller
/// writes them to a user-chosen destination. Nothing is ever written into Claude folders.
enum SkillBundleWriter {
    private static let reservedWords = ["anthropic", "claude"]

    /// Validates a skill spec against the published skill rules and returns the cleaned version.
    /// Name: 1-64 characters, `[a-z0-9-]`, no leading or trailing hyphen, no consecutive hyphens, no
    /// reserved words ("claude", "anthropic"). Description: 1-1,024 characters, no angle brackets.
    static func validated(_ spec: SkillSpec) throws -> SkillSpec {
        let name = spec.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { throw StudioError.invalidName(reason: .empty) }
        if name.count > StudioLimits.skillNameMax {
            throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.skillNameMax))
        }
        let allowed = name.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
        if !allowed || name.hasPrefix("-") || name.hasSuffix("-") || name.contains("--")
            || reservedWords.contains(where: { name.contains($0) }) {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }

        let description = spec.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty { throw StudioError.invalidName(reason: .empty) }
        if description.count > StudioLimits.skillDescriptionMax {
            throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.skillDescriptionMax))
        }
        if description.contains("<") || description.contains(">") {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }
        return SkillSpec(name: name, description: description)
    }

    /// The text of `SKILL.md`: front matter, then each prompt as a titled section in the given order.
    static func skillMarkdown(spec: SkillSpec, prompts: [Prompt]) -> String {
        var lines: [String] = ["---", "name: \(spec.name)", "description: \(yamlQuoted(spec.description))", "---", ""]
        for prompt in prompts {
            lines.append("## \(prompt.title)")
            lines.append("")
            if !prompt.summary.isEmpty {
                lines.append(prompt.summary)
                lines.append("")
            }
            lines.append(prompt.body)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// The zip: a folder `<name>/` containing `SKILL.md`.
    static func zipData(spec: SkillSpec, prompts: [Prompt]) throws -> Data {
        let markdown = skillMarkdown(spec: spec, prompts: prompts)
        do {
            return try ZipArchiveWriter.archive([
                .init(path: "\(spec.name)/", data: Data()),
                .init(path: "\(spec.name)/SKILL.md", data: Data(markdown.utf8)),
            ])
        } catch {
            throw StudioError.unknown(message: "Could not build the skill archive: \(error.localizedDescription)")
        }
    }

    /// A double-quoted YAML scalar, so any description text is safe in the front matter.
    static func yamlQuoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    result += String(format: "\\u%04X", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}
